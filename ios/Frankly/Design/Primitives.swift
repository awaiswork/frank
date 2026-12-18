import SwiftUI

// The web's `components/ui.tsx` and `components/bits.tsx`, as SwiftUI.

// MARK: - Motion

extension Animation {
    /// `--ease-frankly`: cubic-bezier(0.2, 0.8, 0.2, 1).
    static func frankly(_ duration: Double = 0.4) -> Animation {
        .timingCurve(0.2, 0.8, 0.2, 1, duration: duration)
    }
}

/// `animate-fade-up`: rises 12pt and fades in once, when the view first appears.
/// Collapses to nothing under Reduce Motion, like the CSS media query.
struct FadeUp: ViewModifier {
    var delay: Double = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .opacity(shown || reduceMotion ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : 12)
            .onAppear {
                guard !shown else { return }
                withAnimation(.frankly(0.4).delay(delay)) { shown = true }
            }
    }
}

extension View {
    func fadeUp(delay: Double = 0) -> some View { modifier(FadeUp(delay: delay)) }
}

// MARK: - Card

/// The surface everything sits on: 16pt radius, hairline border, soft shadow.
struct Card<Content: View>: View {
    var padding: EdgeInsets = EdgeInsets(top: 20, leading: 20, bottom: 20, trailing: 20)
    var border: Color = .line
    /// A colour washed in from the top-left corner and gone by 58% of the way across,
    /// as the daily note's `linear-gradient(165deg, mix(mood 8%, surface), surface 58%)`.
    var wash: Color?
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                let shape = RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                ZStack {
                    shape.fill(Color.surface)
                    if let wash {
                        shape.fill(LinearGradient(
                            stops: [.init(color: wash.opacity(0.08), location: 0), .init(color: .clear, location: 0.58)],
                            startPoint: UnitPoint(x: 0.37, y: 0),
                            endPoint: UnitPoint(x: 0.63, y: 1)
                        ))
                    }
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                    .strokeBorder(border, lineWidth: 1)
            )
            .cardShadow()
    }
}

extension EdgeInsets {
    static func all(_ v: CGFloat) -> EdgeInsets { EdgeInsets(top: v, leading: v, bottom: v, trailing: v) }
    static func hv(_ h: CGFloat, _ v: CGFloat) -> EdgeInsets { EdgeInsets(top: v, leading: h, bottom: v, trailing: h) }
    static let zero = EdgeInsets()
}

/// A 1pt `--line` rule between rows inside a card.
struct Hairline: View {
    var color: Color = .line
    var body: some View { color.frame(height: 1) }
}

// MARK: - Text roles

/// 11pt uppercase label with wide tracking, `--muted`.
struct SectionLabel: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text.uppercased())
            .font(.body(11, .semibold, relativeTo: .caption2))
            .tracking(1.1)
            .foregroundStyle(Color.muted)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Page title: Bricolage 24/600, tight tracking.
struct PageTitle: View {
    let title: String
    var subtitle: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.display(24))
                .tracking(-0.48)
                .foregroundStyle(Color.ink)
                .accessibilityAddTraits(.isHeader)
            if let subtitle {
                Text(subtitle)
                    .font(.body(14.5))
                    .foregroundStyle(Color.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A card row: title and hint on the left, a control on the right (`Row` in Settings).
struct LabeledRow<Trailing: View>: View {
    let label: String
    var hint: String?
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(label).font(.body(15, .semibold)).foregroundStyle(Color.ink)
                if let hint {
                    Text(hint)
                        .font(.body(13))
                        .foregroundStyle(Color.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // The value or control on the right never wraps: at large text sizes the
            // explanation on the left gives way instead, so an amount is never split.
            trailing
                .fixedSize(horizontal: true, vertical: false)
        }
    }
}

// MARK: - Buttons

/// Primary = solid ink on paper. Secondary = surface with a `line-2` border. Ghost = text.
/// There is no brand-coloured button, on purpose (design system §colour).
// MARK: - Tap targets

/// Grows what a finger can hit to at least 44×44pt (Apple's minimum) without moving a
/// pixel of what is drawn: the web's compact controls keep their size and spacing, and
/// the touch area quietly extends past them.
struct MinimumTapTarget: ViewModifier {
    static let side: CGFloat = 44
    @State private var size: CGSize = .zero

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGSize.self, of: \.size) { size = $0 }
            .contentShape(Rectangle().inset(by: -inset))
    }

    private var inset: CGFloat {
        let short = min(size.width, size.height)
        return short > 0 && short < Self.side ? (Self.side - short) / 2 : 0
    }
}

extension View {
    func minimumTapTarget() -> some View { modifier(MinimumTapTarget()) }
}

/// What `.plain` was used for — a control drawn entirely by its label — with the
/// minimum tap target applied, so a small "Skip" or "Yes" is still easy to hit.
struct TapButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .minimumTapTarget()
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

extension ButtonStyle where Self == TapButtonStyle {
    static var tap: TapButtonStyle { TapButtonStyle() }
}

struct FranklyButtonStyle: ButtonStyle {
    enum Variant { case primary, secondary, ghost }
    var variant: Variant = .primary
    var height: CGFloat = 44
    var fullWidth = false
    var fontSize: CGFloat = 14.5

    func makeBody(configuration: Configuration) -> some View {
        Inner(configuration: configuration, style: self)
    }

    private struct Inner: View {
        let configuration: Configuration
        let style: FranklyButtonStyle
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .font(.body(style.fontSize, .semibold))
                .lineLimit(1)
                // A button's label is never the thing that gives way in a tight row.
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, style.variant == .ghost ? 10 : style.height < 40 ? 14 : 20)
                .frame(minHeight: style.height)
                .frame(maxWidth: style.fullWidth ? .infinity : nil)
                .foregroundStyle(foreground)
                .background(background, in: RoundedRectangle(cornerRadius: Radius.input, style: .continuous))
                .overlay {
                    if style.variant == .secondary {
                        RoundedRectangle(cornerRadius: Radius.input, style: .continuous)
                            .strokeBorder(Color.line2, lineWidth: 1)
                    }
                }
                .minimumTapTarget()
                .opacity(isEnabled ? (configuration.isPressed ? 0.85 : 1) : 0.45)
                .animation(.frankly(0.15), value: configuration.isPressed)
        }

        private var foreground: Color {
            switch style.variant {
            case .primary: .paper
            case .secondary, .ghost: configuration.isPressed ? .ink : .ink2
            }
        }

        private var background: Color {
            switch style.variant {
            case .primary: .ink
            case .secondary: .surface
            case .ghost: .clear
            }
        }
    }
}

extension ButtonStyle where Self == FranklyButtonStyle {
    static var primary: FranklyButtonStyle { FranklyButtonStyle(variant: .primary) }
    static var secondary: FranklyButtonStyle { FranklyButtonStyle(variant: .secondary) }
    static var ghost: FranklyButtonStyle { FranklyButtonStyle(variant: .ghost) }
    static func primary(height: CGFloat = 44, fullWidth: Bool = false) -> FranklyButtonStyle {
        FranklyButtonStyle(variant: .primary, height: height, fullWidth: fullWidth)
    }
    static func secondary(height: CGFloat = 44, fullWidth: Bool = false) -> FranklyButtonStyle {
        FranklyButtonStyle(variant: .secondary, height: height, fullWidth: fullWidth)
    }
}

/// An underlined text link inside prose ("Try again", "Nudge the limit?").
struct InlineLink: View {
    let title: String
    var color: Color = .ink2
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).font(.body(13.5, .semibold)).underline().foregroundStyle(color)
        }
        .buttonStyle(.tap)
    }
}

// MARK: - Inputs

/// `TextInput`: 44pt, `field` fill, `line-2` border, 11pt radius, 16pt text.
struct FieldBox: ViewModifier {
    var height: CGFloat = 44
    var numeric = false
    var fontSize: CGFloat = 16

    func body(content: Content) -> some View {
        content
            .font(numeric ? .num(fontSize) : .body(fontSize))
            .foregroundStyle(Color.ink)
            .tint(Color.ink)
            .padding(.horizontal, 12)
            .frame(minHeight: height)
            .background(Color.field, in: RoundedRectangle(cornerRadius: Radius.input, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Radius.input, style: .continuous)
                    .strokeBorder(Color.line2, lineWidth: 1)
            )
    }
}

extension View {
    func fieldBox(height: CGFloat = 44, numeric: Bool = false, fontSize: CGFloat = 16) -> some View {
        modifier(FieldBox(height: height, numeric: numeric, fontSize: fontSize))
    }
}

/// A text field drawn the web's way, with a placeholder in `--faint`.
struct FranklyTextField: View {
    let placeholder: String
    @Binding var text: String
    var keyboard: UIKeyboardType = .default
    var numeric = false
    var secure = false
    var contentType: UITextContentType?
    var autocap: TextInputAutocapitalization = .sentences
    var height: CGFloat = 44
    var fontSize: CGFloat = 16
    var prefix: String?

    var body: some View {
        HStack(spacing: 6) {
            if let prefix {
                Text(prefix).font(.body(fontSize - 1)).foregroundStyle(Color.muted)
            }
            Group {
                if secure {
                    SecureField("", text: $text, prompt: prompt)
                } else {
                    TextField("", text: $text, prompt: prompt)
                }
            }
            .keyboardType(keyboard)
            .textContentType(contentType)
            .textInputAutocapitalization(autocap)
            .autocorrectionDisabled(numeric || secure || keyboard == .emailAddress)
        }
        .fieldBox(height: height, numeric: numeric, fontSize: fontSize)
    }

    private var prompt: Text {
        Text(placeholder).foregroundStyle(Color.faint)
    }
}

/// `Field`: a 13pt `ink-2` label above its control.
struct Field<Content: View>: View {
    let label: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.body(13, .medium)).foregroundStyle(Color.ink2)
            content
        }
    }
}

/// A menu that looks like the web's `<select>`: a field box with the current value.
struct SelectField<Value: Hashable>: View {
    let options: [(value: Value, label: String)]
    @Binding var selection: Value
    var height: CGFloat = 44
    var fontSize: CGFloat = 16
    var accessibilityLabel: String = ""

    var body: some View {
        Menu {
            Picker(accessibilityLabel, selection: $selection) {
                ForEach(options, id: \.value) { option in
                    Text(option.label).tag(option.value)
                }
            }
        } label: {
            HStack {
                Text(options.first { $0.value == selection }?.label ?? "")
                    .font(.body(fontSize))
                    .foregroundStyle(Color.ink)
                    .lineLimit(1)
                Spacer(minLength: 6)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.muted)
            }
            .padding(.horizontal, 12)
            .frame(minHeight: height)
            .background(Color.field, in: RoundedRectangle(cornerRadius: Radius.input, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Radius.input, style: .continuous)
                    .strokeBorder(Color.line2, lineWidth: 1)
            )
        }
        .accessibilityLabel(accessibilityLabel)
    }
}

/// A date in a field box, read and written as the API's `YYYY-MM-DD`.
struct DateField: View {
    @Binding var iso: String
    let timezone: String?
    var optional = false
    var height: CGFloat = 44

    var body: some View {
        let cal = CalendarDate.calendar(timezone)
        HStack {
            if optional && iso.isEmpty {
                Button("Pick a date") { iso = CalendarDate.today(timezone) }
                    .font(.body(15))
                    .foregroundStyle(Color.faint)
                    .buttonStyle(.tap)
                Spacer()
            } else {
                DatePicker(
                    "",
                    selection: Binding(
                        get: { CalendarDate.date(from: iso, timezone: timezone) ?? .now },
                        set: { iso = CalendarDate.string(from: $0, timezone: timezone) }
                    ),
                    displayedComponents: .date
                )
                .labelsHidden()
                .environment(\.timeZone, cal.timeZone)
                .tint(Color.ink)
                Spacer(minLength: 0)
                if optional {
                    Button {
                        iso = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(Color.faint)
                    }
                    .buttonStyle(.tap)
                    .accessibilityLabel("Clear date")
                }
            }
        }
        .padding(.horizontal, 8)
        .frame(minHeight: height)
        .background(Color.field, in: RoundedRectangle(cornerRadius: Radius.input, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Radius.input, style: .continuous)
                .strokeBorder(Color.line2, lineWidth: 1)
        )
    }
}

// MARK: - Chips and switches

/// Filter chip: active is solid ink, inactive is surface with a `line-2` border.
struct Chip: View {
    let label: String
    let active: Bool
    var dot: Color?
    var activeTint: Color?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let dot {
                    Circle().fill(dot).frame(width: 8, height: 8)
                }
                Text(label)
                    .font(.body(13.5, dot == nil ? .semibold : .medium))
                    .lineLimit(1)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .foregroundStyle(foreground)
            .background(background, in: Capsule())
            .overlay(Capsule().strokeBorder(border, lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.tap)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private var foreground: Color {
        if active { return activeTint == nil ? .paper : .ink }
        return .ink2
    }

    private var background: Color {
        guard active else { return .surface }
        return activeTint.map { $0.opacity(0.16) } ?? .ink
    }

    private var border: Color {
        guard active else { return .line2 }
        return activeTint ?? .ink
    }
}

/// The segmented pill on `--inset` (capture kinds, "I lent / I borrowed").
struct PillSwitch<Value: Hashable>: View {
    let options: [(value: Value, label: String)]
    @Binding var selection: Value
    var fontSize: CGFloat = 13

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.value) { option in
                let on = option.value == selection
                Button {
                    withAnimation(.frankly(0.2)) { selection = option.value }
                } label: {
                    Text(option.label)
                        .font(.body(fontSize, .semibold))
                        .lineLimit(1)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .foregroundStyle(on ? Color.ink : Color.muted)
                        .background {
                            if on {
                                Capsule().fill(Color.surface).cardShadow()
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.tap)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(4)
        .background(Color.inset, in: Capsule())
    }
}

// MARK: - Voice and states

/// The lowercase "frankly" callout box: the product's voice.
struct FranklyCallout<Content: View>: View {
    enum Tone { case neutral, go, wait, over }
    var tone: Tone = .neutral
    @ViewBuilder var content: Content

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            Text("frankly")
                .font(.display(13, .bold, relativeTo: .footnote))
                .foregroundStyle(accent)
            content
                .font(.body(13))
                .foregroundStyle(Color.ink)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(background, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var background: Color {
        switch tone {
        case .neutral: .surface2
        case .go: .goSoft
        case .wait: .waitSoft
        case .over: .overSoft
        }
    }

    private var accent: Color {
        switch tone {
        case .neutral: .ink
        case .go: .go
        case .wait: .wait
        case .over: .over
        }
    }
}

/// A failed panel, with a way out.
struct RetryLine: View {
    let message: String
    let retry: () async -> Void

    var body: some View {
        HStack(spacing: 8) {
            Text(message).font(.body(14)).foregroundStyle(Color.muted)
            Button {
                Task { await retry() }
            } label: {
                Text("Try again").font(.body(14, .semibold)).underline().foregroundStyle(Color.ink2)
            }
            .buttonStyle(.tap)
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Dashed empty state.
struct EmptyState: View {
    let title: String
    var hint: String?

    var body: some View {
        VStack(spacing: 4) {
            Text(title).font(.body(14.5, .semibold)).foregroundStyle(Color.ink2)
            if let hint {
                Text(hint).font(.body(13)).foregroundStyle(Color.muted)
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 20)
        .padding(.vertical, 40)
        .overlay(
            RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                .strokeBorder(Color.line2, style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
        )
    }
}

/// The soft breathing status dot.
struct BreathingDot: View {
    var color: Color = .go
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var bright = false

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 7, height: 7)
            .opacity(reduceMotion ? 1 : (bright ? 1 : 0.5))
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 1.7).repeatForever(autoreverses: true)) { bright = true }
            }
    }
}

/// The web's ring spinner: a `line-2` ring with an `ink` top.
struct RingSpinner: View {
    var size: CGFloat = 18
    @State private var turning = false

    var body: some View {
        Circle()
            .stroke(Color.line2, lineWidth: 2)
            .overlay(
                Circle().trim(from: 0, to: 0.25).stroke(Color.ink, style: StrokeStyle(lineWidth: 2, lineCap: .round))
            )
            .frame(width: size, height: size)
            .rotationEffect(.degrees(turning ? 360 : 0))
            .onAppear {
                withAnimation(.linear(duration: 0.7).repeatForever(autoreverses: false)) { turning = true }
            }
            .accessibilityLabel("Loading")
    }
}

/// A form's inline error line, in `--over`.
struct ErrorText: View {
    let message: String?

    var body: some View {
        if let message {
            Text(message)
                .font(.body(13))
                .foregroundStyle(Color.over)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// The `bg-inset` panel an inline form opens in (reconcile, settle up, revalue).
struct InsetPanel<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) { content }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.inset, in: RoundedRectangle(cornerRadius: Radius.input, style: .continuous))
    }
}

// MARK: - Layout

/// Wrapping row, like `flex-wrap`: children flow left to right and break onto new lines.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width {
                y += line + lineSpacing
                x = 0
                line = 0
            }
            x += size.width + spacing
            line = max(line, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: proposal.width ?? widest, height: y + line)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, line: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                y += line + lineSpacing
                x = bounds.minX
                line = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            line = max(line, size.height)
        }
    }
}

// MARK: - Month switcher

/// "‹ June 2026 ›" (`components/MonthSwitcher.tsx`).
struct MonthSwitcher: View {
    @Binding var month: String
    var size: CGFloat = 22

    var body: some View {
        HStack(spacing: 10) {
            arrow("chevron.left", "Previous month") { month = CalendarDate.shiftMonth(month, -1) }
            Text(CalendarDate.monthLabel(month))
                .font(.display(size))
                .tracking(-size * 0.02)
                .foregroundStyle(Color.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            arrow("chevron.right", "Next month") { month = CalendarDate.shiftMonth(month, 1) }
        }
    }

    private func arrow(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.ink2)
                .frame(width: 34, height: 34)
                .background(Color.surface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.line2))
        }
        .buttonStyle(.tap)
        .accessibilityLabel(label)
    }
}
