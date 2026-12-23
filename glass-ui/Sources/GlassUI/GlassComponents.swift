// Liquid Glass building blocks shared by macSteam, NotProton's pages and OnlineFix's pages.
import AppKit
import SwiftUI

// MARK: - Background

/// Frosted, see-through window background: the desktop and windows behind the app are
/// Gaussian-blurred, with a translucent wash on top — white in light mode, black in dark mode.
public struct FrostedBackground: View {
    @Environment(\.colorScheme) private var scheme

    /// How strong the wash over the blur is. Raise for a more solid frost, lower to see more through it.
    public var lightWash: Double
    public var darkWash: Double

    public init(lightWash: Double = 0.24, darkWash: Double = 0.0) {
        self.lightWash = lightWash
        self.darkWash = darkWash
    }

    public var body: some View {
        BehindWindowBlur()
            .overlay(scheme == .dark ? Color.black.opacity(darkWash) : Color.white.opacity(lightWash))
            .ignoresSafeArea()
    }
}

/// Wraps `NSVisualEffectView` in behind-window mode, which blurs whatever is behind the window.
public struct BehindWindowBlur: NSViewRepresentable {
    public var material: NSVisualEffectView.Material

    public init(material: NSVisualEffectView.Material = .underWindowBackground) {
        self.material = material
    }

    public func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.blendingMode = .behindWindow
        view.state = .active
        view.material = material
        return view
    }

    public func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.material = material
    }
}

// MARK: - Layout

/// Scrollable page body with a readable max width.
public struct PageScroll<Content: View>: View {
    public var maxWidth: CGFloat
    public var content: Content

    public init(maxWidth: CGFloat = 760, @ViewBuilder content: () -> Content) {
        self.maxWidth = maxWidth
        self.content = content()
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                content
            }
            .frame(maxWidth: maxWidth, alignment: .leading)
            .padding(.horizontal, 32)
            .padding(.vertical, 28)
            .frame(maxWidth: .infinity)
        }
        .scrollContentBackground(.hidden)
    }
}

public struct PageHeader<Trailing: View>: View {
    public let title: String
    public var subtitle: String?
    public var trailing: Trailing

    public init(title: String, subtitle: String? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = trailing()
    }

    public var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                if let subtitle {
                    Text(subtitle)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            trailing
        }
    }
}

extension PageHeader where Trailing == EmptyView {
    public init(title: String, subtitle: String? = nil) {
        self.init(title: title, subtitle: subtitle) { EmptyView() }
    }
}

// MARK: - Cards & rows

/// A titled group of rows on a single glass panel.
public struct GlassSection<Content: View>: View {
    public var title: String?
    public var footer: String?
    public var content: Content

    public init(title: String? = nil, footer: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.footer = footer
        self.content = content()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .textCase(.uppercase)
                    .tracking(0.7)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 8)
            }
            GlassCard { content }
            if let footer {
                Text(footer)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// A light card surface for lists and scrolling pages. Live Liquid Glass on every
/// row is expensive to recompose and render while scrolling; this keeps the subtle
/// translucent panel and border without a backdrop blur per card.
public struct GlassSurface: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    public var cornerRadius: CGFloat
    public var tint: Color?

    public init(cornerRadius: CGFloat, tint: Color? = nil) {
        self.cornerRadius = cornerRadius
        self.tint = tint
    }

    public func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background {
                ZStack {
                    shape.fill(scheme == .dark ? Color.white.opacity(0.055) : Color.white.opacity(0.55))
                    if let tint { shape.fill(tint) }
                }
            }
            .overlay {
                shape.strokeBorder(scheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.07),
                                   lineWidth: 0.75)
            }
    }
}

public extension View {
    @MainActor func glassSurface(cornerRadius: CGFloat, tint: Color? = nil) -> some View {
        modifier(GlassSurface(cornerRadius: cornerRadius, tint: tint))
    }
}

public struct GlassCard<Content: View>: View {
    public var cornerRadius: CGFloat
    public var content: Content

    public init(cornerRadius: CGFloat = 28, @ViewBuilder content: () -> Content) {
        self.cornerRadius = cornerRadius
        self.content = content()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassSurface(cornerRadius: cornerRadius)
    }
}

public struct GlassRow<Accessory: View>: View {
    public let title: String
    public var subtitle: String?
    public var status: StatusKind?
    public var accessory: Accessory

    public init(title: String, subtitle: String? = nil, status: StatusKind? = nil,
                @ViewBuilder accessory: () -> Accessory) {
        self.title = title
        self.subtitle = subtitle
        self.status = status
        self.accessory = accessory()
    }

    public var body: some View {
        HStack(spacing: 12) {
            if let status { StatusDot(kind: status) }
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.body.weight(.medium))
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineSpacing(1.5)
                        .contentTransition(.opacity)
                }
            }
            Spacer(minLength: 16)
            accessory
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 15)
    }
}

extension GlassRow where Accessory == EmptyView {
    public init(title: String, subtitle: String? = nil, status: StatusKind? = nil) {
        self.init(title: title, subtitle: subtitle, status: status) { EmptyView() }
    }
}

public struct RowDivider: View {
    public init() {}

    public var body: some View {
        Divider().padding(.leading, 20).opacity(0.5)
    }
}

// MARK: - Status

public enum StatusKind: Sendable {
    case ok, warning, error, inactive

    public var color: Color {
        switch self {
        case .ok: .green
        case .warning: .orange
        case .error: .red
        case .inactive: .secondary
        }
    }
}

public struct StatusDot: View {
    public let kind: StatusKind
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(kind: StatusKind) {
        self.kind = kind
    }

    public var body: some View {
        Circle()
            .fill(kind.color)
            .frame(width: 8, height: 8)
            .shadow(color: kind.color.opacity(0.7), radius: 4)
            .background {
                if kind == .ok {
                    StatusPulseHalo(color: kind.color, animated: !reduceMotion)
                }
            }
            .animation(reduceMotion ? nil : .smooth, value: kind)
    }
}

/// A single Core Animation pulse behind an "ok" status dot. Keeping the repeating
/// halo in Core Animation leaves SwiftUI's render loop idle; a SwiftUI
/// `phaseAnimator` here re-rendered the whole window at 60 fps while it was visible.
private struct StatusPulseHalo: NSViewRepresentable {
    let color: Color
    let animated: Bool

    func makeNSView(context: Context) -> StatusPulseHaloView {
        StatusPulseHaloView()
    }

    func updateNSView(_ view: StatusPulseHaloView, context: Context) {
        view.update(color: NSColor(color), animated: animated)
    }
}

final class StatusPulseHaloView: NSView {
    private let halo = CAShapeLayer()
    private var color = NSColor.systemGreen
    private var animated = true

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
        halo.fillColor = color.cgColor
        halo.opacity = 0
        layer?.addSublayer(halo)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isOpaque: Bool { false }

    override func makeBackingLayer() -> CALayer { CALayer() }

    override func layout() {
        super.layout()
        if halo.superlayer == nil { layer?.addSublayer(halo) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        halo.frame = bounds
        halo.path = CGPath(ellipseIn: bounds, transform: nil)
        CATransaction.commit()
    }

    func update(color: NSColor, animated: Bool) {
        self.color = color
        self.animated = animated
        halo.fillColor = color.cgColor
        if animated {
            startPulsing()
        } else {
            halo.removeAnimation(forKey: "pulse")
            halo.opacity = 0
        }
    }

    private func startPulsing() {
        guard animated, halo.animation(forKey: "pulse") == nil else { return }
        let scale = CABasicAnimation(keyPath: "transform.scale")
        scale.fromValue = 1.0
        scale.toValue = 2.6
        let opacity = CABasicAnimation(keyPath: "opacity")
        opacity.fromValue = 0.8
        opacity.toValue = 0.0
        let group = CAAnimationGroup()
        group.animations = [scale, opacity]
        group.duration = 1.8
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        group.repeatCount = .infinity
        group.isRemovedOnCompletion = false
        halo.add(group, forKey: "pulse")
    }
}

/// Shows a value, or a dimmed dash when the value hasn't been filled in yet.
public struct ValueText: View {
    public let value: String?

    public init(value: String?) {
        self.value = value
    }

    public var body: some View {
        if let value, !value.isEmpty {
            Text(value).foregroundStyle(.secondary)
        } else {
            Text("—").foregroundStyle(.tertiary)
        }
    }
}

// MARK: - Inputs

public struct GlassSearchField: View {
    public let prompt: String
    @Binding public var text: String
    public var large: Bool
    public var onSubmit: () -> Void

    @FocusState private var isFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(prompt: String, text: Binding<String>, large: Bool = false,
                onSubmit: @escaping () -> Void = {}) {
        self.prompt = prompt
        self._text = text
        self.large = large
        self.onSubmit = onSubmit
    }

    public var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(isFocused ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                .symbolEffect(.bounce, value: isFocused)
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .focused($isFocused)
                .onSubmit(onSubmit)
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.tertiary)
                .accessibilityLabel("Clear search")
                .transition(.scale.combined(with: .opacity))
            }
        }
        .font(large ? .title3 : .body)
        .padding(.horizontal, large ? 20 : 16)
        .padding(.vertical, large ? 14 : 10)
        .glassEffect(.regular.tint(isFocused ? Color.accentColor.opacity(0.12) : nil).interactive(), in: .capsule)
        .overlay(Capsule().strokeBorder(Color.accentColor.opacity(isFocused ? 0.45 : 0), lineWidth: 1))
        .scaleEffect(isFocused ? 1.005 : 1)
        .animation(reduceMotion ? nil : .smooth(duration: 0.25), value: isFocused)
        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: text.isEmpty)
    }
}

/// Text field for use inside a glass card (avoids glass-on-glass).
public struct InsetField: View {
    public let prompt: String
    @Binding public var text: String

    @FocusState private var isFocused: Bool

    public init(prompt: String, text: Binding<String>) {
        self.prompt = prompt
        self._text = text
    }

    public var body: some View {
        TextField(prompt, text: $text)
            .textFieldStyle(.plain)
            .focused($isFocused)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.primary.opacity(isFocused ? 0.09 : 0.06), in: .capsule)
            .overlay(
                Capsule().strokeBorder(
                    isFocused ? AnyShapeStyle(Color.accentColor.opacity(0.6)) : AnyShapeStyle(.primary.opacity(0.08)),
                    lineWidth: isFocused ? 1.2 : 1
                )
            )
            .animation(.smooth(duration: 0.2), value: isFocused)
    }
}

/// Hidden text field for secrets inside a glass card.
public struct InsetSecureField: View {
    public let prompt: String
    @Binding public var text: String
    public var onSubmit: () -> Void

    @FocusState private var isFocused: Bool

    public init(prompt: String, text: Binding<String>, onSubmit: @escaping () -> Void = {}) {
        self.prompt = prompt
        self._text = text
        self.onSubmit = onSubmit
    }

    public var body: some View {
        SecureField(prompt, text: $text)
            .textFieldStyle(.plain)
            .focused($isFocused)
            .onSubmit(onSubmit)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.primary.opacity(isFocused ? 0.09 : 0.06), in: .capsule)
            .overlay(
                Capsule().strokeBorder(
                    isFocused ? AnyShapeStyle(Color.accentColor.opacity(0.6)) : AnyShapeStyle(.primary.opacity(0.08)),
                    lineWidth: isFocused ? 1.2 : 1
                )
            )
            .animation(.smooth(duration: 0.2), value: isFocused)
    }
}

// MARK: - Empty states & heroes

public struct GlassEmptyState<Actions: View>: View {
    public let symbol: String
    public let title: String
    public var message: String?
    public var actions: Actions

    @State private var appeared = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(symbol: String, title: String, message: String? = nil,
                @ViewBuilder actions: () -> Actions) {
        self.symbol = symbol
        self.title = title
        self.message = message
        self.actions = actions()
    }

    public var body: some View {
        VStack(spacing: 16) {
            GlassIcon(symbol: symbol, size: 76)
                .scaleEffect(appeared ? 1 : 0.8)
                .opacity(appeared ? 1 : 0)
            VStack(spacing: 6) {
                Text(title).font(.title3.weight(.semibold))
                if let message {
                    Text(message)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 340)
                }
            }
            actions
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            withAnimation(reduceMotion ? nil : .spring(duration: 0.5, bounce: 0.35).delay(0.08)) {
                appeared = true
            }
        }
    }
}

extension GlassEmptyState where Actions == EmptyView {
    public init(symbol: String, title: String, message: String? = nil) {
        self.init(symbol: symbol, title: title, message: message) { EmptyView() }
    }
}

public struct GlassIcon: View {
    public let symbol: String
    public var size: CGFloat
    public var tint: Color?

    public init(symbol: String, size: CGFloat = 76, tint: Color? = nil) {
        self.symbol = symbol
        self.size = size
        self.tint = tint
    }

    public var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.4, weight: .medium))
            .foregroundStyle(tint.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.secondary))
            .symbolRenderingMode(.hierarchical)
            .contentTransition(.symbolEffect(.replace))
            .frame(width: size, height: size)
            .glassEffect(.regular.tint(tint?.opacity(0.25)), in: .circle)
            .animation(.smooth(duration: 0.35), value: symbol)
    }
}

/// Floating row of glass buttons pinned to the bottom of a page.
public struct GlassActionBar<Content: View>: View {
    public var content: Content

    public init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    public var body: some View {
        GlassEffectContainer(spacing: 10) {
            HStack(spacing: 10) {
                Spacer()
                content
            }
        }
        .controlSize(.large)
        .padding(.horizontal, 24)
        .padding(.bottom, 20)
    }
}

/// Centered status hero with a floating action bar (Install, Repair Steam).
public struct HeroPage<Actions: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    public let symbol: String
    public let tint: Color?
    public let title: String
    public var subtitle: String
    public var footnote: String
    public var isBusy: Bool
    public var actions: Actions

    public init(symbol: String, tint: Color?, title: String, subtitle: String = "",
                footnote: String = "", isBusy: Bool = false,
                @ViewBuilder actions: () -> Actions) {
        self.symbol = symbol
        self.tint = tint
        self.title = title
        self.subtitle = subtitle
        self.footnote = footnote
        self.isBusy = isBusy
        self.actions = actions()
    }

    public var body: some View {
        VStack(spacing: 18) {
            GlassIcon(symbol: symbol, size: 112, tint: tint)
            VStack(spacing: 8) {
                Text(title)
                    .font(.system(size: 30, weight: .semibold, design: .rounded))
                    .multilineTextAlignment(.center)
                    .contentTransition(.interpolate)
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 420)
                        .transition(.opacity)
                }
                if !footnote.isEmpty {
                    Text(footnote)
                        .font(.callout.weight(.semibold))
                        .monospacedDigit()
                        .textSelection(.enabled)
                        .contentTransition(.numericText())
                        .transition(.opacity)
                }
            }
        }
        .padding(32)
        .animation(.smooth(duration: 0.4), value: title)
        .animation(.smooth(duration: 0.4), value: subtitle)
        .animation(.smooth(duration: 0.4), value: footnote)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            GlassActionBar {
                if isBusy {
                    ProgressView().controlSize(.small).transition(.opacity)
                }
                actions
            }
            .animation(.smooth, value: isBusy)
        }
    }
}

// MARK: - Artwork

/// Steam header-style artwork (460×215) with a placeholder until an image URL is supplied.
public struct Artwork: View {
    public var url: URL?
    public var width: CGFloat
    public var cornerRadius: CGFloat
    public var placeholderSymbol: String

    public init(url: URL? = nil, width: CGFloat = 150, cornerRadius: CGFloat = 14,
                placeholderSymbol: String = "gamecontroller") {
        self.url = url
        self.width = width
        self.cornerRadius = cornerRadius
        self.placeholderSymbol = placeholderSymbol
    }

    public var body: some View {
        ZStack {
            Rectangle().fill(.primary.opacity(0.07))
            if let url {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image.resizable().aspectRatio(contentMode: .fill)
                    } else {
                        placeholder
                    }
                }
            } else {
                placeholder
            }
        }
        .frame(width: width, height: width * 215 / 460)
        .clipShape(.rect(cornerRadius: cornerRadius))
        .overlay(RoundedRectangle(cornerRadius: cornerRadius).strokeBorder(.primary.opacity(0.08)))
    }

    private var placeholder: some View {
        Image(systemName: placeholderSymbol)
            .font(.system(size: width * 0.16))
            .foregroundStyle(.tertiary)
    }
}

// MARK: - Motion

/// Page change: the new page rises slightly while the old one dissolves.
public struct PageTransition: Transition {
    public init() {}

    public func body(content: Content, phase: TransitionPhase) -> some View {
        content
            .opacity(phase.isIdentity ? 1 : 0)
            .scaleEffect(phase == .willAppear ? 0.985 : (phase == .didDisappear ? 1.01 : 1))
            .offset(y: phase == .willAppear ? 6 : 0)
    }
}

/// Subtle lift on hover for clickable cards and list rows.
public struct HoverLift: ViewModifier {
    @State private var isHovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init() {}

    public func body(content: Content) -> some View {
        content
            .offset(y: isHovering && !reduceMotion ? -1 : 0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovering)
            .onHover { isHovering = $0 }
    }
}

extension View {
    /// Subtle lift on hover for clickable cards and list rows.
    @MainActor public func hoverLift() -> some View { modifier(HoverLift()) }
}
