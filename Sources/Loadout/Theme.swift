import SwiftUI
import AppKit

// MARK: - Color

/// Surfaces are layers of see-through tint over frosted glass. Every text color here has at
/// least 4.5:1 against every surface it's used on, in both appearances and with a white or a
/// black window behind. Tests hold it to that.
enum Theme {
    /// The page's tint over the glass. Thicker than the sidebar's: this is where the reading happens.
    static let panel = layer(0x1F2329, 0.88, 0xF6F8FA, 0.82)
    /// Laid over the panel, behind the search field and the tabs.
    static let chrome = layer(0x000000, 0.24, 0x0B1A2A, 0.06)
    static let raised = layer(0xFFFFFF, 0.07, 0xFFFFFF, 0.75)
    /// Popups and dialogs, which float over everything else.
    static let floating = layer(0x272C33, 0.88, 0xFFFFFF, 0.88)
    static let sunken = layer(0x000000, 0.30, 0x0B1A2A, 0.06)
    static let hover = layer(0xFFFFFF, 0.12, 0x0B1A2A, 0.09)

    static let text = pair(0xF5F6F8, 0x111214)
    static let textSecondary = pair(0xC5CACD, 0x3E4347)
    static let textTertiary = pair(0xBAC0C4, 0x4A5054)

    static let accent = pair(0x2D6DF0, 0x0F62FE)
    static let accentHover = pair(0x265FD6, 0x0B54DC)
    static let accentText = pair(0xB3CEFF, 0x0039B0)
    /// What's on or picked is brighter glass, not a color. The accent is for the switch itself.
    static let rowOn = layer(0xFFFFFF, 0.06, 0x0B1A2A, 0.055)
    static let chip = layer(0xFFFFFF, 0.13, 0xFFFFFF, 0.90)
    static let focus = pair(0x8CB4FF, 0x0F62FE)

    static let ok = pair(0x5FD684, 0x0B5A28)
    static let warn = pair(0xF6CF45, 0x6B4400)
    static let warnChip = pair(0x3D3517, 0xFBEBB5)
    static let danger = pair(0xFFA3A3, 0xA11220)
    static let okDot = pair(0x5FD684, 0x16813A)
    static let warnDot = pair(0xF6CF45, 0xBC4E00)
    static let switchOff = pair(0x8B9296, 0x696F74)

    static let border = overlay(0.09, 0.11)
    static let borderStrong = overlay(0.22, 0.26)
    /// The light glass catches: strong at the top left, gone along the sides, a faint echo at the bottom right.
    static let rim = LinearGradient(
        stops: [
            .init(color: overlay(0.34, 0.12), location: 0), .init(color: overlay(0.09, 0.10), location: 0.35),
            .init(color: overlay(0.07, 0.11), location: 0.7), .init(color: overlay(0.20, 0.19), location: 1),
        ],
        startPoint: .topLeading, endPoint: .bottomTrailing
    )
    /// One color, as a gradient: in snapshots a plain stroke around a pill grows square tabs at its ends.
    static func even(_ color: Color) -> LinearGradient { LinearGradient(colors: [color, color], startPoint: .top, endPoint: .bottom) }
    static let sheen = LinearGradient(colors: [overlay(0.05, 0), .clear], startPoint: .top, endPoint: .bottom)

    // On the frosted sidebar. The tint is as thin as it can be with text still
    // readable over a white window and a black one; tests hold it to that.
    static let glassTint = Color(nsColor: dynamic { NSColor(srgbRed: $0 ? 0.06 : 0.97, green: $0 ? 0.07 : 0.975, blue: $0 ? 0.075 : 0.98, alpha: $0 ? 0.55 : 0.5) })
    static let glassBand = Color(nsColor: dynamic { NSColor(white: 0, alpha: $0 ? 0.26 : 0.05) })
    /// The soft edge under a raised surface. In light it stays faint: a darker one smudges above the top edge.
    static let lift = Color(nsColor: dynamic { NSColor(white: 0, alpha: $0 ? 0.30 : 0.11) })
    static let glassHover = overlay(0.07, 0.06)
    static let glassSelected = overlay(0.14, 0.11)

    /// White in dark, black in light.
    private static func overlay(_ dark: CGFloat, _ light: CGFloat) -> Color {
        Color(nsColor: dynamic { NSColor(white: $0 ? 1 : 0, alpha: $0 ? dark : light) })
    }

    /// A see-through tint.
    private static func layer(_ dark: Int, _ darkAlpha: CGFloat, _ light: Int, _ lightAlpha: CGFloat) -> Color {
        Color(nsColor: dynamic { rgb($0 ? dark : light).withAlphaComponent($0 ? darkAlpha : lightAlpha) })
    }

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

    static let radius: CGFloat = 8
    static let windowRadius: CGFloat = 18
}

// MARK: - Surfaces

struct FocusRing: ViewModifier {
    let radius: CGFloat
    @Environment(\.isFocused) private var focused

    func body(content: Content) -> some View {
        content.overlay {
            if focused { RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Theme.focus, lineWidth: 2) }
        }
    }
}

/// Frosted glass. Under the window it blurs the desktop; under a popup or a dialog, the panel.
struct Glass: NSViewRepresentable {
    var radius = Theme.windowRadius
    var blending = NSVisualEffectView.BlendingMode.behindWindow

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = blending
        // The panel never makes Loadout the active app, and glass goes flat when inactive.
        view.state = .active
        view.maskImage = Self.mask(radius)
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}

    /// SwiftUI's own clipping doesn't reach the blur, so it takes its shape from an image.
    private static func mask(_ radius: CGFloat) -> NSImage {
        let side = radius * 2 + 1
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }
}

/// A shadow with its shape cut out, so it doesn't darken the see-through glass that casts it.
private struct CastShadow: View {
    let radius: CGFloat
    let color: Color
    let blur: CGFloat
    let drop: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        ZStack {
            shape.fill(.black).shadow(color: color, radius: blur, y: drop)
            shape.fill(.black).blendMode(.destinationOut)
        }
        // Room for the blur: the group is cut off at its own edge.
        .padding(blur * 2 + drop)
        .compositingGroup()
        .padding(-(blur * 2 + drop))
        .allowsHitTesting(false)
    }
}

extension View {
    /// A piece of glass: a button, a tile or a card. The rim catches the light, unless a color says more.
    func raisedSurface(_ fill: Color = Theme.raised, radius: CGFloat = Theme.radius, line: Color? = nil, lifted: Bool = true) -> some View {
        let shape = SurfaceShape(radius: radius)
        return background {
            ZStack {
                if lifted { CastShadow(radius: radius, color: Theme.lift, blur: 4, drop: 2) }
                shape.fill(fill)
                shape.fill(Theme.sheen)
            }
        }
        .overlay {
            Group {
                if let line { shape.strokeBorder(Theme.even(line), lineWidth: 1) } else { shape.strokeBorder(Theme.rim, lineWidth: 1) }
            }
            .allowsHitTesting(false)
        }
    }

    /// A popup or a dialog: thick glass that blurs the panel under it.
    func floatingSurface(radius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return background {
            ZStack {
                CastShadow(radius: radius, color: .black.opacity(0.32), blur: 22, drop: 12)
                Glass(radius: radius, blending: .withinWindow)
                shape.fill(Theme.floating)
                shape.fill(Theme.sheen)
            }
        }
        .overlay(shape.strokeBorder(Theme.rim, lineWidth: 1).allowsHitTesting(false))
    }

    /// Something to type or choose in: darker than what it's cut into.
    func well(radius: CGFloat = 10, focused: Bool = false, line: Color = Theme.border) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return background(shape.fill(Theme.sunken.shadow(.inner(color: .black.opacity(0.20), radius: 3, y: 1))))
            .overlay(shape.strokeBorder(Theme.even(focused ? Theme.focus : line), lineWidth: focused ? 2 : 1))
    }

    /// The ring that shows where the keyboard is. Draw it inside a button's label.
    func focusRing(radius: CGFloat = Theme.radius) -> some View { modifier(FocusRing(radius: radius)) }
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
    /// Rendered stroke in points, whatever the size: 1.25 beside regular text, 1.5 beside medium and semibold.
    var stroke: CGFloat = 1.25

    init(_ name: String, size: CGFloat = 16, stroke: CGFloat = 1.25) {
        self.name = name
        self.size = size
        self.stroke = stroke
    }

    var body: some View {
        Group {
            if let image = Self.image(name, size: size, stroke: stroke) {
                Image(nsImage: image).resizable().renderingMode(.template).scaledToFit()
            } else {
                Image(systemName: "square.dashed").resizable().scaledToFit()
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    @MainActor private static var cache: [String: NSImage] = [:]

    @MainActor private static func image(_ name: String, size: CGFloat, stroke: CGFloat) -> NSImage? {
        let key = "\(name)/\(size)/\(stroke)"
        if let cached = cache[key] { return cached }
        guard let url = folder?.appendingPathComponent("\(name).svg"), var svg = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        // Lucide draws on a 24 grid, so a fixed stroke shrinks with the icon. Brands are filled and have none.
        let drawn = (stroke * 24 / size * 100).rounded() / 100
        svg = svg.replacingOccurrences(of: "stroke-width=\"2\"", with: "stroke-width=\"\(drawn)\"")
        guard let image = NSImage(data: Data(svg.utf8)) else { return nil }
        image.isTemplate = true
        cache[key] = image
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
        ("browser", "mouse-pointer-click"), ("computer", "monitor"), ("playwright", "globe"),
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
        if lower == "claude in chrome" { return "lucide-chromium" }
        let parts = lower.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        if parts.contains("google"), let product = google.first(where: parts.contains) { return "brand-google\(product)" }
        if let brand = brands.first(where: parts.contains) { return "brand-\(brand)" }
        if let match = words.first(where: { lower.contains($0.0) }) { return "lucide-\(match.1)" }
        return fallback
    }
}

// MARK: - Buttons

struct PressableButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .focusRing()
            .opacity(configuration.isPressed ? 0.8 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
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
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        private var text: Color {
            guard isEnabled else { return Theme.textTertiary }
            switch kind {
            case .normal: return Theme.text
            case .primary: return .white
            case .danger: return Theme.danger
            }
        }

        private var fill: Color {
            guard isEnabled else { return Theme.raised }
            if kind == .primary { return hovering ? Theme.accentHover : Theme.accent }
            return hovering ? Theme.hover : Theme.raised
        }

        var body: some View {
            configuration.label
                .font(.body13Medium)
                .lineLimit(1)
                .foregroundStyle(text)
                .padding(.horizontal, 14)
                .frame(height: 30)
                .raisedSurface(
                    fill,
                    radius: 15,
                    line: kind == .danger ? Theme.danger : nil
                )
                .opacity(configuration.isPressed ? 0.85 : 1)
                .focusRing(radius: 15)
                .contentShape(Rectangle())
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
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
                .focusRing()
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

// MARK: - Tabs

/// A tab that runs into the page under it, with the two small curves where they meet.
private struct TabShape: Shape {
    var closed = true
    private let radius: CGFloat = 9

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX - radius, y: rect.maxY))
        path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.maxY), tangent2End: CGPoint(x: rect.minX, y: rect.minY), radius: radius)
        path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.minY), tangent2End: CGPoint(x: rect.maxX, y: rect.minY), radius: radius)
        path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.minY), tangent2End: CGPoint(x: rect.maxX, y: rect.maxY), radius: radius)
        path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.maxY), tangent2End: CGPoint(x: rect.maxX + radius, y: rect.maxY), radius: radius)
        if closed { path.closeSubpath() }
        return path
    }
}

struct PageTabs<Value: Hashable>: View {
    let options: [(value: Value, label: String, icon: String)]
    let selection: Value
    let pick: (Value) -> Void
    @State private var hovered: Value?

    var body: some View {
        HStack(spacing: 4) {
            ForEach(options, id: \.value) { option in
                let selected = option.value == selection
                Button { pick(option.value) } label: {
                    HStack(spacing: 7) {
                        Icon(option.icon, size: 15, stroke: 1.5)
                        Text(verbatim: option.label).font(.body13Medium).lineLimit(1)
                    }
                    .foregroundStyle(selected ? Theme.text : hovered == option.value ? Theme.text : Theme.textSecondary)
                    .padding(.leading, 14)
                    .padding(.trailing, 16)
                    .frame(height: 36)
                    .background {
                        if selected {
                            // Cuts through the darker strip, so the tab and the page are one sheet of glass.
                            TabShape().fill(.black).blendMode(.destinationOut)
                            TabShape(closed: false).stroke(Theme.border, lineWidth: 1)
                        } else if hovered == option.value {
                            RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).fill(Theme.raised).padding(.vertical, 4)
                        }
                    }
                    .focusRing(radius: 8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { inside in hovered = inside ? option.value : hovered == option.value ? nil : hovered }
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity)
        .background(alignment: .bottom) { Hairline() }
        .background(Theme.chrome)
        .compositingGroup()
    }
}

// MARK: - Controls

struct LoadoutSwitchStyle: ToggleStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            // Off is an outline. Most things are off, and forty gray pills shout over the few that aren't.
            Capsule()
                .fill(configuration.isOn ? Theme.accent : Theme.sunken)
                .overlay { if !configuration.isOn { Capsule().strokeBorder(Theme.even(Theme.switchOff), lineWidth: 1) } }
                .frame(width: 30, height: 18)
                .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                    Circle().fill(configuration.isOn ? .white : Theme.switchOff)
                        .frame(width: configuration.isOn ? 14 : 10, height: configuration.isOn ? 14 : 10)
                        .padding(configuration.isOn ? 2 : 4)
                }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: configuration.isOn)
                .focusRing(radius: 9)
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
                        .background { if selected { Color.clear.raisedSurface(Theme.chip, radius: height / 2) } }
                        .focusRing(radius: height / 2)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(2)
        .well(radius: height / 2 + 2)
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
        case .login: return (Theme.accentText, Theme.hover)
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
        .background(Capsule().fill(colors.1))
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
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Theme.hover))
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

/// The square an item's icon sits in.
struct IconTile: View {
    let icon: String
    var on = false

    var body: some View {
        Icon(icon, size: 15)
            .foregroundStyle(on ? Theme.text : Theme.textSecondary)
            .frame(width: 26, height: 26)
            .raisedSurface(on ? Theme.chip : Theme.raised, lifted: false)
    }
}

/// A bordered box of rows, used on the client page.
struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(spacing: 0) { content }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .raisedSurface(radius: 14)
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
            Icon(icon, stroke: 1.5).foregroundStyle(warn ? Theme.warn : Theme.accentText)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title).font(.body13Medium).foregroundStyle(Theme.text)
                if let message { Text(verbatim: message).font(.small).foregroundStyle(Theme.textSecondary) }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 12)
            actions
        }
        .padding(.leading, 14)
        .padding(.trailing, 10)
        .padding(.vertical, 9)
        .raisedSurface(warn ? Theme.warnChip : Theme.raised, radius: 14, line: warn ? Theme.warn.opacity(0.3) : nil, lifted: false)
    }
}

/// A rounded rectangle that becomes a capsule once its corners reach half its height. A
/// continuous corner at that size strokes with a tick at each end.
struct SurfaceShape: InsettableShape {
    var radius: CGFloat
    var inset: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let box = rect.insetBy(dx: inset, dy: inset)
        let corner = max(0, radius - inset)
        if corner * 2 >= min(box.width, box.height) - 0.5 { return Capsule(style: .circular).path(in: box) }
        return RoundedRectangle(cornerRadius: corner, style: .continuous).path(in: box)
    }

    func inset(by amount: CGFloat) -> SurfaceShape {
        var shape = self
        shape.inset += amount
        return shape
    }
}
