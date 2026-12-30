import AppKit
import SwiftUI

// MARK: Colors and type

enum Theme {
    static let bg = Color(hex: 0x17181A)
    static let panel = Color(hex: 0x202224)
    static let line = Color(hex: 0x34373A)
    static let border = Color(hex: 0x5B5F63)
    static let borderInput = Color(hex: 0x6A6E73)
    static let empty = Color(hex: 0x3A3D40)
    static let idle = Color(hex: 0x7D8186)
    static let muted = Color(hex: 0xA9ACB0)
    static let text = Color.white
    /// Only for the main button, the selection, progress and folders with contents.
    static let accent = Color(hex: 0xFF4A1C)
    static let accentHover = Color(hex: 0xFF6A43)
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }
}

extension Font {
    enum Lexend: String { case regular = "400", medium = "500", semibold = "600" }

    /// The three files share one internal name, so they are loaded by file and not by name.
    /// Nothing is smaller than 13 points, so hints stay readable.
    @MainActor static func lexend(_ size: CGFloat, _ weight: Lexend = .regular) -> Font {
        let size = max(size, 13)
        guard let descriptor = LexendFiles.shared[weight] else {
            return .system(size: size, weight: weight == .regular ? .regular : weight == .medium ? .medium : .semibold)
        }
        return Font(CTFontCreateWithFontDescriptor(descriptor, size, nil))
    }
}

@MainActor private final class LexendFiles {
    static let shared = LexendFiles()
    private var found: [Font.Lexend: CTFontDescriptor] = [:]
    subscript(_ weight: Font.Lexend) -> CTFontDescriptor? {
        if let d = found[weight] { return d }
        let folder = Bundle.main.resourceURL?.appendingPathComponent("Fonts")
        guard let url = folder?.appendingPathComponent("lexend-latin-\(weight.rawValue)-normal.woff2"),
              let d = (CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor])?.first else { return nil }
        found[weight] = d
        return d
    }
}

// MARK: Vector shapes

/// Draws path data from the SVG files of the design. Knows the absolute commands used there.
struct SVGShape: Shape {
    let path: Path
    let box: CGRect

    init(_ data: String, box: CGRect) { path = Self.parse(data); self.box = box }

    func path(in rect: CGRect) -> Path {
        path.applying(CGAffineTransform(translationX: rect.minX, y: rect.minY)
            .scaledBy(x: rect.width / box.width, y: rect.height / box.height)
            .translatedBy(x: -box.minX, y: -box.minY))
    }

    static func parse(_ data: String) -> Path {
        var p = Path(), numbers: [CGFloat] = [], command: Character = "M"
        var at = CGPoint.zero, control = CGPoint.zero
        func run() {
            var n = numbers[...]
            func next() -> CGFloat { n.isEmpty ? 0 : n.removeFirst() }
            func point() -> CGPoint { let x = next(); return CGPoint(x: x, y: next()) }
            repeat {
                switch command {
                case "M": at = point(); p.move(to: at); control = at; command = "L"
                case "L": at = point(); p.addLine(to: at); control = at
                case "H": at.x = next(); p.addLine(to: at); control = at
                case "V": at.y = next(); p.addLine(to: at); control = at
                case "Q": control = point(); at = point(); p.addQuadCurve(to: at, control: control)
                case "T":
                    control = CGPoint(x: 2 * at.x - control.x, y: 2 * at.y - control.y)
                    at = point(); p.addQuadCurve(to: at, control: control)
                default: p.closeSubpath(); n = []
                }
            } while !n.isEmpty
            numbers = []
        }
        var started = false
        for token in data.matches(of: /[A-Za-z]|-?[0-9]*\.?[0-9]+/).map(\.output) {
            if let c = token.first, c.isLetter {
                if started { run() }
                command = c; started = true
            } else if let v = Double(token) { numbers.append(v) }
        }
        if started { run() }
        return p
    }
}

enum Artwork {
    static let size = CGRect(x: 0, y: 0, width: 72, height: 96)
    static let card = SVGShape("M8 0H49.5L72 22.5V37Q72 40 69 40H32Q28 40 28 44V93Q28 96 25 96H8Q0 96 0 88V8Q0 0 8 0ZM15 11Q12 11 12 14V24Q12 27 15 27T18 24V14Q18 11 15 11ZM27 11Q24 11 24 14V24Q24 27 27 27T30 24V14Q30 11 27 11ZM39 11Q36 11 36 14V24Q36 27 39 27T42 24V14Q42 11 39 11Z", box: size)
    static let folder = SVGShape("M37 47H47.5Q49.5 47 50.8 48.5L55 53.5Q56.3 55 58.3 55H69Q72 55 72 58V88Q72 96 64 96H37Q34 96 34 93V50Q34 47 37 47Z", box: size)
    static let check = SVGShape("M44 76L50.5 82.5L62.5 69", box: size)
    static let smallFolder = SVGShape("M2 5Q2 3 4 3H9L11.5 6H18Q20 6 20 8V17Q20 19 18 19H4Q2 19 2 17Z", box: CGRect(x: 0, y: 0, width: 22, height: 22))
    static let word = SVGShape("M7 0V-52H20.4L20.9 -35.3L18.6 -38.7Q19.8 -42.8 22.4 -46.1Q25.1 -49.3 28.7 -51.2Q32.2 -53.1 36.2 -53.1Q37.8 -53.1 39.4 -52.8Q41 -52.5 42.1 -52.1L38.3 -36.8Q37.3 -37.4 35.5 -37.8Q33.8 -38.2 32 -38.2Q29.7 -38.2 27.7 -37.4Q25.7 -36.6 24.2 -35Q22.7 -33.5 21.9 -31.5Q21 -29.4 21 -26.9V0ZM68.3 1Q61.8 1 56.6 -2.6Q51.4 -6.1 48.3 -12.2Q45.3 -18.3 45.3 -26.1Q45.3 -34 48.4 -40.1Q51.5 -46.2 56.8 -49.6Q62.1 -53.1 68.9 -53.1Q72.7 -53.1 75.9 -52Q79.1 -50.8 81.5 -48.9Q83.9 -46.9 85.6 -44.3Q87.3 -41.8 88 -38.8L85 -39.3V-52H98.9V0H84.8V-12.5L88 -12.8Q87.2 -10 85.4 -7.6Q83.6 -5.1 81 -3.2Q78.4 -1.3 75.2 -0.1Q71.9 1 68.3 1ZM72.1 -11.1Q76.1 -11.1 79 -13Q82 -14.8 83.6 -18.2Q85.2 -21.6 85.2 -26.1Q85.2 -30.6 83.6 -33.9Q82 -37.3 79 -39.2Q76.1 -41.1 72.1 -41.1Q68.3 -41.1 65.4 -39.2Q62.5 -37.3 60.8 -33.9Q59.2 -30.6 59.2 -26.1Q59.2 -21.6 60.8 -18.2Q62.5 -14.8 65.4 -13Q68.3 -11.1 72.1 -11.1ZM123.5 0 106.1 -52 120.7 -52.1 131.3 -16.6 129.1 -16.9 140.8 -44.5H149.1L161.3 -16.8L158.9 -16.6L169.5 -52H184.1L166.4 0H156.3L144 -29.6L145.5 -29.4L133.5 0ZM204.6 -15.6 200.5 -27.1 225 -52H243.4ZM191.3 0V-72.7H205.3V0ZM226.5 0 207.8 -23.5 217.7 -31.4 243.3 0ZM251 0V-52H264.9V0ZM257.9 -62.6Q253.8 -62.6 251.6 -64.6Q249.3 -66.6 249.3 -70.3Q249.3 -73.6 251.6 -75.7Q253.9 -77.9 257.9 -77.9Q261.9 -77.9 264.1 -75.8Q266.4 -73.8 266.4 -70.3Q266.4 -66.9 264.1 -64.8Q261.8 -62.6 257.9 -62.6ZM295 0 273.2 -52H288.5L302.4 -13.2L299.1 -12.6L313.7 -52H328.6L305.7 0ZM360.6 1Q352.2 1 345.8 -2.5Q339.5 -5.9 336 -11.9Q332.5 -17.9 332.5 -25.7Q332.5 -31.8 334.5 -36.8Q336.5 -41.8 340 -45.5Q343.5 -49.1 348.4 -51.2Q353.3 -53.2 359 -53.2Q364.3 -53.2 368.8 -51.2Q373.3 -49.2 376.6 -45.8Q379.9 -42.3 381.7 -37.5Q383.4 -32.7 383.2 -27.2L383.1 -22.9H341.4L339.1 -31.5H371.6L370.1 -29.7V-31.8Q369.9 -34.5 368.4 -36.6Q366.8 -38.7 364.5 -40Q362.1 -41.2 359.2 -41.2Q354.8 -41.2 351.8 -39.5Q348.8 -37.8 347.3 -34.6Q345.7 -31.4 345.7 -26.7Q345.7 -22 347.7 -18.6Q349.7 -15.1 353.4 -13.2Q357.1 -11.3 362.1 -11.3Q365.5 -11.3 368.4 -12.4Q371.2 -13.5 374.5 -16.1L381.2 -6.8Q378.3 -4.2 374.9 -2.5Q371.4 -0.8 367.8 0.1Q364.2 1 360.6 1Z", box: CGRect(x: -98, y: -82, width: 482, height: 96))
    static let navImport = SVGShape("M5 2.5H12L15.5 6V17.5H5ZM8 5.5V8M10.8 5.5V8", box: CGRect(x: 0, y: 0, width: 20, height: 20))
    static let navTemplates = SVGShape("M2.5 4.5H7.5L9.5 7H17.5V16H2.5Z", box: CGRect(x: 0, y: 0, width: 20, height: 20))
    static let navHistory = SVGShape("M10 2.5Q17.5 2.5 17.5 10T10 17.5T2.5 10T10 2.5ZM10 6V10L13 12", box: CGRect(x: 0, y: 0, width: 20, height: 20))
    static let navSettings = SVGShape("M2.5 6H10M14 6H17.5M12 4V8M2.5 14H6M10 14H17.5M8 12V16", box: CGRect(x: 0, y: 0, width: 20, height: 20))
    static let cross = SVGShape("M3 3L13 13M13 3L3 13", box: CGRect(x: 0, y: 0, width: 16, height: 16))

    /// The menu bar shows it in black or white, whatever fits.
    @MainActor static var menuBarIcon: NSImage {
        let image = NSImage(size: NSSize(width: 13.5, height: 18), flipped: true) { rect in
            guard let c = NSGraphicsContext.current?.cgContext else { return false }
            c.addPath(card.path(in: rect).cgPath); c.fillPath(using: .evenOdd)
            c.addPath(folder.path(in: rect).cgPath); c.fillPath()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Rawkive"
        return image
    }
}

struct Wordmark: View {
    var body: some View {
        ZStack {
            GeometryReader { g in
                let w = g.size.height * 0.75
                Artwork.card.fill(.white, style: FillStyle(eoFill: true)).frame(width: w)
                Artwork.folder.fill(Theme.accent).frame(width: w)
            }
            Artwork.word.fill(.white)
        }.frame(width: 141, height: 28).accessibilityElement().accessibilityLabel("rawkive").accessibilityAddTraits(.isImage)
    }
}

/// The card with its folder. The folder shows what is going on.
struct Mark: View {
    enum Folder: Equatable { case waiting, filling(Double), done }
    var folder: Folder
    /// Units above its place, before the card is inserted.
    var lift: CGFloat = 0
    var width: CGFloat
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.controlActiveState) private var active
    @State private var march = false
    @State private var drawn = false

    private var unit: CGFloat { width / 72 }

    var body: some View {
        ZStack {
            Artwork.card.fill(.white, style: FillStyle(eoFill: true)).offset(y: -lift * unit)
            switch folder {
            case .waiting:
                Artwork.folder.stroke(Theme.accent, style: StrokeStyle(lineWidth: 2 * unit, dash: [4 * unit, 3 * unit], dashPhase: march ? -7 * unit : 0))
                    .animation(march ? .linear(duration: 1.6).repeatForever(autoreverses: false) : .default, value: march)
                    .onAppear { march = !still && active != .inactive }
                    .onChange(of: active) { _, now in march = !still && now != .inactive }
            case .filling(let fraction):
                Artwork.folder.fill(Theme.empty)
                fill(fraction)
            case .done:
                fill(1)
                Artwork.check.trim(from: 0, to: drawn ? 1 : 0)
                    .stroke(Theme.bg, style: StrokeStyle(lineWidth: 5 * unit, lineCap: .round, lineJoin: .round))
                    .onAppear { withAnimation(still ? nil : .easeOut(duration: 0.45).delay(0.25)) { drawn = true } }
            }
        }
        .frame(width: width, height: width * 96 / 72)
    }

    /// The folder is 49 of 96 units high and fills from the bottom.
    private func fill(_ fraction: Double) -> some View {
        Rectangle().fill(Theme.accent)
            .frame(height: 49 * unit * min(1, max(0, fraction)))
            .frame(maxHeight: .infinity, alignment: .bottom)
            .clipShape(Artwork.folder)
            .animation(still ? nil : .linear(duration: 0.25), value: fraction)
    }
}

struct FolderIcon: View {
    var color = Theme.accent
    var body: some View { Artwork.smallFolder.fill(color).frame(width: 22, height: 22).animation(.easeOut(duration: 0.2), value: color).accessibilityHidden(true) }
}

// MARK: Controls

struct MainButton: ButtonStyle {
    var height: CGFloat = 48
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, height: height) }
    private struct Face: View {
        let configuration: Configuration
        let height: CGFloat
        @State private var over = false
        @Environment(\.isEnabled) private var enabled
        var body: some View {
            configuration.label.font(.lexend(height < 40 ? 13 : 15, .semibold)).foregroundStyle(enabled ? Theme.bg : Theme.muted).lineLimit(1).fixedSize()
                .padding(.horizontal, height / 2).frame(minHeight: height)
                .background(enabled ? (over ? Theme.accentHover : Theme.accent) : Theme.empty, in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle()).scaleEffect(configuration.isPressed ? 0.98 : 1)
                .animation(.easeOut(duration: 0.15), value: over).animation(.easeOut(duration: 0.1), value: configuration.isPressed)
                .onHover { over = $0 }
        }
    }
}

struct SideButton: ButtonStyle {
    var height: CGFloat = 48
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, height: height) }
    private struct Face: View {
        let configuration: Configuration
        let height: CGFloat
        @State private var over = false
        @Environment(\.isEnabled) private var enabled
        var body: some View {
            configuration.label.font(.lexend(height < 40 ? 13 : 15, .medium)).foregroundStyle(enabled ? Theme.text : Theme.muted).lineLimit(1).fixedSize()
                .padding(.horizontal, height / 2).frame(minHeight: height)
                .background(over && enabled ? Theme.panel : .clear, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(enabled ? Theme.borderInput : Theme.line))
                .contentShape(Rectangle()).scaleEffect(configuration.isPressed ? 0.98 : 1).opacity(enabled ? 1 : 0.6)
                .animation(.easeOut(duration: 0.15), value: over)
                .onHover { over = $0 }
        }
    }
}

/// For things that can be dragged and clicked. A real button would swallow the drag.
struct KeyClick: ViewModifier {
    let action: () -> Void
    @FocusState private var focused: Bool
    func body(content: Content) -> some View {
        content.focusable(interactions: .activate).focused($focused).focusEffectDisabled()
            .onKeyPress(keys: [.return, .space]) { _ in action(); return .handled }
            .overlay { if focused { RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.accent, lineWidth: 2).allowsHitTesting(false) } }
            .onTapGesture(perform: action).accessibilityAction { action() }
    }
}
extension View { func onClick(_ action: @escaping () -> Void) -> some View { modifier(KeyClick(action: action)) } }

/// Text that acts as a button.
struct QuietButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration) }
    private struct Face: View {
        let configuration: Configuration
        @State private var over = false
        var body: some View {
            configuration.label.foregroundStyle(over ? Theme.text : Theme.muted).contentShape(Rectangle())
                .animation(.easeOut(duration: 0.15), value: over).onHover { over = $0 }
        }
    }
}

struct SquareSwitch: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration) }
    private struct Face: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var enabled
        var body: some View {
            Button { configuration.isOn.toggle() } label: {
                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 2) { configuration.label }.multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    RoundedRectangle(cornerRadius: 6).fill(configuration.isOn ? Theme.accent : Theme.border).frame(width: 44, height: 26)
                        .overlay(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 3).fill(configuration.isOn ? Theme.bg : .white).frame(width: 18, height: 18).offset(x: configuration.isOn ? 22 : 4)
                        }.animation(.spring(duration: 0.25), value: configuration.isOn)
                }.contentShape(Rectangle()).opacity(enabled ? 1 : 0.5)
            }.buttonStyle(.plain)
                .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
        }
    }
}

struct FieldFace: ViewModifier {
    var height: CGFloat = 48
    @FocusState private var focused: Bool
    func body(content: Content) -> some View {
        content.textFieldStyle(.plain).focused($focused).font(.lexend(height < 40 ? 13 : 15)).foregroundStyle(Theme.text)
            .padding(.horizontal, 14).frame(minHeight: height).background(Theme.bg, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(focused ? Theme.accent : Theme.borderInput, lineWidth: focused ? 2 : 1))
            .contentShape(Rectangle()).onTapGesture { focused = true }
            .animation(.easeOut(duration: 0.15), value: focused)
    }
}

/// A menu that looks like the select fields of the design.
struct SelectField<Items: View>: View {
    let text: String
    var height: CGFloat = 48
    @ViewBuilder let items: Items
    var body: some View {
        Menu { items } label: {
            HStack {
                Text(text).font(.lexend(height < 40 ? 13 : 15)).foregroundStyle(Theme.text).lineLimit(1)
                Spacer(minLength: 4)
                Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.text)
            }.padding(.horizontal, 14).frame(maxWidth: .infinity, minHeight: height)
                .background(Theme.bg, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.borderInput)).contentShape(Rectangle())
        }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
    }
}

struct Heading: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.lexend(17, .semibold)).frame(minHeight: 24.5).accessibilityAddTraits(.isHeader) }
}

struct PageTitle: View {
    let text: String
    var size: CGFloat = 34
    init(_ text: String, size: CGFloat = 34) { self.text = text; self.size = size }
    var body: some View { Text(text).font(.lexend(size, .semibold)).tracking(-0.02 * size).frame(minHeight: 1.15 * size).accessibilityAddTraits(.isHeader) }
}

struct Line: View { var body: some View { Theme.line.frame(height: 1) } }

/// A folder seen from the front: the name on the tab, the contents below.
struct TabPanel<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.lexend(15, .semibold)).lineLimit(1).truncationMode(.middle).contentTransition(.opacity)
                .padding(.horizontal, 20).frame(height: 46)
                .background(Theme.panel, in: UnevenRoundedRectangle(topLeadingRadius: 12, topTrailingRadius: 12))
            content.frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.panel, in: UnevenRoundedRectangle(bottomLeadingRadius: 12, bottomTrailingRadius: 12, topTrailingRadius: 12))
        }
    }
}

/// Two columns that share the width like the flex boxes of the design.
struct Columns: Layout {
    var bases: (CGFloat, CGFloat)
    var grow: (CGFloat, CGFloat) = (1, 1)
    var gap: CGFloat
    var centered = false

    private func widths(_ total: CGFloat) -> (CGFloat, CGFloat) {
        let extra = total - gap - bases.0 - bases.1
        if extra < 0 {
            let share: CGFloat = Swift.max(0, total - gap) / (bases.0 + bases.1)
            return (bases.0 * share, bases.1 * share)
        }
        return (bases.0 + extra * grow.0 / (grow.0 + grow.1), bases.1 + extra * grow.1 / (grow.0 + grow.1))
    }
    private func finite(_ v: CGFloat?) -> CGFloat? { v.flatMap { $0.isFinite ? $0 : nil } }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let total: CGFloat = finite(proposal.width) ?? (bases.0 + bases.1 + gap), w = widths(total)
        let heights: [CGFloat] = zip(subviews, [w.0, w.1]).map { $0.sizeThatFits(ProposedViewSize(width: $1, height: nil)).height }
        let natural: CGFloat = heights.max() ?? 0
        return CGSize(width: total, height: max(natural, finite(proposal.height) ?? CGFloat(0)))
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let w = widths(bounds.width)
        for (i, view) in subviews.enumerated().prefix(2) {
            let width = i == 0 ? w.0 : w.1, x = bounds.minX + (i == 0 ? 0 : w.0 + gap)
            let height = centered ? view.sizeThatFits(ProposedViewSize(width: width, height: nil)).height : bounds.height
            view.place(at: CGPoint(x: x, y: centered ? bounds.midY - height / 2 : bounds.minY), proposal: ProposedViewSize(width: width, height: height))
        }
    }
}

/// Standard margins of a page. Scrolls only if the window is too small.
struct Page<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        GeometryReader { g in
            ScrollView {
                VStack(alignment: .leading, spacing: 32) { content }
                    .padding(.horizontal, 48).padding(.vertical, 40)
                    .frame(minHeight: g.size.height, alignment: .top)
            }.scrollBounceBehavior(.basedOnSize)
        }
    }
}

extension View {
    func field(height: CGFloat = 48) -> some View { modifier(FieldFace(height: height)) }

    /// Everything that all windows of the app have in common.
    func rawkiveLook() -> some View {
        font(.lexend(15)).foregroundStyle(Theme.text, Theme.muted).tint(Theme.accent).toggleStyle(SquareSwitch()).monospacedDigit().environment(\.colorScheme, .dark)
    }

    /// Lists of settings that the design does not draw, in its colors.
    func settingsForm() -> some View { formStyle(.grouped).scrollContentBackground(.hidden).font(.lexend(14)).buttonStyle(SideButton(height: 32)) }
}

/// A row with a button: the text sits at the middle of the button, not at its top edge.
struct ButtonRow: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) { configuration.label }
            Spacer(minLength: 0)
            HStack(spacing: 8) { configuration.content }
        }
    }
}
