import AppKit
import ApplicationServices
import SwiftUI

private enum DockEdge: String {
    case bottom, left, right

    var vertical: Bool { self != .bottom }

    func marker(near tile: CGRect, on screen: CGRect, radius: CGFloat, offset: CGSize) -> CGPoint? {
        guard tile.width >= 12, tile.height >= 12,
              screen.contains(CGPoint(x: tile.midX, y: tile.midY)),
              tile.intersection(screen).height >= tile.height * 0.85,
              tile.intersection(screen).width >= tile.width * 0.85 else { return nil }

        let anchor: CGPoint
        switch self {
        case .bottom:
            guard tile.minY - screen.minY <= 65 else { return nil }
            anchor = CGPoint(x: tile.midX, y: max(screen.minY + radius, tile.minY - radius - 1))
        case .left:
            guard tile.minX - screen.minX <= 65 else { return nil }
            anchor = CGPoint(x: max(screen.minX + radius, tile.minX - radius - 1), y: tile.midY)
        case .right:
            guard screen.maxX - tile.maxX <= 65 else { return nil }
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
    private var timer: Timer?
    private var dock: AXUIElement?
    private var dockPID: pid_t?
    private var panels: [NSPanel] = []
    private var vertical = false

    init() {
        let timer = Timer(timeInterval: 0.15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    deinit { timer?.invalidate() }

    func requestAccess() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
        if !AXIsProcessTrustedWithOptions(options as CFDictionary),
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    private func refresh() {
        let hasAccess = AXIsProcessTrusted()
        if hasAccess != trusted { trusted = hasAccess }
        guard hasAccess, UserDefaults.standard.object(forKey: "enabled") as? Bool ?? true,
              let dockApp = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first,
              let primaryScreen = NSScreen.screens.first else {
            render([], vertical: vertical)
            return
        }

        if dockPID != dockApp.processIdentifier {
            let element = AXUIElementCreateApplication(dockApp.processIdentifier)
            AXUIElementSetMessagingTimeout(element, 0.1)
            dock = element
            dockPID = dockApp.processIdentifier
        }

        let edge = DockEdge(rawValue: dockPreference("orientation") as? String ?? "") ?? .bottom
        let size = UserDefaults.standard.object(forKey: "size") as? Double ?? 6
        let radius = min(max(size, 3), 12) / 2
        let offset = CGSize(width: UserDefaults.standard.double(forKey: "horizontalOffset"),
                            height: UserDefaults.standard.double(forKey: "verticalOffset"))
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
        let paths = Set(apps.compactMap { $0.bundleURL?.standardizedFileURL.path })
        let screens = NSScreen.screens.map(\.frame)
        let tiles = dock.map { dockTiles($0) } ?? []
        let positions: [CGPoint] = tiles.compactMap { tile in
            if let running = attribute(tile, "AXIsApplicationRunning") as? Bool {
                guard running else { return nil }
            } else {
                guard let url = attribute(tile, kAXURLAttribute) as? URL,
                      url.isFileURL, paths.contains(url.standardizedFileURL.path) else { return nil }
            }
            guard let axFrame = accessibilityFrame(tile) else { return nil }
            let frame = CGRect(x: axFrame.minX, y: primaryScreen.frame.maxY - axFrame.maxY,
                               width: axFrame.width, height: axFrame.height)
            return screens.lazy.compactMap { edge.marker(near: frame, on: $0, radius: radius, offset: offset) }.first
        }
        render(positions, vertical: edge.vertical)
    }

    private func render(_ positions: [CGPoint], vertical: Bool) {
        if self.vertical != vertical {
            panels.forEach { $0.orderOut(nil) }
            panels.removeAll()
            self.vertical = vertical
        }
        while panels.count < positions.count {
            panels.append(makePanel(vertical: vertical))
        }
        for (panel, position) in zip(panels, positions) {
            let origin = CGPoint(x: position.x - 24, y: position.y - 24)
            if panel.frame.origin != origin { panel.setFrameOrigin(origin) }
            if !panel.isVisible { panel.orderFrontRegardless() }
        }
        for panel in panels.dropFirst(positions.count) where panel.isVisible {
            panel.orderOut(nil)
        }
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

private func dockPreference(_ key: String) -> Any? {
    CFPreferencesCopyAppValue(key as CFString, "com.apple.dock" as CFString)
}

private func dockTiles(_ element: AXUIElement, depth: Int = 0) -> [AXUIElement] {
    if attribute(element, "AXHidden") as? Bool == true { return [] }
    if attribute(element, kAXSubroleAttribute) as? String == "AXApplicationDockItem" { return [element] }
    guard depth < 4 else { return [] }
    let children = attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
    return children.flatMap { dockTiles($0, depth: depth + 1) }
}

private func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
}

private func accessibilityFrame(_ element: AXUIElement) -> CGRect? {
    guard let position = attribute(element, kAXPositionAttribute),
          let size = attribute(element, kAXSizeAttribute),
          CFGetTypeID(position) == AXValueGetTypeID(),
          CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
    var point = CGPoint.zero
    var dimensions = CGSize.zero
    guard AXValueGetValue(position as! AXValue, .cgPoint, &point),
          AXValueGetValue(size as! AXValue, .cgSize, &dimensions) else { return nil }
    return CGRect(origin: point, size: dimensions)
}
