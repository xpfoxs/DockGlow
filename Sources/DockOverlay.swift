import AppKit
import ApplicationServices
import Combine
import SwiftUI

private enum DockEdge: String {
    case bottom, left, right

    var vertical: Bool { self != .bottom }

    func isNear(_ point: CGPoint, on screen: CGRect) -> Bool {
        guard screen.contains(point) else { return false }
        switch self {
        case .bottom: return point.y - screen.minY < 120
        case .left: return point.x - screen.minX < 120
        case .right: return screen.maxX - point.x < 120
        }
    }

    func marker(near tile: CGRect, on screen: CGRect, radius: CGFloat, offset: CGSize) -> CGPoint? {
        guard tile.width >= 12, tile.height >= 12,
              screen.contains(CGPoint(x: tile.midX, y: tile.midY)),
              tile.intersection(screen).height >= tile.height * 0.85,
              tile.intersection(screen).width >= tile.width * 0.85 else { return nil }

        let anchor: CGPoint
        switch self {
        case .bottom:
            guard tile.minY - screen.minY <= max(65, tile.height * 2) else { return nil }
            anchor = CGPoint(x: tile.midX, y: max(screen.minY + radius, tile.minY - radius - 1))
        case .left:
            guard tile.minX - screen.minX <= max(65, tile.width * 2) else { return nil }
            anchor = CGPoint(x: max(screen.minX + radius, tile.minX - radius - 1), y: tile.midY)
        case .right:
            guard screen.maxX - tile.maxX <= max(65, tile.width * 2) else { return nil }
            anchor = CGPoint(x: min(screen.maxX - radius, tile.maxX + radius + 1), y: tile.midY)
        }
        return CGPoint(
            x: min(max(anchor.x + offset.width, screen.minX + radius), screen.maxX - radius),
            y: min(max(anchor.y + offset.height, screen.minY + radius), screen.maxY - radius)
        )
    }
}

@MainActor
final class DockOverlay: ObservableObject {
    @Published private(set) var trusted = AXIsProcessTrusted()

    private let sampler = DockSampler()
    private var workspaceEvents: AnyCancellable?
    private var timer: Timer?
    private var fast = false
    private var activeUntil: TimeInterval = 0
    private var nextEnvironmentCheck: TimeInterval = 0
    private var sampling = false
    private var nextSample: TimeInterval = 0
    private var rescan = true

    private var dockPID: pid_t?
    private var runningPaths: Set<String> = []
    private var edge = DockEdge.bottom
    private var screens: [CGRect] = []
    private var mouseLocation: CGPoint?
    private var markers: [Int: Marker] = [:]

    init() {
        let notifications = NSWorkspace.shared.notificationCenter
        workspaceEvents = notifications.publisher(for: NSWorkspace.didLaunchApplicationNotification)
            .merge(with: notifications.publisher(for: NSWorkspace.didTerminateApplicationNotification))
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.rescan = true
                    self.nextEnvironmentCheck = 0
                    self.activeUntil = ProcessInfo.processInfo.systemUptime + 0.6
                    self.tick()
                }
            }
        scheduleTimer(fast: false)
        tick()
    }

    deinit { timer?.invalidate() }

    func requestAccess() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
        if !AXIsProcessTrustedWithOptions(options as CFDictionary),
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    private var enabled: Bool {
        UserDefaults.standard.object(forKey: "enabled") as? Bool ?? true
    }

    private func scheduleTimer(fast: Bool) {
        timer?.invalidate()
        self.fast = fast
        let timer = Timer(timeInterval: fast ? 1.0 / 60 : 1.0 / 12, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func tick() {
        let now = ProcessInfo.processInfo.systemUptime
        if now >= nextEnvironmentCheck {
            nextEnvironmentCheck = now + 0.25
            let hasAccess = AXIsProcessTrusted()
            if hasAccess != trusted { trusted = hasAccess }
            let pid = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock")
                .first?.processIdentifier
            let orientation = CFPreferencesCopyAppValue("orientation" as CFString, "com.apple.dock" as CFString)
            let newEdge = DockEdge(rawValue: orientation as? String ?? "") ?? .bottom
            let newScreens = NSScreen.screens.map(\.frame)
            if pid != dockPID || newEdge != edge || newScreens != screens {
                clearMarkers()
                rescan = true
                dockPID = pid
                edge = newEdge
                screens = newScreens
            }
            runningPaths = Set(NSWorkspace.shared.runningApplications.lazy
                .filter { $0.activationPolicy == .regular }
                .compactMap { $0.bundleURL?.standardizedFileURL.path })
        }

        guard trusted, enabled, let dockPID, !screens.isEmpty else {
            clearMarkers()
            rescan = true
            if fast { scheduleTimer(fast: false) }
            return
        }

        let mouse = NSEvent.mouseLocation
        if mouse != mouseLocation, screens.contains(where: { edge.isNear(mouse, on: $0) }) {
            activeUntil = max(activeUntil, now + 0.3)
        }
        mouseLocation = mouse
        let moving = now < activeUntil
        if fast != moving { scheduleTimer(fast: moving) }
        for marker in markers.values { marker.advance(to: now) }

        // Move the panels at display cadence without querying Dock on every frame.
        guard !sampling, rescan || now >= nextSample else { return }
        sampling = true
        nextSample = now + 1.0 / 40
        let rediscover = rescan
        rescan = false
        let sampledEdge = edge
        let sampledScreens = screens
        sampler.sample(pid: dockPID, runningPaths: runningPaths, fast: fast, rediscover: rediscover) {
            [weak self] tiles in
            guard let self else { return }
            self.sampling = false
            if self.rescan {
                self.tick()
                return
            }
            guard self.trusted, self.enabled, self.dockPID == dockPID,
                  self.edge == sampledEdge, self.screens == sampledScreens else { return }
            self.render(tiles)
        }
    }

    private func render(_ tiles: [DockTileFrame]) {
        guard let primaryScreen = screens.first else { return }
        let defaults = UserDefaults.standard
        let size = defaults.object(forKey: "size") as? Double ?? 6
        let radius = min(max(size, 3), 12) / 2
        let offset = CGSize(width: defaults.double(forKey: "horizontalOffset"),
                            height: defaults.double(forKey: "verticalOffset"))
        let now = ProcessInfo.processInfo.systemUptime
        var visible: Set<Int> = []
        var changed = false
        for tile in tiles {
            let frame = CGRect(x: tile.frame.minX, y: primaryScreen.maxY - tile.frame.maxY,
                               width: tile.frame.width, height: tile.frame.height)
            guard let position = screens.lazy.compactMap({
                self.edge.marker(near: frame, on: $0, radius: radius, offset: offset)
            }).first else { continue }
            visible.insert(tile.id)
            let origin = CGPoint(x: position.x - 24, y: position.y - 24)
            if let marker = markers[tile.id] {
                if marker.move(to: origin, at: now) { changed = true }
            } else {
                let panel = makePanel(vertical: edge.vertical)
                panel.setFrameOrigin(origin)
                panel.orderFrontRegardless()
                markers[tile.id] = Marker(panel: panel, origin: origin)
                changed = true
            }
        }
        for id in markers.keys.filter({ !visible.contains($0) }) {
            markers.removeValue(forKey: id)?.panel.orderOut(nil)
            changed = true
        }
        if changed {
            activeUntil = max(activeUntil, now + 0.3)
            if !fast { scheduleTimer(fast: true) }
        }
    }

    private func clearMarkers() {
        markers.values.forEach { $0.panel.orderOut(nil) }
        markers.removeAll()
    }

    private func makePanel(vertical: Bool) -> NSPanel {
        let panel = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 48, height: 48),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.contentView = NSHostingView(rootView: LiveIndicator(vertical: vertical))
        panel.setAccessibilityElement(false)
        return panel
    }
}

@MainActor
private final class Marker {
    let panel: NSPanel
    private var start: CGPoint
    private var target: CGPoint
    private var startedAt: TimeInterval = 0

    init(panel: NSPanel, origin: CGPoint) {
        self.panel = panel
        start = origin
        target = origin
    }

    func move(to origin: CGPoint, at now: TimeInterval) -> Bool {
        guard origin != target else { return false }
        advance(to: now)
        start = panel.frame.origin
        target = origin
        startedAt = now
        if hypot(target.x - start.x, target.y - start.y) > 160 {
            start = target
            panel.setFrameOrigin(target)
        }
        return true
    }

    func advance(to now: TimeInterval) {
        guard start != target else { return }
        let progress = min((now - startedAt) / 0.025, 1)
        let origin = CGPoint(x: start.x + (target.x - start.x) * progress,
                             y: start.y + (target.y - start.y) * progress)
        if panel.frame.origin != origin { panel.setFrameOrigin(origin) }
        if progress == 1 { start = target }
    }
}

private struct DockTileFrame: Sendable {
    let id: Int
    let frame: CGRect
}

// AX calls are synchronous IPC. The queue owns the entire AX cache, and the
// overlay requests at most one sample at a time.
private final class DockSampler: @unchecked Sendable {
    private let queue = DispatchQueue(label: "DockGlow.accessibility", qos: .userInitiated)
    private var dock: AXUIElement?
    private var pid: pid_t?
    private var nextScan: TimeInterval = 0
    private var nextID = 0
    private var tiles: [AXUIElement: Int] = [:]
    private var recentFrames: [Int: (CGRect, TimeInterval)] = [:]

    func sample(pid: pid_t, runningPaths: Set<String>, fast: Bool, rediscover: Bool,
                completion: @escaping @MainActor @Sendable ([DockTileFrame]) -> Void) {
        queue.async {
            let frames = self.read(pid: pid, runningPaths: runningPaths, fast: fast, rediscover: rediscover)
            DispatchQueue.main.async { completion(frames) }
        }
    }

    private func read(pid: pid_t, runningPaths: Set<String>, fast: Bool,
                      rediscover: Bool) -> [DockTileFrame] {
        if pid != self.pid {
            let element = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(element, 0.035)
            dock = element
            self.pid = pid
            nextScan = 0
            tiles.removeAll()
            recentFrames.removeAll()
        }
        let now = ProcessInfo.processInfo.systemUptime
        if rediscover || now >= nextScan, let dock {
            nextScan = now + (fast ? 0.15 : 0.3)
            if let runningTiles = runningDockTiles(dock, paths: runningPaths) {
                var updated: [AXUIElement: Int] = [:]
                for tile in runningTiles where updated[tile] == nil {
                    if let id = tiles[tile] {
                        updated[tile] = id
                    } else {
                        updated[tile] = nextID
                        nextID += 1
                    }
                }
                let ids = Set(updated.values)
                recentFrames = recentFrames.filter { ids.contains($0.key) }
                tiles = updated
            }
        }

        return tiles.compactMap { tile, id in
            let frame: CGRect
            switch accessibilityFrame(tile) {
            case .visible(let current):
                frame = current
                recentFrames[id] = (current, now)
            case .hidden:
                recentFrames[id] = nil
                return nil
            case .unavailable:
                guard let (previous, sampledAt) = recentFrames[id], now - sampledAt < 0.1 else { return nil }
                frame = previous
            }
            return DockTileFrame(id: id, frame: frame)
        }
    }
}

private func runningDockTiles(_ dock: AXUIElement, paths: Set<String>) -> [AXUIElement]? {
    guard let children = attribute(dock, kAXChildrenAttribute) as? [AXUIElement] else { return nil }
    var tiles: [AXUIElement] = []
    for child in children {
        guard appendRunningTiles(child, depth: 1, paths: paths, to: &tiles) else { return nil }
    }
    return tiles
}

private let tileAttributes = ["AXHidden", kAXSubroleAttribute, "AXIsApplicationRunning", kAXURLAttribute] as CFArray

private func appendRunningTiles(_ element: AXUIElement, depth: Int, paths: Set<String>,
                                to tiles: inout [AXUIElement]) -> Bool {
    var values: CFArray?
    let result = AXUIElementCopyMultipleAttributeValues(element, tileAttributes, [], &values)
    if result == .invalidUIElement { return true }
    guard result == .success, let attributes = values as? [CFTypeRef], attributes.count == 4 else {
        return false
    }
    if attributes[0] as? Bool == true { return true }
    if attributes[1] as? String == "AXApplicationDockItem" {
        let running = attributes[2] as? Bool ?? {
            guard let url = attributes[3] as? URL, url.isFileURL else { return false }
            return paths.contains(url.standardizedFileURL.path)
        }()
        if running { tiles.append(element) }
    } else if depth < 4, let children = attribute(element, kAXChildrenAttribute) as? [AXUIElement] {
        for child in children {
            guard appendRunningTiles(child, depth: depth + 1, paths: paths, to: &tiles) else { return false }
        }
    }
    return true
}

private func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
}

private enum TileFrame {
    case visible(CGRect), hidden, unavailable
}

private let frameAttributes = [kAXPositionAttribute, kAXSizeAttribute, "AXHidden"] as CFArray

private func accessibilityFrame(_ element: AXUIElement) -> TileFrame {
    var values: CFArray?
    let result = AXUIElementCopyMultipleAttributeValues(element, frameAttributes, [], &values)
    if result == .invalidUIElement { return .hidden }
    guard result == .success, let attributes = values as? [CFTypeRef], attributes.count == 3 else {
        return .unavailable
    }
    if attributes[2] as? Bool == true { return .hidden }
    let position = attributes[0]
    let size = attributes[1]
    guard CFGetTypeID(position) == AXValueGetTypeID(),
          CFGetTypeID(size) == AXValueGetTypeID() else { return .unavailable }
    var point = CGPoint.zero
    var dimensions = CGSize.zero
    guard AXValueGetValue(position as! AXValue, .cgPoint, &point),
          AXValueGetValue(size as! AXValue, .cgSize, &dimensions) else { return .unavailable }
    return .visible(CGRect(origin: point, size: dimensions))
}
