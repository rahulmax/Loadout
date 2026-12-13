import SwiftUI
import AppKit

// MARK: - Color

/// Every text color here has at least 4.5:1 against every surface it's used on, in both
/// appearances. Tests hold it to that.
enum Theme {
    static let panel = pair(0x1C1D20, 0xF5F5F7)
    static let raised = pair(0x27292D, 0xFFFFFF)
    static let sunken = pair(0x141517, 0xEAEBEE)
    static let hover = pair(0x33363B, 0xE0E2E7)

    static let text = pair(0xF5F6F8, 0x111214)
    static let textSecondary = pair(0xC6CAD1, 0x3F434A)
    static let textTertiary = pair(0xB0B5BE, 0x50545C)

    static let accent = pair(0x2D6DF0, 0x0F62FE)
    static let accentText = pair(0xB3CEFF, 0x0039B0)
    static let rowOn = pair(0x1E2A44, 0xE1EBFF)
    static let chip = pair(0x2B3D63, 0xCBDCFF)
    static let focus = pair(0x8CB4FF, 0x0F62FE)

    static let ok = pair(0x5FD684, 0x0B5A28)
    static let warn = pair(0xF6CF45, 0x6B4400)
    static let warnChip = pair(0x3D3517, 0xFBEBB5)
    static let danger = pair(0xFFA3A3, 0xA11220)
    static let okDot = pair(0x5FD684, 0x16813A)
    static let warnDot = pair(0xF6CF45, 0xC75300)
    static let switchOff = pair(0x868C96, 0x767B84)

    static let border = Color(nsColor: dynamic { NSColor(white: $0 ? 1 : 0, alpha: 0.13) })
    static let borderStrong = Color(nsColor: dynamic { NSColor(white: $0 ? 1 : 0, alpha: $0 ? 0.26 : 0.28) })

    static func pair(_ dark: Int, _ light: Int) -> Color {
        Color(nsColor: dynamic { rgb($0 ? dark : light) })
    }

    private static func dynamic(_ make: @escaping (Bool) -> NSColor) -> NSColor {
        NSColor(name: nil) { make($0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua) }
    }

    static func rgb(_ hex: Int) -> NSColor {
        NSColor(
            srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: 1
        )
    }

    static let radius: CGFloat = 6
}

extension Font {
    static let pageTitle = Font.system(size: 17, weight: .semibold)
    static let sectionTitle = Font.system(size: 14, weight: .semibold)
    static let body13 = Font.system(size: 13)
    static let body13Medium = Font.system(size: 13, weight: .medium)
    /// The smallest size in the app.
    static let small = Font.system(size: 12)
    static let smallMedium = Font.system(size: 12, weight: .medium)
}

enum Motion {
    static let hover = Animation.easeOut(duration: 0.12)
    static let press = Animation.easeOut(duration: 0.12)
    static let reveal = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.2)
}

// MARK: - Icons

/// Lucide for actions and groups, Simple Icons for brands. Both ship in Resources/Icons.
struct Icon: View {
    let name: String
    var size: CGFloat = 16

    init(_ name: String, size: CGFloat = 16) {
        self.name = name
        self.size = size
    }

    var body: some View {
        Group {
            if let image = Self.image(name) {
                Image(nsImage: image).resizable().renderingMode(.template).scaledToFit()
            } else {
                Image(systemName: "square.dashed").resizable().scaledToFit()
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    @MainActor private static var cache: [String: NSImage] = [:]

    @MainActor private static func image(_ name: String) -> NSImage? {
        if let cached = cache[name] { return cached }
        guard let url = folder?.appendingPathComponent("\(name).svg"), let image = NSImage(contentsOf: url) else { return nil }
        image.isTemplate = true
        cache[name] = image
        return image
    }

    private static let folder: URL? = {
        if let bundled = Bundle.main.resourceURL?.appendingPathComponent("Icons"),
           FileManager.default.fileExists(atPath: bundled.path) { return bundled }
        #if DEBUG
        // `swift run` has no bundle, so read them from the checkout.
        return URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../Resources/Icons").standardizedFileURL
        #else
        return nil
        #endif
    }()

    private static let brands = [
        "figma", "slack", "miro", "vercel", "gmail", "github", "notion", "linear", "sanity", "strapi", "suno",
        "unsplash", "swift", "supabase", "stripe", "sentry", "atlassian", "jira", "asana", "cloudflare",
        "hubspot", "canva", "intercom", "posthog", "claude",
    ]
    private static let google = ["drive", "calendar", "docs", "sheets", "slides"]
    private static let words: [(String, String)] = [
        ("browser", "mouse-pointer-click"), ("computer", "mouse-pointer-click"), ("playwright", "globe"),
        ("scrapling", "globe"), ("web", "globe"), ("page", "globe"), ("site", "globe"), ("mcp", "plug"),
        ("teams", "message-square"), ("chat", "message-square"), ("outlook", "message-square"),
        ("quant", "chart-line"), ("jnaara", "chart-line"), ("chart", "chart-line"), ("visualize", "chart-line"),
        ("pencil", "pen-tool"), ("sketch", "pen-tool"), ("mobbin", "image"), ("image", "image"), ("presentation", "image"),
        ("higgsfield", "camera"), ("opuscar", "camera"), ("video", "camera"), ("music", "music"),
        ("terminal", "terminal"), ("repl", "terminal"), ("shell", "terminal"), ("codex", "terminal"),
        ("code", "code"), ("simplifier", "code"), ("superpowers", "zap"), ("frontend", "wand-sparkles"),
        ("pdf", "file-text"), ("doc", "file-text"), ("spreadsheet", "file-text"), ("template", "layers"),
        ("server", "server"), ("file", "folder"),
    ]

    /// The icon for a plugin, an MCP or a skill, from its name.
    static func name(for title: String, fallback: String) -> String {
        let lower = title.lowercased()
        let parts = lower.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        if parts.contains("google"), let product = google.first(where: parts.contains) { return "brand-google\(product)" }
        if let brand = brands.first(where: parts.contains) { return "brand-\(brand)" }
        if let match = words.first(where: { lower.contains($0.0) }) { return "lucide-\(match.1)" }
        return fallback
    }
}

// MARK: - Buttons

struct PressableButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(Motion.press, value: configuration.isPressed)
    }
}

/// The app's push button. Primary is for the one thing a dialog is there to do.
struct PushButtonStyle: ButtonStyle {
    enum Kind { case normal, primary, danger }
    var kind = Kind.normal

    func makeBody(configuration: Configuration) -> some View {
        Face(configuration: configuration, kind: kind)
    }

    private struct Face: View {
        let configuration: Configuration
        let kind: Kind
        @State private var hovering = false
        @Environment(\.isEnabled) private var isEnabled

        private var text: Color {
            guard isEnabled else { return Theme.textTertiary }
            switch kind {
            case .normal: return Theme.text
            case .primary: return .white
            case .danger: return Theme.danger
            }
        }

        var body: some View {
            configuration.label
                .font(.body13Medium)
                .lineLimit(1)
                .foregroundStyle(text)
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background {
                    RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
                        .fill(kind == .primary && isEnabled ? Theme.accent : hovering && isEnabled ? Theme.hover : Theme.raised)
                }
                .overlay {
                    if kind != .primary || !isEnabled {
                        RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
                            .strokeBorder(kind == .danger ? Theme.danger : Theme.borderStrong, lineWidth: 1)
                    }
                }
                .brightness(kind == .primary && hovering && isEnabled ? -0.06 : 0)
                .contentShape(Rectangle())
                .scaleEffect(configuration.isPressed ? 0.97 : 1)
                .onHover { hovering = $0 }
                .animation(Motion.hover, value: hovering)
                .animation(Motion.press, value: configuration.isPressed)
        }
    }
}

struct LinkButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration) }

    private struct Face: View {
        let configuration: Configuration
        @State private var hovering = false
        var body: some View {
            configuration.label
                .font(.body13Medium)
                .foregroundStyle(Theme.accentText)
                .underline(hovering)
                .padding(.horizontal, 8)
                .frame(height: 28)
                .contentShape(Rectangle())
                .opacity(configuration.isPressed ? 0.8 : 1)
                .onHover { hovering = $0 }
        }
    }
}

struct IconButton: View {
    let icon: String
    let help: String
    var size: CGFloat = 28
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Icon(icon, size: 15)
                .foregroundStyle(hovering ? Theme.text : Theme.textSecondary)
                .frame(width: size, height: size)
                .background(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).fill(hovering ? Theme.hover : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressableButtonStyle())
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}

// MARK: - Controls

struct LoadoutSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            Capsule()
                .fill(configuration.isOn ? Theme.accent : Theme.switchOff)
                .frame(width: 30, height: 18)
                .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                    Circle().fill(.white).frame(width: 14, height: 14).padding(2)
                        .shadow(color: .black.opacity(0.25), radius: 1, y: 0.5)
                }
                .animation(.easeOut(duration: 0.15), value: configuration.isOn)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct LoadoutSwitch: View {
    /// Read out by VoiceOver. The row already shows it.
    let label: String
    let isOn: Bool
    let onToggle: (Bool) -> Void

    var body: some View {
        Toggle(label, isOn: Binding(get: { isOn }, set: onToggle))
            .toggleStyle(LoadoutSwitchStyle())
            .accessibilityLabel(label)
            .accessibilityValue(isOn ? "On" : "Off")
            .accessibilityAddTraits(.isToggle)
    }
}

/// All / On / Off, and the tool picker.
struct Segments<Value: Hashable>: View {
    let options: [(Value, String)]
    let selection: Value
    var height: CGFloat = 24
    let pick: (Value) -> Void

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.0) { value, label in
                let selected = value == selection
                Button { pick(value) } label: {
                    Text(verbatim: label)
                        .font(selected ? .body13Medium : .body13)
                        .foregroundStyle(selected ? Theme.text : Theme.textSecondary)
                        .padding(.horizontal, 10)
                        .frame(height: height)
                        .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(selected ? Theme.hover : .clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Theme.sunken))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Theme.border, lineWidth: 1))
    }
}

struct Tag: View {
    enum Kind { case plain, login, warn }
    let text: String
    var kind = Kind.plain
    var chevron = false

    private var colors: (Color, Color) {
        switch kind {
        case .plain: return (Theme.textSecondary, Theme.hover)
        case .login: return (Theme.accentText, Theme.chip)
        case .warn: return (Theme.warn, Theme.warnChip)
        }
    }

    var body: some View {
        HStack(spacing: 3) {
            Text(verbatim: text).lineLimit(1)
            if chevron { Icon("lucide-chevron-down", size: 12) }
        }
        .font(.smallMedium)
        .foregroundStyle(colors.0)
        .padding(.horizontal, 7)
        .frame(height: 20)
        .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(colors.1))
        .fixedSize()
    }
}

struct RadioDot: View {
    let selected: Bool
    var body: some View {
        Circle()
            .strokeBorder(selected ? Theme.accent : Theme.textTertiary, lineWidth: selected ? 5 : 1.5)
            .background(Circle().fill(selected ? Color.white : .clear))
            .frame(width: 15, height: 15)
    }
}

struct KeyCap: View {
    let text: String
    var body: some View {
        Text(verbatim: text)
            .font(.small)
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 6)
            .frame(height: 20)
            .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Theme.hover))
    }
}

struct BrandMark: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(Theme.accent)
            .frame(width: 24, height: 24)
            .overlay {
                Group {
                    if let image = NSImage(named: "MenuBarIcon") {
                        Image(nsImage: image).resizable().renderingMode(.template).scaledToFit()
                    } else {
                        Image(systemName: "backpack.fill").resizable().scaledToFit()
                    }
                }
                .foregroundStyle(.white)
                .frame(width: 15, height: 15)
            }
            .accessibilityHidden(true)
    }
}

/// A bordered box of rows, used on the client page.
struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(spacing: 0) { content }
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.raised))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.border, lineWidth: 1))
    }
}

struct Hairline: View {
    var body: some View { Rectangle().fill(Theme.border).frame(height: 1) }
}

/// A message across the top of the list, with what to do about it.
struct Banner<Actions: View>: View {
    var icon = "lucide-triangle-alert"
    var warn = true
    let title: String
    var message: String?
    @ViewBuilder var actions: Actions

    var body: some View {
        HStack(spacing: 10) {
            Icon(icon).foregroundStyle(warn ? Theme.warn : Theme.accentText)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title).font(.body13Medium).foregroundStyle(Theme.text)
                if let message { Text(verbatim: message).font(.small).foregroundStyle(Theme.textSecondary) }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 12)
            actions
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(warn ? Theme.warnChip : Theme.rowOn))
    }
}
