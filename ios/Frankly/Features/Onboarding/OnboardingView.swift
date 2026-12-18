import SwiftUI

/// Whether this account has been through first-run setup on this device
/// (`lib/onboarding.ts`). Kept per user: one global flag once meant that every account
/// made on a machine after the first silently skipped setup.
enum Onboarding {
    private static func key(_ userId: String) -> String { "frankly-onboarded:\(userId)" }

    /// Shown only to someone with no income on file who hasn't dismissed it here.
    static func isNeeded(for user: UserOut) -> Bool {
        user.monthlyIncomeCents == nil && !UserDefaults.standard.bool(forKey: key(user.id))
    }

    static func markDone(for userId: String) { UserDefaults.standard.set(true, forKey: key(userId)) }
}

/// First run (`pages/Onboarding.tsx`): income, then a starting budget per category, then
/// an optional goal. Every step can be skipped; only income is needed to continue.
struct OnboardingView: View {
    let user: UserOut
    let onDone: () -> Void

    @Environment(Session.self) private var session
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var step = 0
    @State private var income = ""
    @State private var categories: [CategoryOut] = []
    /// Category id → the limit as typed.
    @State private var picked: [String: String] = [:]
    @State private var goalName = ""
    @State private var goalTarget = ""
    @State private var goalDue = ""
    @State private var busy = false
    @State private var error: String?

    private let steps = 3
    private var currency: String { user.currency }
    private var mark: String { Money.convention(for: currency).mark }
    private var incomeCents: Int64? { Money.parseCents(income, currency: currency) }
    private var expenseCats: [CategoryOut] { categories.filter { $0.kind == .expense } }
    private var pickedTotal: Int64 { picked.values.reduce(0) { $0 + (Money.parseCents($1, currency: currency) ?? 0) } }

    var body: some View {
        ScrollView {
            VStack(spacing: 28) {
                VStack(spacing: 16) {
                    Wordmark(size: 26)
                    HStack(spacing: 6) {
                        ForEach(0..<steps, id: \.self) { i in
                            Capsule().fill(i <= step ? Color.go : Color.inset).frame(height: 5)
                        }
                    }
                    .frame(maxWidth: 220)
                    .animation(.frankly(0.5), value: step)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Step \(step + 1) of \(steps)")
                }

                Card(padding: .all(28)) {
                    VStack(alignment: .leading, spacing: 28) {
                        Group {
                            switch step {
                            case 0: incomeStep
                            case 1: categoriesStep
                            default: goalStep
                            }
                        }
                        .id(step)
                        .fadeUp()

                        ErrorText(message: error)

                        HStack(spacing: 12) {
                            if step > 0 {
                                Button("Back") { step -= 1 }.buttonStyle(.ghost).disabled(busy)
                            }
                            Spacer(minLength: 0)
                            Button(step == steps - 1 ? "Skip" : "Skip for now") { finish() }
                                .buttonStyle(.ghost)
                                .disabled(busy)
                            Button(busy ? "Saving…" : step == steps - 1 ? "Finish" : "Continue") { Task { await next() } }
                                .buttonStyle(.primary)
                                .disabled(busy || (step == 0 && incomeCents == nil))
                        }
                    }
                }
                .cardShadow()
            }
            .frame(maxWidth: 440)
            .padding(.horizontal, 20)
            .padding(.vertical, 40)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(PaperBackground(mood: .unknown))
        .task { categories = (try? await API.categories()) ?? [] }
        .onAppear {
            if let cents = user.monthlyIncomeCents { income = Ledger.inputString(cents, currency: currency) }
        }
    }

    // MARK: Steps

    private var incomeStep: some View {
        StepBody(
            eyebrow: "Welcome",
            title: "What do you earn each month?",
            blurb: "After tax, roughly. Frankly uses it to figure out what's safe to spend — you can change it any time."
        ) {
            FranklyTextField(placeholder: "3200", text: $income, keyboard: .decimalPad, numeric: true, prefix: mark)
        }
    }

    private var categoriesStep: some View {
        StepBody(
            eyebrow: "Your spending",
            title: "Where does it usually go?",
            blurb: "Pick the categories you spend on. We'll suggest a starting budget — tweak any of them."
        ) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(expenseCats) { c in
                    let on = picked[c.id] != nil
                    let tint = categoryColor(c.name, c.color)
                    HStack(spacing: 12) {
                        Button { toggle(c) } label: {
                            HStack(spacing: 12) {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .strokeBorder(on ? tint : Color.line2, lineWidth: 2)
                                    .background(on ? tint : .clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                                    .frame(width: 20, height: 20)
                                    .overlay {
                                        if on {
                                            Image(systemName: "checkmark")
                                                .font(.system(size: 10, weight: .heavy))
                                                .foregroundStyle(Color.paper)
                                        }
                                    }
                                Text(c.name).font(.body(14.5, .medium)).foregroundStyle(Color.ink)
                                Spacer(minLength: 0)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.tap)
                        .accessibilityAddTraits(on ? .isSelected : [])

                        if on {
                            FranklyTextField(
                                placeholder: "",
                                text: Binding(get: { picked[c.id] ?? "" }, set: { picked[c.id] = $0 }),
                                keyboard: .decimalPad, numeric: true, height: 36, fontSize: 14, prefix: mark
                            )
                            .frame(width: 110)
                            .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .trailing)))
                            .accessibilityLabel("\(c.name) budget")
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(on ? Color.inset : .clear, in: RoundedRectangle(cornerRadius: Radius.input, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: Radius.input, style: .continuous).strokeBorder(on ? Color.line2 : Color.line))
                    .animation(.frankly(0.25), value: on)
                }
                if !picked.isEmpty {
                    (Text("Budgeted so far: ") + Text(Money.format(pickedTotal, currency: currency)).font(.num(13, .semibold)).foregroundColor(.ink2))
                        .font(.body(13))
                        .foregroundStyle(Color.muted)
                        .padding(.top, 4)
                }
            }
        }
    }

    private var goalStep: some View {
        StepBody(
            eyebrow: "One more thing",
            title: "Saving for something?",
            blurb: "Optional. Add a goal and Frankly will weigh it before telling you to splurge."
        ) {
            VStack(spacing: 12) {
                FranklyTextField(placeholder: "e.g. Japan trip", text: Binding(get: { goalName }, set: { goalName = String($0.prefix(60)) }))
                HStack(spacing: 10) {
                    FranklyTextField(placeholder: "2500", text: $goalTarget, keyboard: .decimalPad, numeric: true, prefix: mark)
                    DateField(iso: $goalDue, timezone: user.timezone, optional: true).fixedSize()
                }
            }
        }
    }

    // MARK: Actions

    private func toggle(_ c: CategoryOut) {
        if picked[c.id] != nil {
            picked[c.id] = nil
        } else {
            picked[c.id] = String(Ledger.suggestLimit(name: c.name, incomeCents: incomeCents ?? 0))
        }
    }

    private func next() async {
        busy = true
        defer { busy = false }
        error = nil
        do {
            switch step {
            case 0:
                guard let cents = incomeCents else { return }
                try await session.updateUser(UserUpdate(monthlyIncomeCents: cents))
                step = 1
            case 1:
                let month = CalendarDate.currentMonth(user.timezone)
                try await withThrowingTaskGroup(of: Void.self) { group in
                    for (id, typed) in picked {
                        guard let cents = Money.parseCents(typed, currency: currency), cents > 0 else { continue }
                        group.addTask { try await API.setBudget(categoryId: id, month: month, limitCents: cents) }
                    }
                    try await group.waitForAll()
                }
                step = 2
            default:
                let name = goalName.trimmingCharacters(in: .whitespaces)
                if !name.isEmpty, let target = Money.parseCents(goalTarget, currency: currency), target > 0 {
                    try await API.createGoal(GoalCreate(name: name, targetCents: target, dueDate: goalDue.isEmpty ? nil : goalDue))
                }
                finish()
            }
        } catch {
            self.error = error.displayMessage
        }
    }

    private func finish() {
        Onboarding.markDone(for: user.id)
        onDone()
    }
}

private struct StepBody<Content: View>: View {
    let eyebrow: String
    let title: String
    let blurb: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Text(eyebrow.uppercased())
                    .font(.body(11, .bold, relativeTo: .caption2))
                    .tracking(1.54)
                    .foregroundStyle(Color.muted)
                Text(title)
                    .font(.display(23, relativeTo: .title2))
                    .tracking(-0.46)
                    .foregroundStyle(Color.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text(blurb)
                    .font(.body(14.5))
                    .lineSpacing(4)
                    .foregroundStyle(Color.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            content
        }
    }
}
