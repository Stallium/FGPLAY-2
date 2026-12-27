import SwiftUI

// FGplay 2 runs from iOS 16.0. These helpers call the newer SwiftUI API
// unchanged wherever the system has it, and only iOS 16 (or 17, for the
// iOS 18 API) takes the fallback described in each one.

extension View {
    /// `onChange(of:initial:_:)`, iOS 17. On iOS 16 the one-argument form
    /// gets the previous value from the closure the last update captured,
    /// and `initial` runs the action the first time the view appears.
    func fgOnChange<Value: Equatable>(
        of value: Value,
        initial: Bool = false,
        _ action: @escaping (_ oldValue: Value, _ newValue: Value) -> Void
    ) -> some View {
        modifier(FGChangeObserver(value: value, initial: initial, action: action))
    }

    /// `onChange(of:initial:_:)` with an action that ignores the values.
    func fgOnChange<Value: Equatable>(
        of value: Value,
        initial: Bool = false,
        _ action: @escaping () -> Void
    ) -> some View {
        modifier(FGChangeObserver(value: value, initial: initial) { _, _ in action() })
    }

    /// `scrollBounceBehavior(.basedOnSize)`, iOS 16.4. Before that the
    /// scroll view always bounces.
    @ViewBuilder
    func fgScrollBouncesOnlyWhenScrollable() -> some View {
        if #available(iOS 16.4, *) {
            scrollBounceBehavior(.basedOnSize)
        } else {
            self
        }
    }

    /// `presentationBackground(_:)`, iOS 16.4. Before that the sheet keeps
    /// the system background.
    @ViewBuilder
    func fgPresentationBackground(_ color: Color) -> some View {
        if #available(iOS 16.4, *) {
            presentationBackground(color)
        } else {
            self
        }
    }

    /// `safeAreaPadding(_:)`, iOS 17. On iOS 16 a plain padding, the same
    /// for a view that already sits inside the safe area.
    @ViewBuilder
    func fgSafeAreaPadding(_ length: CGFloat) -> some View {
        if #available(iOS 17.0, *) {
            safeAreaPadding(length)
        } else {
            padding(length)
        }
    }

    /// A symbol that keeps turning while `isActive` (iOS 18); a still symbol
    /// before.
    @ViewBuilder
    func fgRotatingSymbol(isActive: Bool) -> some View {
        if #available(iOS 18.0, *) {
            symbolEffect(.rotate, options: .repeating, isActive: isActive)
        } else {
            self
        }
    }
}

private struct FGChangeObserver<Value: Equatable>: ViewModifier {
    let value: Value
    let initial: Bool
    let action: (Value, Value) -> Void
    @State private var hasRunInitialAction = false

    func body(content: Content) -> some View {
        if #available(iOS 17.0, *) {
            content.onChange(of: value, initial: initial, action)
        } else {
            content
                .onAppear {
                    guard initial, !hasRunInitialAction else { return }
                    hasRunInitialAction = true
                    action(value, value)
                }
                .onChange(of: value) { [value] newValue in
                    action(value, newValue)
                }
        }
    }
}

/// `ContentUnavailableView(_:systemImage:description:)`, iOS 17, drawn
/// with the same parts on iOS 16.
struct FGUnavailableView: View {
    let title: LocalizedStringKey
    let systemImage: String
    let description: Text?

    init(_ title: LocalizedStringKey, systemImage: String, description: Text? = nil) {
        self.title = title
        self.systemImage = systemImage
        self.description = description
    }

    var body: some View {
        if #available(iOS 17.0, *) {
            ContentUnavailableView(title, systemImage: systemImage, description: description)
        } else {
            VStack(spacing: 8) {
                Image(systemName: systemImage)
                    .font(.system(size: 48))
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 8)
                Text(title)
                    .font(.title2.bold())
                if let description {
                    description
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            .multilineTextAlignment(.center)
            .padding(32)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// SF Symbols newer than the running system draw nothing. Each one used
/// here is paired with the closest symbol iOS 16 has; newer systems keep
/// the original.
enum FGSymbol {
    static func named(_ name: String) -> String {
        if #available(iOS 18.0, *) { return name }
        if let fallback = iOS18Symbols[name] { return fallback }
        if #available(iOS 17.0, *) { return name }
        return iOS17Symbols[name] ?? name
    }

    private static let iOS18Symbols = [
        "arrow.trianglehead.2.clockwise": "arrow.triangle.2.circlepath",
    ]

    private static let iOS17Symbols = [
        "battery.25percent": "battery.25",
        "battery.75percent": "battery.75",
        "circle.righthalf.filled.inverse": "circle.righthalf.filled",
        "gauge.with.dots.needle.33percent": "gauge.low",
        "gauge.with.dots.needle.67percent": "gauge.high",
        "photo.badge.arrow.down": "square.and.arrow.down",
        "photo.badge.plus": "photo.on.rectangle",
        "rectangle.portrait.rotate": "rotate.right",
    ]
}
