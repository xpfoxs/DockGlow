import AppKit
import Combine
import UniformTypeIdentifiers

struct DesktopSort: Codable, Equatable {
    enum Rule: String, Codable, CaseIterable {
        case original, name, kind, fileExtension, created, modified, size

        var title: String {
            switch self {
            case .original: return "原有顺序"
            case .name: return "名称"
            case .kind: return "种类（大类）"
            case .fileExtension: return "类型（扩展名）"
            case .created: return "创建时间"
            case .modified: return "修改时间"
            case .size: return "文件大小"
            }
        }
    }

    var rule: Rule = .original
    var descending = false
    var foldersFirst = false
}

private struct DesktopItem {
    let id: UInt64
    let name: String
    let isFolder: Bool
    let group: String
    let number: Int64

    init?(_ url: URL, rule: DesktopSort.Rule) {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return nil }
        id = info.st_ino
        name = url.lastPathComponent
        let directory = info.st_mode & S_IFMT == S_IFDIR
        isFolder = directory && (try? url.resourceValues(forKeys: [.isPackageKey]).isPackage) != true
        switch rule {
        case .kind:
            let type = try? url.resourceValues(forKeys: [.contentTypeKey]).contentType
            group = isFolder ? "文件夹" : Self.category(type)
        case .fileExtension:
            group = isFolder ? "" : url.pathExtension.lowercased()
        default: group = ""
        }
        switch rule {
        case .created, .modified:
            let date = rule == .created ? info.st_birthtimespec : info.st_mtimespec
            number = Int64(date.tv_sec) * 1_000_000_000 + Int64(date.tv_nsec)
        case .size: number = directory ? 0 : info.st_size
        default: number = 0
        }
    }

    private static func category(_ type: UTType?) -> String {
        guard let type else { return "其他" }
        if type.conforms(to: .application) { return "应用程序" }
        if type.conforms(to: .image) { return "图片" }
        if type.conforms(to: .audio) { return "音频" }
        if type.conforms(to: .movie) || type.conforms(to: .video) { return "视频" }
        if type.conforms(to: .archive) || type.conforms(to: .diskImage) { return "压缩包与磁盘映像" }
        if type.conforms(to: .sourceCode) { return "源代码" }
        if type.conforms(to: .aliasFile) || type.conforms(to: .symbolicLink) { return "替身与链接" }
        if type.conforms(to: .content) { return "文档" }
        return "其他"
    }

    func precedes(_ other: Self, by sort: DesktopSort) -> Bool {
        if sort.foldersFirst && isFolder != other.isFolder { return isFolder }
        if number != other.number { return sort.descending ? number > other.number : number < other.number }
        let comparison = group.localizedStandardCompare(other.group)
        if comparison != .orderedSame {
            return comparison == (sort.descending ? .orderedDescending : .orderedAscending)
        }
        let byName = name.localizedStandardCompare(other.name)
        if byName == .orderedSame { return name < other.name }
        return byName == (sort.rule == .name && sort.descending ? .orderedDescending : .orderedAscending)
    }
}

struct DesktopLayoutOptions: Codable, Equatable {
    var alignRight = false
    var horizontal = false
    var columnAdjustment = 0
    var rowAdjustment = 0
    var sideInset = 0
    var topInset = 0

    // 旧版设置没有排序字段，读取时保留原有布局。
    private var savedSort: DesktopSort?
    var sort: DesktopSort {
        get { savedSort ?? DesktopSort() }
        set { savedSort = newValue == DesktopSort() ? nil : newValue }
    }

    static func load() -> Self {
        guard let data = UserDefaults.standard.data(forKey: "desktopLayoutOptions"),
              let options = try? PropertyListDecoder().decode(Self.self, from: data) else { return Self() }
        return options
    }
}

@MainActor
final class DesktopIconLayout: ObservableObject {
    @Published private(set) var enabled = UserDefaults.standard.bool(forKey: "desktopAutoAlign")
    @Published private(set) var message: String?

    @Published var options = DesktopLayoutOptions.load() {
        didSet {
            guard options != oldValue else { return }
            UserDefaults.standard.set(try? PropertyListEncoder().encode(options), forKey: "desktopLayoutOptions")
            if enabled {
                if options.sort.rule != oldValue.sort.rule { updateMetadataMonitor() }
                lastNames = nil
                schedule()
            }
        }
    }

    private let folder = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]
    private var watcher: DispatchSourceFileSystemObject?
    private var metadataMonitor: AnyCancellable?
    private var screenChanges: AnyCancellable?
    private var pending: Task<Void, Never>?
    private var process: Process?
    private var lastNames: [String]?
    private var needsRefresh = false

    func setEnabled(_ value: Bool) {
        enabled = value
        UserDefaults.standard.set(value, forKey: "desktopAutoAlign")
        pending?.cancel()
        watcher?.cancel()
        watcher = nil
        screenChanges = nil
        metadataMonitor = nil
        if let process, process.isRunning { process.terminate() }
        process = nil
        lastNames = nil
        needsRefresh = false
        message = nil
        startIfEnabled()
    }

    func startIfEnabled() {
        guard enabled else { return }
        updateMetadataMonitor()
        screenChanges = NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .sink { [weak self] _ in
                self?.lastNames = nil
                self?.schedule()
            }
        arrange()
    }

    // 目录监听无法捕捉文件内容的原地修改，只在需要时复查元数据。
    private func updateMetadataMonitor() {
        metadataMonitor = nil
        guard [.size, .modified].contains(options.sort.rule) else { return }
        metadataMonitor = Timer.publish(every: 5, tolerance: 1, on: .main, in: .common)
            .autoconnect().sink { [weak self] _ in
                guard let self, self.process == nil else { return }
                self.refresh(force: false, canRetry: true)
            }
    }

    private func watch() -> Bool {
        if watcher != nil { return true }
        let fd = open(folder.path, O_EVTONLY)
        guard fd >= 0 else { return false }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: [.write, .rename, .delete, .revoke], queue: .main)
        source.setCancelHandler { close(fd) }
        source.setEventHandler { [weak self] in
            guard let self, let watcher = self.watcher else { return }
            if !watcher.data.intersection([.rename, .delete, .revoke]).isEmpty {
                watcher.cancel()
                self.watcher = nil
                self.lastNames = nil
            }
            self.schedule()
        }
        watcher = source
        source.resume()
        return true
    }

    private func schedule(retry: Bool = false) {
        pending?.cancel()
        pending = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(retry ? 1200 : 450)) }
            catch { return }
            self?.refresh(force: retry, canRetry: !retry)
        }
    }

    func arrange() {
        refresh(force: true, canRetry: true)
    }

    // 仅保存文件编号，重启后保持顺序，重命名也不会把图标移到末尾。
    nonisolated static func orderedItems(in folder: URL, previous: [UInt64], sort: DesktopSort)
        throws -> (original: [UInt64], names: [String]) {
        let files = try FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
        let ranks = Dictionary(previous.enumerated().map { ($0.element, $0.offset) },
                               uniquingKeysWith: min)
        var items = files.compactMap { DesktopItem($0, rule: sort.rule) }
        items.sort {
            let a = ranks[$0.id] ?? Int.max
            let b = ranks[$1.id] ?? Int.max
            return a == b ? $0.name.localizedStandardCompare($1.name) == .orderedAscending : a < b
        }
        let original = items.map(\.id)
        if sort.rule != .original {
            items.sort { $0.precedes($1, by: sort) }
        } else if sort.foldersFirst {
            // Swift 的稳定排序保留分组内部的原有顺序。
            items.sort { $0.isFolder && !$1.isFolder }
        }
        return (original, items.map(\.name))
    }

    private func refresh(force: Bool, canRetry: Bool) {
        guard enabled, let screen = NSScreen.screens.first else { return }
        guard process == nil else { needsRefresh = true; return }
        let defaults = UserDefaults.standard
        let previous = (defaults.array(forKey: "desktopIconOrder") as? [NSNumber] ?? []).map(\.uint64Value)
        guard watch(), let items = try? Self.orderedItems(in: folder, previous: previous, sort: options.sort) else {
            message = "请在「系统设置 → 隐私与安全性 → 文件与文件夹」允许 DockGlow 访问桌面，然后点「立即排列」。"
            return
        }
        if items.original != previous {
            defaults.set(items.original.map { NSNumber(value: $0) }, forKey: "desktopIconOrder")
        }
        let names = items.names
        // 忽略访达写入 .DS_Store 等隐藏文件引起的通知。
        guard force || names != lastNames else { return }
        lastNames = names
        message = nil
        guard !names.isEmpty else { return }

        let frame = screen.visibleFrame
        let bounds = [Int(frame.minX) + (options.alignRight ? 0 : options.sideInset),
                      Int(screen.frame.maxY - frame.maxY) + options.topInset,
                      Int(frame.width) - options.sideInset, Int(frame.height) - options.topInset]
        let layout = [options.alignRight ? 1 : 0, options.horizontal ? 1 : 0,
                      options.columnAdjustment, options.rowAdjustment]
        let task = Process()
        let output = Pipe()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        // 文件名作为独立参数传递，避免把文件名拼进脚本。
        task.arguments = ["-e", Self.script] + (bounds + layout).map(String.init) + names.map { $0.replacingOccurrences(of: ":", with: "/") }
        task.standardOutput = output
        task.standardError = FileHandle.nullDevice
        task.terminationHandler = { [weak self] finished in
            let data = output.fileHandleForReading.readDataToEndOfFile()
            let result = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            Task { @MainActor in
                guard let self, self.process === finished else { return }
                self.process = nil
                switch result {
                case "ok": self.message = nil
                case "sorted": self.message = "请在桌面右键菜单中关闭「使用叠放」，将「排序方式」设为「无」，然后点「立即排列」。"
                case "denied": self.message = "请在「系统设置 → 隐私与安全性 → 自动化」允许 DockGlow 控制访达，然后点「立即排列」。"
                case "full": self.message = "主屏幕空间不足，超出的图标保留原位。"
                default:
                    let detail = result.isEmpty ? "脚本退出码 \(finished.terminationStatus)" : result
                    self.message = "桌面排列未完成（\(detail)）。请点「立即排列」重试。"
                    if canRetry { self.schedule(retry: true) }
                }
                if self.needsRefresh {
                    self.needsRefresh = false
                    self.arrange()
                }
            }
        }
        do {
            try task.run()
            process = task
        } catch {
            message = "无法启动访达排列脚本。"
        }
    }

    static let script = """
    on run argv
        set originX to item 1 of argv as integer
        set originY to item 2 of argv as integer
        set areaWidth to item 3 of argv as integer
        set areaHeight to item 4 of argv as integer
        set fromRight to (item 5 of argv is "1")
        set acrossFirst to (item 6 of argv is "1")
        set extraX to item 7 of argv as integer
        set extraY to item 8 of argv as integer
        try
            tell application "Finder"
                tell icon view options of window of desktop
                    if arrangement is not (not arranged) then return "sorted"
                    set iconSize to icon size
                    set fontSize to text size
                    set sideLabel to label position is right
                end tell
                set cellWidth to iconSize + 34
                if cellWidth < 8 * fontSize then set cellWidth to 8 * fontSize
                set cellHeight to iconSize + 3 * fontSize + 12
                if sideLabel then
                    set cellWidth to iconSize + 14 * fontSize
                    set cellHeight to iconSize + 24
                end if
                -- 先留出首个图标和标签的位置，间距微调只影响后续图标。
                if areaWidth < cellWidth or areaHeight < cellHeight then return "full"
                set stepX to cellWidth + extraX
                set stepY to cellHeight + extraY
                if stepX < iconSize + 8 then set stepX to iconSize + 8
                if stepY < iconSize + 8 then set stepY to iconSize + 8
                if not sideLabel and stepY < iconSize + fontSize + 8 then set stepY to iconSize + fontSize + 8
                set rowCount to 1 + ((areaHeight - cellHeight) div stepY)
                set colCount to 1 + ((areaWidth - cellWidth) div stepX)
                set slotCapacity to rowCount * colCount
                set firstX to originX
                if fromRight then
                    set firstX to originX + areaWidth - cellWidth
                    set stepX to -stepX
                end if
                if sideLabel then
                    set firstX to firstX + (iconSize div 2) + 12
                else
                    set firstX to firstX + (cellWidth div 2)
                end if
                set firstY to originY + (iconSize div 2) + 10
                set statusText to "ok"
                repeat with i from 9 to count argv
                    set slotIndex to i - 9
                    if slotIndex ≥ slotCapacity then return "full"
                    if acrossFirst then
                        set colIndex to slotIndex mod colCount
                        set rowIndex to slotIndex div colCount
                    else
                        set colIndex to slotIndex div rowCount
                        set rowIndex to slotIndex mod rowCount
                    end if
                    set px to firstX + colIndex * stepX
                    set py to firstY + rowIndex * stepY
                    set fileName to item i of argv
                    try
                        set targetItem to item fileName of desktop
                        if desktop position of targetItem is not {px, py} then set desktop position of targetItem to {px, py}
                    on error number errNum
                        if errNum is -1743 then return "denied"
                        set statusText to "图标定位错误 " & (errNum as text)
                    end try
                end repeat
                return statusText
            end tell
        on error number errNum
            if errNum is -1743 then return "denied"
            return "排列脚本错误 " & (errNum as text)
        end try
    end run
    """
}
