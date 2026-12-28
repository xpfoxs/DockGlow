import SwiftUI

enum IndicatorShape: String, CaseIterable, Identifiable {
    case dot = "圆点", capsule = "短条", diamond = "菱形"
    var id: Self { self }
}

struct IndicatorStyle {
    var shape: IndicatorShape
    var color: Color
    var size: Double
    var outline: Bool
    var outlineColor: Color
    var shadow: Bool
    var shadowColor: Color
    var glow: Bool
}

struct Indicator: View {
    let style: IndicatorStyle
    var vertical = false

    var body: some View {
        let shape = MarkerShape(kind: style.shape)
        shape.fill(style.color)
            .overlay {
                if style.outline {
                    shape.strokeBorder(style.outlineColor, lineWidth: 1)
                }
            }
            .frame(width: style.size * (style.shape == .capsule ? 2.5 : 1), height: style.size)
            .shadow(color: style.shadow ? style.shadowColor.opacity(0.8) : .clear, radius: 2, y: 2)
            .shadow(color: style.glow ? style.color.opacity(0.9) : .clear, radius: 5)
            .rotationEffect(.degrees(vertical ? 90 : 0))
            .accessibilityHidden(true)
    }
}

private struct MarkerShape: InsettableShape {
    let kind: IndicatorShape
    var insetAmount: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let rect = rect.insetBy(dx: insetAmount, dy: insetAmount)
        switch kind {
        case .dot:
            return Path(ellipseIn: rect)
        case .capsule:
            return Capsule().path(in: rect)
        case .diamond:
            return Path { path in
                path.move(to: CGPoint(x: rect.midX, y: rect.minY))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
                path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
                path.addLine(to: CGPoint(x: rect.minX, y: rect.midY))
                path.closeSubpath()
            }
        }
    }

    func inset(by amount: CGFloat) -> Self {
        var result = self
        result.insetAmount += amount
        return result
    }
}

private struct StylePreferences: DynamicProperty {
    @AppStorage("shape") var shape = IndicatorShape.dot
    @AppStorage("fill") var fill = "#57EAC8"
    @AppStorage("size") var size = 6.0
    @AppStorage("outline") var outline = false
    @AppStorage("outlineColor") var outlineColor = "#FFFFFF"
    @AppStorage("shadow") var shadow = false
    @AppStorage("shadowColor") var shadowColor = "#000000"
    @AppStorage("glow") var glow = true

    var style: IndicatorStyle {
        .init(shape: shape, color: Color(hex: fill), size: size, outline: outline,
              outlineColor: Color(hex: outlineColor), shadow: shadow,
              shadowColor: Color(hex: shadowColor), glow: glow)
    }
}

struct SettingsView: View {
    let editingPosition: Bool
    @AppStorage("enabled") private var enabled = true
    @AppStorage("horizontalOffset") private var horizontalOffset = 0.0
    @AppStorage("verticalOffset") private var verticalOffset = 0.0
    private var preferences = StylePreferences()

    init(editingPosition: Bool) {
        self.editingPosition = editingPosition
    }

    var body: some View {
        VStack(alignment: .leading, spacing: editingPosition ? 16 : 10) {
            preview
            if editingPosition {
                SettingsCard("位置微调") {
                    slider("横向偏移", value: $horizontalOffset, range: -24...24, showSign: true)
                    slider("纵向偏移", value: $verticalOffset, range: -24...24, showSign: true)
                    HStack {
                        Text("正值向右或向上。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("重置位置") {
                            horizontalOffset = 0
                            verticalOffset = 0
                        }
                        .disabled(horizontalOffset == 0 && verticalOffset == 0)
                    }
                }
            } else {
                SettingsCard("样式", compact: true) {
                    HStack(spacing: 8) {
                        ForEach(IndicatorShape.allCases) { shape in
                            let selected = preferences.shape == shape
                            Button {
                                preferences.shape = shape
                            } label: {
                                HStack(spacing: 8) {
                                    MarkerShape(kind: shape)
                                        .frame(width: shape == .capsule ? 20 : 9, height: 9)
                                    Text(shape.rawValue)
                                }
                                .font(.body.weight(selected ? .semibold : .regular))
                                .foregroundStyle(selected ? Color.accentColor : .primary)
                                .frame(maxWidth: .infinity, minHeight: 32)
                                .background(selected ? Color.accentColor.opacity(0.12) : Color.secondary.opacity(0.08),
                                            in: RoundedRectangle(cornerRadius: 8))
                                .overlay {
                                    if selected {
                                        RoundedRectangle(cornerRadius: 8).strokeBorder(Color.accentColor.opacity(0.65))
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("形状")
                    slider("大小", value: preferences.$size, range: 3...12)
                    Divider()
                    IndicatorColorEditor(title: "填充颜色", selection: preferences.$fill)
                }

                SettingsCard("效果", compact: true) {
                    HStack {
                        Toggle("描边", isOn: preferences.$outline)
                        Spacer(minLength: 8)
                        Toggle("投影", isOn: preferences.$shadow)
                        Spacer(minLength: 8)
                        Toggle("发光", isOn: preferences.$glow)
                    }
                    if preferences.outline {
                        Divider()
                        IndicatorColorEditor(title: "描边颜色", selection: preferences.$outlineColor)
                    }
                    if preferences.shadow {
                        HStack {
                            Text("投影颜色")
                            Spacer()
                            Circle()
                                .fill(Color(hex: preferences.shadowColor))
                                .overlay { Circle().strokeBorder(.primary.opacity(0.2)) }
                                .frame(width: 12, height: 12)
                                .accessibilityHidden(true)
                            Picker("投影颜色", selection: preferences.$shadowColor) {
                                Text("黑色").tag("#000000")
                                ForEach(IndicatorColorEditor.swatches, id: \.1) { name, hex in
                                    Text(name).tag(hex)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                            .fixedSize()
                        }
                    }
                }
                .toggleStyle(.switch)
                .controlSize(.small)
            }
        }
    }

    private var preview: some View {
        let panel = RoundedRectangle(cornerRadius: 16, style: .continuous)
        let dock = RoundedRectangle(cornerRadius: 20, style: .continuous)
        return VStack(spacing: editingPosition ? 24 : 10) {
            HStack {
                Text("实时预览").fontWeight(.semibold)
                Spacer()
                if enabled {
                    Circle().fill(Color(hex: preferences.fill)).frame(width: 8, height: 8)
                    Text("\(preferences.shape.rawValue) · \(Int(preferences.size)) 点")
                } else {
                    Text("指示器已关闭")
                }
            }
            .font(.subheadline)
            .foregroundStyle(.white)
            HStack(spacing: 12) {
                previewTile("com.apple.finder", running: true)
                previewTile("com.apple.Safari", running: true)
                previewTile("com.apple.Notes", running: false)
                previewTile("com.apple.Preview", running: true)
                previewTile("com.apple.systempreferences", running: false)
            }
            .padding(.horizontal, 15)
            .padding(.top, 7)
            .padding(.bottom, editingPosition ? 10 : 3)
            .background(.white.opacity(0.16), in: dock)
            .overlay { dock.strokeBorder(.white.opacity(0.28)) }
            .accessibilityHidden(true)
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, editingPosition ? 30 : 14)
        .background {
            panel.fill(LinearGradient(colors: [Color(hex: "#183454"), Color(hex: "#171932")],
                                      startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay {
                    panel.fill(RadialGradient(colors: [Color(hex: "#138E98"), .clear],
                                              center: .bottomLeading, startRadius: 0, endRadius: 230))
                }
                .overlay {
                    panel.fill(RadialGradient(colors: [Color(hex: "#6852AC"), .clear],
                                              center: UnitPoint(x: 0.85, y: 1.2), startRadius: 0, endRadius: 220))
                }
        }
    }

    private func previewTile(_ id: String, running: Bool) -> some View {
        VStack(spacing: 0) {
            Image(nsImage: appIcon(id))
                .resizable()
                .frame(width: editingPosition ? 48 : 42, height: editingPosition ? 48 : 42)
            Indicator(style: preferences.style)
                .offset(x: editingPosition ? horizontalOffset : 0, y: editingPosition ? -verticalOffset : 0)
                .frame(width: 52, height: editingPosition ? 26 : 16)
                .opacity(running && enabled ? 1 : 0)
        }
    }

    private func slider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>,
                        showSign: Bool = false) -> some View {
        let number = Int(value.wrappedValue)
        let formatted = showSign && number > 0 ? "+\(number)" : "\(number)"
        return HStack(spacing: 12) {
            Text(title).frame(width: 60, alignment: .leading)
            Slider(value: value, in: range, step: 1) { Text(title) }
                .labelsHidden()
            Text("\(formatted) 点")
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .frame(minWidth: 52, alignment: .trailing)
                .background(.secondary.opacity(0.10), in: RoundedRectangle(cornerRadius: 6))
                .accessibilityHidden(true)
        }
    }

    private func appIcon(_ id: String) -> NSImage {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else {
            return NSImage(named: NSImage.applicationIconName) ?? NSImage()
        }
        return NSWorkspace.shared.icon(forFile: url.path)
    }
}

struct SettingsCard<Content: View>: View {
    let title: String
    let compact: Bool
    let content: Content

    init(_ title: String, compact: Bool = false, @ViewBuilder content: () -> Content) {
        self.title = title
        self.compact = compact
        self.content = content()
    }

    private var symbol: String {
        switch title {
        case "样式": return "paintpalette"
        case "效果": return "sparkles"
        case "位置微调": return "arrow.up.and.down.and.arrow.left.and.right"
        case "桌面图标": return "desktopcomputer"
        case "排序": return "arrow.up.arrow.down"
        case "间距与边距": return "slider.horizontal.3"
        case "启动与菜单栏": return "menubar.rectangle"
        case "系统 Dock": return "dock.rectangle"
        default: return "info.circle"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 9 : 12) {
            HStack(spacing: 7) {
                Image(systemName: symbol)
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 16)
                    .accessibilityHidden(true)
                Text(title)
            }
            .font(.headline)
            .accessibilityAddTraits(.isHeader)
            content
        }
        .padding(.horizontal, 14)
        .padding(.vertical, compact ? 12 : 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.8), in: RoundedRectangle(cornerRadius: 13))
        .overlay {
            RoundedRectangle(cornerRadius: 13).strokeBorder(.primary.opacity(0.09))
                .allowsHitTesting(false)
        }
    }
}

private struct IndicatorColorEditor: View {
    let title: String
    @Binding var selection: String
    private var inputState = State<String>(initialValue: "")

    init(title: String, selection: Binding<String>) {
        self.title = title
        self._selection = selection
    }

    private var input: String {
        get { inputState.wrappedValue }
        nonmutating set { inputState.wrappedValue = newValue }
    }

    static let swatches = [
        ("薄荷绿", "#57EAC8"), ("绿色", "#22C55E"), ("蓝", "#4285FF"), ("紫", "#A66CFF"),
        ("粉", "#FF68A9"), ("红", "#FF444F"), ("橙", "#FF9B42"),
        ("黄", "#FFD644"), ("白", "#FFFFFF")
    ]

    private var normalizedInput: String? {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let digits = value.hasPrefix("#") ? String(value.dropFirst()) : value
        guard digits.utf8.count == 6, digits.utf8.allSatisfy({
            (48...57).contains($0) || (65...70).contains($0)
        }) else { return nil }
        return "#" + digits
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 0) {
                Text(title).controlSize(.regular).fixedSize()
                Spacer(minLength: 4)
                ForEach(Self.swatches, id: \.1) { name, hex in
                    Button {
                        selection = hex
                        input = hex
                    } label: {
                        Circle().fill(Color(hex: hex))
                            .overlay {
                                Circle().strokeBorder(.primary.opacity(0.15))
                                if hex == selection {
                                    Circle().stroke(.primary, lineWidth: 1.5).padding(-2.5)
                                }
                            }
                            .frame(width: 19, height: 19)
                            .frame(width: 25, height: 26)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(name)
                    .accessibilityLabel("\(title)：\(name)")
                    .accessibilityAddTraits(hex == selection ? .isSelected : [])
                }
                Spacer(minLength: 4)
                Circle().fill(Color(hex: selection)).frame(width: 12, height: 12)
                    .overlay { Circle().strokeBorder(.primary.opacity(0.18)) }
                    .padding(.trailing, 4)
                    .accessibilityHidden(true)
                TextField("#RRGGBB", text: inputState.projectedValue)
                    .font(.system(.body, design: .monospaced))
                    .frame(width: 80)
                    .accessibilityLabel("\(title)十六进制色值")
                    .onSubmit { input = selection }
            }

            if normalizedInput == nil && !input.isEmpty {
                Text("输入 6 位色值，例如 #FF444F")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .onAppear { input = selection }
        .onChange(of: input) { _ in
            if let hex = normalizedInput, hex != selection { selection = hex }
        }
        .onChange(of: selection) { value in
            if normalizedInput != value { input = value }
        }
    }
}

extension Color {
    init(hex: String) {
        let rgb = Int(hex.dropFirst(), radix: 16) ?? 0x57EAC8
        self.init(.sRGB, red: Double((rgb >> 16) & 255) / 255,
                  green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255)
    }
}

struct LiveIndicator: View {
    let vertical: Bool
    private var preferences = StylePreferences()

    init(vertical: Bool) {
        self.vertical = vertical
    }

    var body: some View {
        Indicator(style: preferences.style, vertical: vertical)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
