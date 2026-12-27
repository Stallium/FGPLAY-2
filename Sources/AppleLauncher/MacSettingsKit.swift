import PlayerCore
import SwiftUI

// Building blocks for the Mac's settings screens: windows with a coloured tab
// over the walls of the hero's house, and rows with a pixel icon. They replace
// system Forms and Lists so every menu shares the look of the library. The
// same rows as on iPhone and iPad, with the pointer and the keyboard in mind.

// MARK: - Page and sections

private struct MacIsCoveredKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// A window of the app's own is open over the page: Return and Escape
    /// belong to it, not to the page behind.
    var macIsCovered: Bool {
        get { self[MacIsCoveredKey.self] }
        set { self[MacIsCoveredKey.self] = newValue }
    }
}

/// A page inside the hero's house: a raised title, a way back drawn like the
/// other buttons and a column of windows of a comfortable reading width.
struct MacHousePage<Content: View>: View {
    let title: String
    /// The living room above the windows, for the first page.
    var showsLivingRoom = false
    var maximumWidth: CGFloat = 680
    var backLabel = "Atrás"
    /// Nil on a first page.
    var onBack: (() -> Void)?
    @ViewBuilder var content: () -> Content
    @Environment(\.fgBackdrop) private var backdrop

    private var showsHouse: Bool { backdrop == .pixelWorld }

    var body: some View {
        GeometryReader { proxy in
            let top = proxy.safeAreaInsets.top
            ScrollView {
                VStack(spacing: 0) {
                    ZStack(alignment: .top) {
                        if showsLivingRoom, showsHouse { FGLivingRoom() }
                        MacPageHeader(title: title, backLabel: backLabel, onBack: onBack)
                            .padding(.horizontal, 20)
                    }
                    VStack(alignment: .leading, spacing: 20) { content() }
                        .padding(.horizontal, 20)
                        .padding(.top, 14)
                        .padding(.bottom, 40)
                        .frame(maxWidth: maximumWidth)
                        .frame(maxWidth: .infinity)
                }
                .frame(minHeight: proxy.size.height, alignment: .top)
                .background {
                    if showsHouse {
                        FGRoomBackground(wall: top + (showsLivingRoom ? FGLivingRoom.wall : 70))
                            .padding(.top, -top)
                            .padding(.bottom, -200)
                    }
                }
            }
            .background {
                if showsHouse {
                    // What shows when the page bounces: wall above, floor below.
                    VStack(spacing: 0) {
                        FGTiledSprite(.wallpaper)
                        FGTiledSprite(.floor)
                    }
                    .ignoresSafeArea()
                } else {
                    FGSceneBackground()
                }
            }
        }
    }
}

/// The raised title of a page and its way back.
struct MacPageHeader: View {
    let title: String
    var backLabel = "Atrás"
    var onBack: (() -> Void)?
    @Environment(\.macIsCovered) private var isCovered

    var body: some View {
        HStack(spacing: 12) {
            if let onBack {
                FGSquareButton(icon: .iconBack, label: backLabel, action: onBack)
                    .keyboardShortcut(isCovered ? nil : .cancelAction)
                    .help(backLabel)
                    .accessibilityIdentifier("mac.page.back")
            }
            FGRaisedTitle(title, scale: 2)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
        }
        .padding(.top, 10)
        .frame(minHeight: 58, alignment: .top)
    }
}

/// A window of rows with its name on the tab and an optional note
/// underneath. Rows are separated automatically.
struct FGSection<Content: View>: View {
    var title: String?
    var footer: String?
    var tab: Color = FG.coral
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            FGWindow(title: title, tab: tab, padding: EdgeInsets(top: 8, leading: 16, bottom: 12, trailing: 16)) {
                if #available(macOS 15.0, *) {
                    Group(subviews: content()) { subviews in
                        ForEach(subviews.indices, id: \.self) { index in
                            if index > 0 { FGRowDivider() }
                            subviews[index]
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                } else {
                    _VariadicView.Tree(FGDividedRows()) { content() }
                }
            }
            // Paper stays paper in the dark.
            .environment(\.colorScheme, .light)
            if let footer {
                Text(footer)
                    .fgText(.small)
                    .foregroundStyle(FG.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background {
                        PixelRoundedRect(step: fgPixel, steps: 1).fill(FG.paper.opacity(0.88))
                    }
                    .padding(.horizontal, 6)
            }
        }
    }
}

/// The rows of an `FGSection` before macOS 15, which has no
/// `Group(subviews:)`: the same dividers through SwiftUI's variadic views.
private struct FGDividedRows: _VariadicView_MultiViewRoot {
    func body(children: _VariadicView.Children) -> some View {
        let firstID = children.first?.id
        ForEach(children) { child in
            if child.id != firstID { FGRowDivider() }
            child
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct FGRowDivider: View {
    var body: some View {
        // A dashed pixel line that adapts to any width.
        FGHorizontalLine()
            .stroke(FG.ink.opacity(0.18), style: StrokeStyle(lineWidth: 2, dash: [2, 4]))
            .frame(height: 2)
            .frame(maxWidth: .infinity)
            .accessibilityHidden(true)
    }
}

struct FGHorizontalLine: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        return path
    }
}

// MARK: - Labels

/// A row's name in the app's lettering.
struct FGPixelLabel: View {
    let text: String
    var size: PixelText.Size = .headline
    var tone: PixelText.Tone = .ink
    var outlined = false

    init(_ text: String, size: PixelText.Size = .headline, tone: PixelText.Tone = .ink, outlined: Bool = false) {
        self.text = text
        self.size = size
        self.tone = tone
        self.outlined = outlined
    }

    var body: some View {
        if outlined {
            PixelText(text, size: size, tone: tone)
        } else {
            Text(text)
                .fgText(size.textStyle)
                .foregroundStyle(tone.plainColor)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A row's icon, drawn pixel by pixel.
struct FGIconBadge: View {
    let systemImage: String
    var tint: Color = FG.sky

    var body: some View {
        FGPixelSymbol(systemName: systemImage)
            .foregroundStyle(FG.sky)
            .frame(width: 30, height: 30)
    }
}

/// Icon, name and an optional explanation.
struct FGRowLabel: View {
    let title: String
    var systemImage: String?
    var tint: Color = FG.sky
    var subtitle: String?
    var tone: PixelText.Tone = .ink

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            if let systemImage {
                FGIconBadge(systemImage: systemImage, tint: tint)
            }
            VStack(alignment: .leading, spacing: 0) {
                FGPixelLabel(title, tone: tone)
                if let subtitle {
                    Text(subtitle)
                        .fgText(.small)
                        .foregroundStyle(FG.inkSoft)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The value at the end of a row.
struct FGRowValue: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .fgText()
            .foregroundStyle(FG.skyDeep)
            .multilineTextAlignment(.trailing)
    }
}

struct FGChevron: View {
    var body: some View {
        if let image = FGPixelCache.painted("chevron", width: 6, height: 9, { canvas in
            for row in 0..<9 { canvas.rect(4 - abs(4 - row), row, 2, 1, 0x7A5F6E) }
        }) {
            Image(decorative: image, scale: 1 / fgPixel).interpolation(.none)
        }
    }
}

// MARK: - Rows

/// Opens another page or window.
struct FGLinkRow: View {
    let title: String
    var systemImage: String?
    var subtitle: String?
    var value: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                FGRowLabel(title: title, systemImage: systemImage, subtitle: subtitle)
                Spacer(minLength: 8)
                if let value { FGRowValue(value) }
                FGChevron()
            }
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(FGRowButtonStyle())
    }
}

/// The row under the pointer turns the colour of a chosen entry.
struct FGRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Row(label: configuration.label, isPressed: configuration.isPressed)
    }

    private struct Row<Label: View>: View {
        let label: Label
        let isPressed: Bool
        @State private var isHovered = false
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            label
                .opacity(isEnabled ? 1 : 0.5)
                .background {
                    if isEnabled, isHovered || isPressed {
                        PixelRoundedRect(step: fgPixel, steps: 1)
                            .fill(FG.highlight.opacity(isPressed ? 1 : 0.6))
                            .padding(.horizontal, -8)
                            .padding(.vertical, 2)
                    }
                }
                .onHover { isHovered = $0 }
        }
    }
}

/// A switch with a pixel title.
struct FGToggleRow: View {
    let title: String
    var systemImage: String?
    var tint: Color = FG.grass
    var subtitle: String?
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            FGRowLabel(title: title, systemImage: systemImage, tint: tint, subtitle: subtitle)
        }
        .toggleStyle(FGPixelToggleStyle())
        .padding(.vertical, 8)
    }
}

/// One choice among a few, shown as chips under the title.
struct FGChoiceRow<Value: Hashable>: View {
    let title: String
    var systemImage: String?
    var tint: Color = FG.sky
    var subtitle: String?
    @Binding var selection: Value
    let options: [(value: Value, title: String)]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            FGRowLabel(title: title, systemImage: systemImage, tint: tint, subtitle: subtitle)
            FGChips(selection: $selection, options: options)
        }
        .padding(.vertical, 8)
    }
}

/// A choice among many, in a menu that opens from a chip.
struct FGMenuPickerRow<Value: Hashable>: View {
    let title: String
    var systemImage: String?
    var tint: Color = FG.sky
    var subtitle: String?
    @Binding var selection: Value
    let options: [(value: Value, title: String)]

    var body: some View {
        HStack(spacing: 10) {
            FGRowLabel(title: title, systemImage: systemImage, tint: tint, subtitle: subtitle)
            Spacer(minLength: 8)
            Menu {
                Picker(title, selection: $selection) {
                    ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                        Text(option.title).tag(option.value)
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    FGRowValue(options.first(where: { $0.value == selection })?.title ?? "")
                    FGChevron()
                }
                .frame(minHeight: 32)
                .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel(title)
            .accessibilityValue(options.first(where: { $0.value == selection })?.title ?? "")
        }
        .padding(.vertical, 8)
    }
}

/// A value with a pixel slider underneath.
struct FGSliderRow: View {
    let title: String
    var systemImage: String?
    var tint: Color = FG.sky
    @Binding var value: Double
    var range: ClosedRange<Double> = 0...1
    var step: Double?
    var format: (Double) -> String = { $0.formatted(.percent.precision(.fractionLength(0))) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                FGRowLabel(title: title, systemImage: systemImage, tint: tint)
                Spacer(minLength: 8)
                FGRowValue(format(value))
            }
            FGPixelSlider(value: $value, range: range, step: step, label: title, format: format)
        }
        .padding(.vertical, 8)
    }
}

/// A colour well.
struct FGColorRow: View {
    let title: String
    var systemImage: String?
    var tint: Color = FG.berry
    var supportsOpacity = true
    @Binding var selection: Color

    var body: some View {
        HStack(spacing: 10) {
            FGRowLabel(title: title, systemImage: systemImage, tint: tint)
            Spacer(minLength: 8)
            ColorPicker(title, selection: $selection, supportsOpacity: supportsOpacity)
                .labelsHidden()
        }
        .padding(.vertical, 9)
    }
}

/// A read-only value.
struct FGValueRow: View {
    let title: String
    var systemImage: String?
    var tint: Color = FG.slate
    let value: String

    var body: some View {
        HStack(spacing: 10) {
            FGRowLabel(title: title, systemImage: systemImage, tint: tint)
            Spacer(minLength: 8)
            // A value that does not fit goes on to another line.
            FGRowValue(value).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }
}

/// An action.
struct FGButtonRow: View {
    let title: String
    var systemImage: String?
    var tint: Color = FG.sky
    var subtitle: String?
    var isDestructive = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                FGRowLabel(
                    title: title,
                    systemImage: systemImage,
                    tint: isDestructive ? FG.berry : tint,
                    subtitle: subtitle,
                    tone: isDestructive ? .berry : .ink
                )
                Spacer(minLength: 8)
            }
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(FGRowButtonStyle())
    }
}

/// A row that opens to show more rows.
struct MacDisclosureRow<Content: View>: View {
    let title: String
    /// Open without being asked, e.g. for search results.
    var opensAlone = false
    @ViewBuilder var content: () -> Content
    @State private var isOpen = false

    var body: some View {
        let isOpen = self.isOpen || opensAlone
        VStack(alignment: .leading, spacing: 0) {
            Button { self.isOpen.toggle() } label: {
                HStack(spacing: 10) {
                    FGRowLabel(title: title)
                    Spacer(minLength: 8)
                    FGChevron().rotationEffect(.degrees(isOpen ? 90 : 0))
                }
                .padding(.vertical, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(FGRowButtonStyle())
            .accessibilityValue(isOpen ? "Abierto" : "Cerrado")
            if isOpen { content() }
        }
    }
}

/// A text field cut into the paper.
struct MacPaperField: View {
    let placeholder: String
    @Binding var text: String

    var body: some View {
        TextField(placeholder, text: $text, prompt: Text(placeholder).foregroundStyle(FG.inkSoft))
            .textFieldStyle(.plain)
            .fgText()
            .foregroundStyle(FG.ink)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background {
                PixelRoundedRect(step: fgPixel, steps: 1).fill(.white.opacity(0.6))
                PixelRoundedRect(step: fgPixel, steps: 1).strokeBorder(FG.ink, lineWidth: fgPixel)
            }
    }
}

/// A short explanation inside a section.
struct FGNote: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .fgText(.small)
            .foregroundStyle(FG.inkSoft)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 8)
    }
}

// MARK: - Controls

/// The pixel switch: a console-plastic track and a square knob.
struct FGPixelToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 10) {
            configuration.label
            Spacer(minLength: 8)
            Button {
                withAnimation(.easeOut(duration: 0.12)) { configuration.isOn.toggle() }
            } label: {
                FGPixelSwitch(isOn: configuration.isOn)
            }
            .buttonStyle(.plain)
        }
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }
        }
    }
}

struct FGPixelSwitch: View {
    let isOn: Bool
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.fgPalette) private var palette

    var body: some View {
        let track = PixelRoundedRect(step: 2, steps: 1)
        ZStack(alignment: isOn ? .trailing : .leading) {
            track.fill(isOn ? FG.grass : FG.slate.opacity(0.55))
            HStack(spacing: 0) {
                Text(verbatim: "SÍ").opacity(isOn ? 1 : 0)
                Spacer(minLength: 0)
                Text(verbatim: "NO").opacity(isOn ? 0 : 1)
            }
            .font(.custom(FGFont.bold, fixedSize: 12))
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            track
                .fill(FG.paper)
                .overlay(track.strokeBorder(FG.ink, lineWidth: 2))
                .frame(width: 24, height: 24)
                .padding(3)
            track.strokeBorder(FG.ink, lineWidth: 2)
        }
        .frame(width: 60, height: 30)
        .opacity(isEnabled ? 1 : 0.45)
        .accessibilityHidden(true)
    }
}

struct FGChipBackground: View {
    var isSelected: Bool
    var isPressed = false

    var body: some View {
        FGButtonFrame(face: isSelected ? .sun : .paper, isPressed: isPressed)
    }
}

struct FGChipStyle: ButtonStyle {
    var isSelected: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .fgText()
            .foregroundStyle(FG.ink)
            .padding(.horizontal, 12)
            .padding(.top, 4)
            .padding(.bottom, 9)
            .frame(minHeight: 40)
            .offset(y: configuration.isPressed ? 2 * fgPixel : 0)
            .background(FGChipBackground(isSelected: isSelected, isPressed: configuration.isPressed))
            .contentShape(Rectangle())
    }
}

/// Choices as chips that wrap onto new lines.
struct FGChips<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [(value: Value, title: String)]

    var body: some View {
        FGFlowLayout(spacing: 8, lineSpacing: 8) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                let isSelected = option.value == selection
                Button {
                    withAnimation(.easeOut(duration: 0.12)) { selection = option.value }
                } label: {
                    Text(option.title).fgText()
                }
                .buttonStyle(FGChipStyle(isSelected: isSelected))
                .accessibilityLabel(option.title)
                .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            }
        }
    }
}

/// An HP-bar style slider with a square knob.
struct FGPixelSlider: View {
    @Binding var value: Double
    var range: ClosedRange<Double> = 0...1
    var step: Double?
    var label: String
    var format: (Double) -> String

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let fraction = (value - range.lowerBound) / max(0.0001, range.upperBound - range.lowerBound)
            let knob: CGFloat = 26
            let x = (width - knob) * CGFloat(min(max(fraction, 0), 1))
            ZStack(alignment: .leading) {
                let track = PixelRoundedRect(step: 2, steps: 1)
                track.fill(FG.slateDeep.opacity(0.85))
                    .frame(height: 14)
                track.inset(by: 3).fill(FG.grass)
                    .frame(width: max(0, x + knob / 2), height: 14)
                track.strokeBorder(FG.ink, lineWidth: 2).frame(height: 14)
                PixelRoundedRect(step: 2, steps: 1)
                    .fill(FG.paper)
                    .overlay(PixelRoundedRect(step: 2, steps: 1).strokeBorder(FG.ink, lineWidth: 3))
                    .frame(width: knob, height: knob)
                    .offset(x: x)
            }
            .frame(height: knob)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { gesture in
                let t = Double(min(max((gesture.location.x - knob / 2) / max(1, width - knob), 0), 1))
                update(range.lowerBound + t * (range.upperBound - range.lowerBound))
            })
        }
        .frame(height: 26)
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue(format(value))
        .accessibilityAdjustableAction { direction in
            let delta = step ?? (range.upperBound - range.lowerBound) / 20
            update(value + (direction == .increment ? delta : -delta))
        }
    }

    private func update(_ newValue: Double) {
        var clamped = min(max(newValue, range.lowerBound), range.upperBound)
        if let step, step > 0 {
            clamped = (clamped / step).rounded() * step
        }
        if clamped != value { value = clamped }
    }
}

// MARK: - Layout

/// Lays children out left to right, wrapping onto new lines.
struct FGFlowLayout: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 8
    private static let tolerance: CGFloat = 1

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var lineHeight: CGFloat = 0
        var widest: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > maxWidth + Self.tolerance {
                y += lineHeight + lineSpacing
                x = 0
                lineHeight = 0
            }
            x += size.width + spacing
            widest = max(widest, x - spacing)
            lineHeight = max(lineHeight, size.height)
        }
        return CGSize(width: proposal.width == nil ? widest : min(widest, maxWidth), height: y + lineHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var lineHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            // Bounds are rounded to device pixels; a line measured to fit
            // exactly must not wrap its last word over the next row.
            if x > bounds.minX, x + size.width > bounds.maxX + Self.tolerance {
                y += lineHeight + lineSpacing
                x = bounds.minX
                lineHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
    }
}
