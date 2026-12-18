import SwiftUI

/// Ask Frankly (`pages/Advisor.tsx`). Reachable only when `/features` turns the advisor
/// on (the shell refuses the route otherwise), so unlike the web there is no "coming
/// soon" state: an App Store build never shows a feature it can't use.
struct AdvisorView: View {
    let user: UserOut

    @Environment(\.currency) private var currency
    @State private var question = ""
    @State private var partial = ""
    @State private var verdict: AdviceVerdict?
    @State private var streaming = false
    @State private var error: String?
    @State private var history: [AdviceHistoryOut]?
    @State private var task: Task<Void, Never>?
    /// A question held back until the reader agrees to it going to Anthropic.
    @State private var awaitingConsent: String?

    private var suggestions: [(String, String)] {
        let m = Money.convention(for: currency).mark
        return [
            ("Headphones", "Should I buy 240\(m) headphones?"),
            ("Weekend trip", "Should I take a 480\(m) weekend trip?"),
            ("New laptop", "Should I buy a 1200\(m) laptop?"),
            ("Coffee", "Should I get a 3,50\(m) coffee?"),
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Ask Frankly").font(.display(24)).tracking(-0.48).foregroundStyle(Color.ink)
                Text("Thinking about a purchase? Frankly checks your real budgets and goals, then gives you a straight answer.")
                    .font(.body(14.5)).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 10) {
                TextField("", text: Binding(get: { question }, set: { question = String($0.prefix(300)) }),
                          prompt: Text("Should I buy…").foregroundStyle(Color.faint))
                    .font(.body(16)).foregroundStyle(Color.ink)
                    .submitLabel(.send)
                    .onSubmit { ask(question) }
                    .accessibilityLabel("Your question")
                Button(streaming ? "Thinking…" : "Ask") { ask(question) }
                    .buttonStyle(.primary)
                    .disabled(streaming || question.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(.leading, 18).padding(.trailing, 8).padding(.vertical, 8)
            .background(Color.surface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).strokeBorder(Color.line2))
            .cardShadow()

            if let held = awaitingConsent {
                ConsentCard {
                    AiConsent.give(for: user.id)
                    ask(held)
                } decline: {
                    awaitingConsent = nil
                }
            }

            if !streaming && verdict == nil && awaitingConsent == nil {
                FlowLayout(spacing: 10) {
                    ForEach(suggestions, id: \.0) { label, q in
                        Button { ask(q) } label: {
                            Text(label).font(.body(13.5, .medium)).foregroundStyle(Color.ink2)
                                .padding(.horizontal, 14).padding(.vertical, 8)
                                .background(Color.surface, in: Capsule())
                                .overlay(Capsule().strokeBorder(Color.line2))
                        }
                        .buttonStyle(.tap)
                    }
                }
            }

            if let error { Card { Text(error).font(.body(14)).foregroundStyle(Color.over) } }
            if let verdict { FinalVerdict(verdict: verdict) }
            if verdict == nil && streaming { StreamingPreview(partial: partial) }

            HistoryList(items: history) { await loadHistory() }
        }
        .pageScroll { await loadHistory() }
        .task { await loadHistory() }
        .onDisappear { task?.cancel() }
    }

    private func loadHistory() async {
        if let h = try? await API.adviceHistory() { history = h }
    }

    private func ask(_ q: String) {
        let trimmed = q.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !streaming else { return }
        question = trimmed
        // Nothing leaves for Anthropic until this account has agreed on this device.
        guard AiConsent.given(by: user.id) else {
            awaitingConsent = trimmed
            return
        }
        awaitingConsent = nil
        task?.cancel()
        error = nil
        verdict = nil
        partial = ""
        streaming = true
        task = Task {
            defer { streaming = false }
            do {
                let stream = try await APIClient.shared.eventStream("advisor/ask", body: AskIn(question: trimmed))
                for try await (event, data) in stream {
                    switch event {
                    case "delta":
                        if let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let p = d["partial"] as? String {
                            partial += p
                        }
                    case "verdict":
                        verdict = try? APIClient.shared.decode(AdviceVerdict.self, from: data)
                    case "error":
                        let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
                        error = d?["detail"] as? String ?? "Frankly could not form a verdict."
                    case "done":
                        await loadHistory()
                    default:
                        break
                    }
                }
            } catch {
                if !Task.isCancelled { self.error = "Something went wrong reaching Frankly." }
            }
        }
    }
}

// MARK: - Consent

/// Whether this account has agreed, on this device, to its question and a summary of its
/// finances going to Anthropic (`lib/aiConsent.ts`). App Store guideline 5.1.2(i) asks
/// for explicit permission before personal data reaches a third-party AI, and the privacy
/// policy promises it, so nothing is sent until this is true. Per user, so a second
/// account on the same phone is asked for itself.
enum AiConsent {
    private static func key(_ userId: String) -> String { "frankly-ai-consent:\(userId)" }

    static func given(by userId: String, in defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: key(userId))
    }

    static func give(for userId: String, in defaults: UserDefaults = .standard) {
        defaults.set(true, forKey: key(userId))
    }
}

/// Asked before the first question. The wording is the privacy policy's, so what someone
/// agrees to here is exactly what happens.
private struct ConsentCard: View {
    let allow: () -> Void
    let decline: () -> Void

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                Text("Before Frankly answers").font(.display(19)).tracking(-0.19).foregroundStyle(Color.ink)
                    .accessibilityAddTraits(.isHeader)
                Text("To answer, Frankly sends your question and a summary of your finances to Anthropic, who run the AI model: your income, what's safe to spend, this month's spending, your budgets and goals, and your recent questions. Not your email address, your name or your individual transactions.")
                    .font(.body(14.5)).lineSpacing(3).foregroundStyle(Color.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 4) {
                    Text("Nothing is sent unless you ask.").foregroundStyle(Color.muted)
                    Link("Privacy policy", destination: AppConfig.privacyPolicyURL).underline().foregroundStyle(Color.muted)
                }
                .font(.body(13))
                HStack(spacing: 10) {
                    Button("Allow and ask", action: allow).buttonStyle(.primary)
                    Button("Not now", action: decline).buttonStyle(.ghost)
                }
            }
        }
    }
}

// MARK: - Verdict visuals

extension VerdictKind {
    var color: Color {
        switch self {
        case .go: .go
        case .wait: .wait
        case .skip: .skip
        case .yourCall: .call
        }
    }

    var soft: Color {
        switch self {
        case .go: .goSoft
        case .wait: .waitSoft
        case .skip: .skipSoft
        case .yourCall: .callSoft
        }
    }

    var label: String {
        switch self {
        case .go: "Go for it"
        case .wait: "Wait"
        case .skip: "Skip"
        case .yourCall: "Your call"
        }
    }
}

/// The verdict stamp (`components/VerdictStamp.tsx`): readable without colour, by ring
/// dash pattern, glyph and label.
struct VerdictStamp: View {
    let verdict: VerdictKind
    var size: CGFloat = 92
    var animate = false
    @State private var stamped = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Canvas { ctx, sz in
            let k = sz.width / 92
            func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * k, y: y * k) }
            let dash: [CGFloat] = switch verdict {
            case .go: []
            case .wait: [5 * k, 5 * k]
            case .skip: [2 * k, 6 * k]
            case .yourCall: [3 * k, 5 * k]
            }
            let ring = Path(ellipseIn: CGRect(x: 4 * k, y: 4 * k, width: 84 * k, height: 84 * k))
            ctx.stroke(ring, with: .color(verdict.color), style: StrokeStyle(lineWidth: 3 * k, dash: dash))
            if verdict == .skip {
                ctx.stroke(Path(ellipseIn: CGRect(x: 12 * k, y: 12 * k, width: 68 * k, height: 68 * k)),
                           with: .color(verdict.color), lineWidth: 2.5 * k)
            }
            let style = StrokeStyle(lineWidth: 4.5 * k, lineCap: .round, lineJoin: .round)
            var g = Path()
            switch verdict {
            case .go:
                g.move(to: pt(32, 46)); g.addLine(to: pt(60, 46))
                g.move(to: pt(50, 35)); g.addLine(to: pt(61, 46)); g.addLine(to: pt(50, 57))
            case .wait:
                let thin = StrokeStyle(lineWidth: 3.5 * k, lineCap: .round, lineJoin: .round)
                ctx.stroke(Path(ellipseIn: CGRect(x: 33 * k, y: 33 * k, width: 26 * k, height: 26 * k)), with: .color(verdict.color), style: thin)
                var hands = Path()
                hands.move(to: pt(46, 39)); hands.addLine(to: pt(46, 47)); hands.addLine(to: pt(52, 50))
                ctx.stroke(hands, with: .color(verdict.color), style: thin)
            case .skip:
                g.move(to: pt(34, 46)); g.addLine(to: pt(58, 46))
            case .yourCall:
                g.move(to: pt(37, 44)); g.addLine(to: pt(46, 35)); g.addLine(to: pt(55, 44))
                g.move(to: pt(37, 52)); g.addLine(to: pt(46, 61)); g.addLine(to: pt(55, 52))
            }
            ctx.stroke(g, with: .color(verdict.color), style: style)
        }
        .frame(width: size, height: size)
        // `animate-stamp`: lands from −26° and 1.7× and rests at −8°, like a rubber stamp.
        // Under Reduce Motion it is simply there, upright, as the web's media query leaves it.
        .scaleEffect(animate && !stamped && !reduceMotion ? 1.7 : 1)
        .rotationEffect(.degrees(animate && !reduceMotion ? (stamped ? -8 : -26) : 0))
        .opacity(animate && !stamped && !reduceMotion ? 0 : 1)
        .onAppear { withAnimation(.spring(response: 0.45, dampingFraction: 0.6)) { stamped = true } }
        .accessibilityElement()
        .accessibilityLabel("\(verdict.label) verdict")
    }
}

private struct FinalVerdict: View {
    let verdict: AdviceVerdict

    var body: some View {
        Card(padding: .zero) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 18) {
                    VerdictStamp(verdict: verdict.verdict, size: 84, animate: true)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("FRANKLY SAYS").font(.body(11, .bold)).tracking(1.3).foregroundStyle(Color.muted)
                        Text(verdict.verdict.label).font(.display(32, .bold)).tracking(-0.64).foregroundStyle(verdict.verdict.color)
                        Text(verdict.headline).font(.body(16, .medium)).foregroundStyle(Color.ink).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(verdict.verdict.soft)

                VStack(alignment: .leading, spacing: 16) {
                    if !verdict.evidence.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("WHAT FRANKLY LOOKED AT").font(.body(12, .semibold)).tracking(1.2).foregroundStyle(Color.muted)
                            ForEach(verdict.evidence, id: \.self) { e in
                                HStack(spacing: 12) {
                                    Circle().fill(verdict.verdict.color).frame(width: 8, height: 8)
                                    Text(e.label).font(.body(14)).foregroundStyle(Color.ink2)
                                    Spacer(minLength: 8)
                                    Text(e.value).font(.num(14, .bold)).foregroundStyle(Color.ink).lineLimit(1)
                                }
                            }
                        }
                    }
                    Text(verdict.reasoning).font(.body(14)).lineSpacing(4).foregroundStyle(Color.ink2).fixedSize(horizontal: false, vertical: true)
                    Text(verdict.disclaimer).font(.body(12)).foregroundStyle(Color.faint).fixedSize(horizontal: false, vertical: true)
                }
                .padding(24)
            }
        }
    }
}

/// Best-effort preview from the partial tool JSON while it streams. Display only.
enum VerdictPreview {
    static func from(_ buffer: String) -> (verdict: VerdictKind?, headline: String, reasoning: String) {
        func unescape(_ s: Substring) -> String {
            String(s).replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\n", with: "\n").replacingOccurrences(of: "\\\\", with: "\\")
        }
        let v = buffer.firstMatch(of: /"verdict"\s*:\s*"(go|wait|skip|your_call)"/).flatMap { VerdictKind(rawValue: String($0.1)) }
        let h = buffer.firstMatch(of: /"headline"\s*:\s*"((?:[^"\\]|\\.)*)"/).map { unescape($0.1) } ?? ""
        let r = buffer.firstMatch(of: /"reasoning"\s*:\s*"((?:[^"\\]|\\.)*)/).map { unescape($0.1) } ?? ""
        return (v, h, r)
    }
}

private struct StreamingPreview: View {
    let partial: String

    var body: some View {
        let p = VerdictPreview.from(partial)
        Card {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 18) {
                    if let v = p.verdict { VerdictStamp(verdict: v, size: 76, animate: true) } else { RingSpinner(size: 22) }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("CHECKING YOUR NUMBERS…").font(.body(11, .bold)).tracking(1.3).foregroundStyle(Color.muted)
                        if !p.headline.isEmpty { Text(p.headline).font(.display(22, .bold)).foregroundStyle(Color.ink) }
                    }
                }
                if !p.reasoning.isEmpty {
                    (Text(p.reasoning) + Text(" ▋").foregroundColor(.muted))
                        .font(.body(14)).lineSpacing(4).foregroundStyle(Color.ink2)
                }
            }
        }
    }
}

private struct HistoryList: View {
    let items: [AdviceHistoryOut]?
    let changed: () async -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionLabel("You asked, Frankly said, you did")
            if let items, !items.isEmpty {
                Card(padding: .zero) {
                    VStack(spacing: 0) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                            HistoryRow(item: item, changed: changed)
                            if i < items.count - 1 { Hairline() }
                        }
                    }
                }
            } else {
                EmptyState(title: "No questions yet", hint: "Ask Frankly about a purchase you're weighing.")
            }
        }
    }
}

private struct HistoryRow: View {
    let item: AdviceHistoryOut
    let changed: () async -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                if let v = item.verdict { VerdictStamp(verdict: v, size: 40) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.question).font(.body(14, .semibold)).foregroundStyle(Color.ink).lineLimit(2)
                    Text(CalendarDate.longDate(String(item.createdAt.prefix(10)), timezone: nil)).font(.body(12.5)).foregroundStyle(Color.muted)
                }
                Spacer(minLength: 4)
                if let v = item.verdict {
                    Text(v.label).font(.body(12, .bold)).foregroundStyle(v.color)
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(v.soft, in: Capsule())
                }
            }
            HStack(spacing: 6) {
                Spacer()
                if let followed = item.userFollowed {
                    Text(followed ? "You went ahead" : "You held off").font(.body(12)).foregroundStyle(Color.ink2)
                } else {
                    Text("Did you?").font(.body(12)).foregroundStyle(Color.muted)
                    answer("Yes", true)
                    answer("No", false)
                }
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 14)
    }

    private func answer(_ title: String, _ value: Bool) -> some View {
        Button {
            Task {
                try? await API.setFollowed(item.id, value)
                await changed()
            }
        } label: {
            Text(title).font(.body(12)).foregroundStyle(Color.ink2)
                .padding(.horizontal, 10).padding(.vertical, 4)
                .overlay(Capsule().strokeBorder(Color.line2))
        }
        .buttonStyle(.tap)
    }
}
