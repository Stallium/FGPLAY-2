import PlayerCore
import SwiftUI

// Building blocks for the settings screens: windows with a coloured tab over
// the walls of the hero's house, and rows with a pixel icon. They replace
// system Forms and Lists so every menu shares the look of the library.

// MARK: - Page and sections

private struct FGIsPushedKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// The page came from another one, so it carries a way back.
    var fgIsPushed: Bool {
        get { self[FGIsPushedKey.self] }
        set { self[FGIsPushedKey.self] = newValue }
    }
}

/// A settings screen: the house (or the background the player chose), a
/// raised title and a column of windows of a comfortable reading width.
struct FGPage<Content: View>: View {
    let title: String
    /// The living room above the windows, for the first page.
    var showsLivingRoom = false
    @ViewBuilder var content: () -> Content
    @Environment(\.fgBackdrop) private var backdrop
    @Environment(\.fgScreenShape) private var screenShape
    /// Half open like a book: the title keeps off the hinge.
    @State private var isBook = false

    private var showsHouse: Bool { backdrop == .pixelWorld }
    private var wall: CGFloat { showsLivingRoom ? FGLivingRoom.wall : 60 }

    var body: some View {
        GeometryReader { proxy in
            let insets = proxy.safeAreaInsets, top = insets.top
            let shape = screenShape.matching(CGSize(width: proxy.size.width + insets.leading + insets.trailing,
                                                    height: proxy.size.height + insets.top + insets.bottom))
            let hinge = shape.fold.flatMap { $0.isHorizontal ? nil : $0 }
            ScrollView {
                VStack(spacing: 0) {
                    if showsLivingRoom, showsHouse {
                        FGLivingRoom(hinge: hinge.flatMap { $0.isHalfOpen ? $0.frame : nil })
                    }
                    // Opened sideways, the windows go on two pages.
                    let isWide = hinge != nil
                    let windows = hinge.map { AnyLayout(FGPagesLayout(fold: $0.frame, isHalfOpen: $0.isHalfOpen, insets: insets)) }
                        ?? AnyLayout(VStackLayout(alignment: .leading, spacing: 20))
                    windows { content() }
                        .padding(.horizontal, isWide ? 0 : 14)
                        .padding(.leading, isWide ? 0 : insets.leading)
                        .padding(.trailing, isWide ? 0 : insets.trailing)
                        .padding(.top, 10)
                        .padding(.bottom, 36)
                        .frame(maxWidth: isWide ? .infinity : 680 + insets.leading + insets.trailing)
                        .frame(maxWidth: .infinity)
                }
                .frame(minHeight: proxy.size.height, alignment: .top)
                .background {
                    if showsHouse {
                        FGRoomBackground(wall: top + wall).padding(.top, -top).padding(.bottom, -200)
                    }
                }
                // Beside the camera of a closed phone the scroll view keeps a
                // margin of its own, which would leave the room short.
                .ignoresSafeArea(edges: .horizontal)
            }
            // The room reaches the edges beside the camera too.
            .ignoresSafeArea(.container, edges: .horizontal)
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
            .fgOnChange(of: hinge?.isHalfOpen == true, initial: true) { _, isHalfOpen in isBook = isHalfOpen }
        }
        .modifier(FGPageBar(title: title, isBook: isBook))
    }
}

/// The name of a page and its way back, in the app's lettering.
struct FGPageBar: ViewModifier {
    let title: String
    /// Half open like a book: the title keeps off the hinge.
    var isBook = false
    @Environment(\.fgIsPushed) private var isPushed
    @Environment(\.dismiss) private var dismiss

    private var name: some View {
        PixelText(title, size: .title, tone: .white)
            .accessibilityAddTraits(.isHeader)
    }

    func body(content: Content) -> some View {
        content
            // With nothing in the middle the system would write its own there.
            .navigationTitle(isBook ? "" : title)
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarBackButtonHidden(isPushed)
            .background { if isPushed { FGSwipeBack() } }
            .toolbar {
                ToolbarItem(placement: .principal) {
                    if !isBook { name }
                }
                if isPushed {
                    FGBarItem(placement: .topBarLeading) {
                        Button { dismiss() } label: { FGPixelIcon(.iconBack) }
                            .buttonStyle(FGPixelButtonStyle(face: .paper, minWidth: 44, minHeight: 40, horizontalPadding: 4))
                            .accessibilityLabel("Atrás")
                    }
                }
                if isBook {
                    FGBarItem(placement: .topBarLeading) { name }
                }
            }
    }
}

/// The windows of a page on both sides of the hinge, read like a book: the
/// first ones on the left and the rest on the right.
struct FGPagesLayout: Layout {
    /// Across the whole window, like the page.
    let fold: CGRect
    let isHalfOpen: Bool
    let insets: EdgeInsets
    var spacing: CGFloat = 20

    /// Where to turn the page so that both end as level as they can.
    static func turn(_ heights: [CGFloat], spacing: CGFloat) -> Int {
        func height(_ part: ArraySlice<CGFloat>) -> CGFloat { part.reduce(0, +) + spacing * CGFloat(max(0, part.count - 1)) }
        guard heights.count > 1 else { return heights.count }
        return (1..<heights.count).min { max(height(heights[..<$0]), height(heights[$0...])) < max(height(heights[..<$1]), height(heights[$1...])) } ?? 1
    }

    private func pages(width: CGFloat) -> (left: CGFloat, right: CGFloat, width: CGFloat) {
        let page = min(fold.minX - insets.leading, width - insets.trailing - fold.maxX) - 14 - 8
        return (fold.minX - 8 - page, fold.maxX + 8, max(1, page))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        let width = proposal.width ?? fold.maxX * 2
        let frames = frames(width: width, subviews: subviews)
        return CGSize(width: width, height: frames.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        for (subview, frame) in zip(subviews, frames(width: bounds.width, subviews: subviews)) {
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                          proposal: ProposedViewSize(width: frame.width, height: frame.height))
        }
    }

    private func frames(width: CGFloat, subviews: Subviews) -> [CGRect] {
        let pages = pages(width: width)
        if subviews.count == 1, !isHalfOpen {
            // Flat, a single window stays in the middle.
            let wide = min(680, width - insets.leading - insets.trailing - 28)
            let height = subviews[0].sizeThatFits(ProposedViewSize(width: wide, height: nil)).height
            return [CGRect(x: insets.leading + (width - insets.leading - insets.trailing - wide) / 2, y: 0, width: wide, height: height)]
        }
        let heights = subviews.map { $0.sizeThatFits(ProposedViewSize(width: pages.width, height: nil)).height }
        let turn = Self.turn(heights, spacing: spacing)
        var y: CGFloat = 0
        return heights.enumerated().map { index, height in
            if index == turn { y = 0 }
            defer { y += height + spacing }
            return CGRect(x: index < turn ? pages.left : pages.right, y: y, width: pages.width, height: height)
        }
    }
}

/// A toolbar item without the glass capsule of iOS 26: the pixel buttons
/// bring their own frame.
struct FGBarItem<Content: View>: ToolbarContent {
    let placement: ToolbarItemPlacement
    @ViewBuilder var content: () -> Content

    var body: some ToolbarContent {
        if #available(iOS 26.0, *) {
            ToolbarItem(placement: placement, content: content).sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: placement, content: content)
        }
    }
}

/// Keeps the swipe from the left edge on screens that draw their own way back.
struct FGSwipeBack: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Probe { Probe() }
    func updateUIViewController(_ controller: Probe, context: Context) {}

    final class Probe: UIViewController, UIGestureRecognizerDelegate {
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            navigationController?.interactivePopGestureRecognizer?.delegate = self
            navigationController?.interactivePopGestureRecognizer?.isEnabled = true
        }

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            (navigationController?.viewControllers.count ?? 0) > 1
        }
    }
}

extension View {
    /// Before iOS 26 the back button and the toolbar buttons are bare glyphs
    /// in the accent colour, and they get lost over the sky backgrounds. A
    /// material bar gives them the contrast that the glass buttons of iOS 26
    /// already have; iOS 26 and later keep the transparent bar.
    @ViewBuilder
    func fgReadableNavigationBar() -> some View {
        if #available(iOS 26.0, *) {
            self
        } else {
            toolbarBackground(.visible, for: .navigationBar)
        }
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
                if #available(iOS 18.0, *) {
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

/// The rows of an `FGSection` before iOS 18, which has no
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
            .frame(minWidth: 30, minHeight: 30)
    }
}

/// The parts of a row, side by side; one below the other with the large
/// letters of Accessibility, which need the whole width.
struct FGRowStack<Content: View>: View {
    var spacing: CGFloat = 10
    @ViewBuilder var content: () -> Content
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 4) { content() }
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            HStack(alignment: .center, spacing: spacing) { content() }
        }
    }
}

/// A name and its value on one line, or the value underneath on a page so
/// narrow that a word would break. The third part only tells how much the
/// value needs.
struct FGNameAndValue: Layout {
    var spacing: CGFloat = 18

    private func isOneLine(_ subviews: Subviews, width: CGFloat) -> Bool {
        subviews[0].sizeThatFits(.unspecified).width + spacing + subviews[2].sizeThatFits(.unspecified).width <= width
    }

    /// The name on the left and the value on the right, in their row.
    private func sizes(_ subviews: Subviews, width: CGFloat) -> (name: CGSize, value: CGSize) {
        let name = subviews[0].sizeThatFits(ProposedViewSize(width: width, height: nil))
        let room = isOneLine(subviews, width: width) ? width - name.width - spacing : width
        return (name, subviews[1].sizeThatFits(ProposedViewSize(width: room, height: nil)))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        let ideal = subviews[0].sizeThatFits(.unspecified).width + spacing + subviews[1].sizeThatFits(.unspecified).width
        let width = proposal.width.map { $0.isFinite ? $0 : ideal } ?? ideal, sizes = sizes(subviews, width: width)
        return CGSize(width: width, height: isOneLine(subviews, width: width)
            ? max(sizes.name.height, sizes.value.height) : sizes.name.height + sizes.value.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        let sizes = sizes(subviews, width: bounds.width), isOneLine = isOneLine(subviews, width: bounds.width)
        subviews[0].place(at: CGPoint(x: bounds.minX, y: isOneLine ? bounds.midY - sizes.name.height / 2 : bounds.minY),
                          proposal: ProposedViewSize(sizes.name))
        subviews[1].place(at: CGPoint(x: bounds.maxX - sizes.value.width,
                                      y: isOneLine ? bounds.midY - sizes.value.height / 2 : bounds.maxY - sizes.value.height),
                          proposal: ProposedViewSize(sizes.value))
        subviews[2].place(at: bounds.origin, proposal: .zero)
    }
}

/// As wide as the longest word of a value, and never seen.
private struct FGLongestWord: View {
    let text: String

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(text.split(separator: " ").enumerated()), id: \.offset) { _, word in FGRowValue(String(word)).fixedSize() }
        }
        .frame(height: 0)
        .hidden()
        .accessibilityHidden(true)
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
        FGRowStack {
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

/// Opens another screen.
struct FGNavigationRow<Destination: View>: View {
    let title: String
    var systemImage: String?
    var tint: Color = FG.sky
    var subtitle: String?
    var value: String?
    @ViewBuilder var destination: () -> Destination

    var body: some View {
        NavigationLink(destination: { destination().environment(\.fgIsPushed, true).fgReadableNavigationBar() }) {
            FGRowStack {
                FGRowLabel(title: title, systemImage: systemImage, tint: tint, subtitle: subtitle)
                Spacer(minLength: 8)
                if let value {
                    FGRowValue(value)
                }
                FGChevron()
            }
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Group {
            if subtitle == nil, !dynamicTypeSize.isAccessibilitySize {
                FGNameAndValue { label; menu; FGLongestWord(text: value).padding(.trailing, 20) }
            } else {
                FGRowStack { label; Spacer(minLength: 8); menu }
            }
        }
        .padding(.vertical, 8)
    }

    private var value: String { options.first(where: { $0.value == selection })?.title ?? "" }
    private var label: some View { FGRowLabel(title: title, systemImage: systemImage, tint: tint, subtitle: subtitle) }
    private var menu: some View {
        Menu {
            Picker(title, selection: $selection) {
                ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                    Text(option.title).tag(option.value)
                }
            }
        } label: {
            HStack(spacing: 8) {
                FGRowValue(value)
                FGChevron()
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(title)
        .accessibilityValue(value)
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
            FGRowStack(spacing: 8) {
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
        FGRowStack {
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
        // A value that does not fit goes on to another line: never cut short.
        FGNameAndValue(spacing: 8) {
            FGRowLabel(title: title, systemImage: systemImage, tint: tint)
            FGRowValue(value).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            FGLongestWord(text: value)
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
        .buttonStyle(.plain)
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
        // The whole row answers, not only the little switch.
        Button {
            withAnimation(.easeOut(duration: 0.12)) { configuration.isOn.toggle() }
        } label: {
            FGRowStack {
                configuration.label
                Spacer(minLength: 8)
                FGPixelSwitch(isOn: configuration.isOn)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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

/// Small pixel button for toolbars ("Hecho").
struct FGToolbarButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).fgText(.body, bold: true)
        }
        .buttonStyle(FGChipStyle(isSelected: true))
        .accessibilityLabel(title)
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
