import SwiftUI

/// Savings goals (`pages/Goals.tsx`). Progress is what was actually put in.
struct GoalsView: View {
    let user: UserOut

    @Environment(LedgerEvents.self) private var ledger
    @State private var goals: Loadable<[GoalOut]> = .loading

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Savings goals").font(.display(22)).tracking(-0.44).foregroundStyle(Color.ink)
                Text("Progress comes from what you actually put in, not what you hope to.")
                    .font(.body(14)).foregroundStyle(Color.muted)
            }

            NewGoal(timezone: user.timezone) { ledger.changed() }

            LoadableView(state: goals, retry: load) { list in
                if list.isEmpty {
                    EmptyState(title: "No goals yet", hint: "Name something you're saving for above.")
                } else {
                    VStack(spacing: 14) {
                        ForEach(list) { GoalCard(goal: $0) { ledger.changed() } }
                    }
                }
            }
        }
        .pageScroll { await load() }
        .task(id: ledger.version) { await load() }
    }

    private func load() async {
        do { goals = .loaded(try await API.goals()) } catch { if goals.value == nil { goals = .failed(error.displayMessage) } }
    }
}

private struct GoalCard: View {
    let goal: GoalOut
    let changed: () -> Void

    @Environment(\.currency) private var currency
    @State private var amount = ""
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        let reached = goal.progressFraction >= 1
        let saved = Money.parts(goal.contributedCents, currency: currency)
        Card(border: reached ? .go : .line) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 12) {
                    CategoryAvatar(initial: String(goal.name.prefix(1)).uppercased(), category: "Savings", size: 42)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(goal.name).font(.body(16, .semibold)).foregroundStyle(Color.ink).lineLimit(1)
                        Text(goal.dueDate.map { "by \(CalendarDate.longDate($0, timezone: nil))" } ?? "no deadline")
                            .font(.body(12.5)).foregroundStyle(Color.muted).lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Button("Archive") { Task { await archive() } }
                        .font(.body(12))
                        .foregroundStyle(Color.faint)
                        .buttonStyle(.plain)
                        .disabled(busy)
                        .accessibilityLabel("Archive \(goal.name)")
                }

                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text((saved.negative ? Money.minus : "") + saved.whole)
                        .font(.num(30, .semibold)).tracking(-0.6).foregroundStyle(Color.ink)
                    Text("/ \(Money.format(goal.targetCents, currency: currency))")
                        .font(.num(16)).foregroundStyle(Color.muted)
                }
                .padding(.top, 18)

                ProgressTrack(fraction: goal.progressFraction, color: reached ? .go : .catSavings).padding(.top, 12)

                HStack(spacing: 7) {
                    if reached { Image(systemName: "checkmark").font(.system(size: 12, weight: .heavy)) }
                    Text(reached ? "Funded" : "\(Int((goal.progressFraction * 100).rounded()))% saved")
                }
                .font(.body(13, .semibold))
                .foregroundStyle(reached ? Color.go : Color.muted)
                .padding(.top, 10)

                if reached {
                    FranklyCallout(tone: .go) { Text("That's done. Move the money over when you're ready.") }
                        .padding(.top, 16)
                } else {
                    HStack(spacing: 8) {
                        FranklyTextField(placeholder: "Add \(Money.convention(for: currency).mark)", text: $amount,
                                         keyboard: .decimalPad, numeric: true, height: 40, fontSize: 14)
                            .accessibilityLabel("Contribute to \(goal.name)")
                        Button("Add") { Task { await add() } }
                            .buttonStyle(.primary(height: 40))
                            .disabled(busy)
                    }
                    .padding(.top, 16)
                }
                ErrorText(message: error).padding(.top, error == nil ? 0 : 8)
            }
        }
    }

    private func add() async {
        guard let cents = Money.parseCents(amount, currency: currency) else { error = "Enter an amount."; return }
        busy = true
        defer { busy = false }
        do {
            try await API.contribute(goal: goal.id, cents: cents)
            amount = ""
            error = nil
            changed()
        } catch {
            self.error = error.displayMessage
        }
    }

    private func archive() async {
        busy = true
        defer { busy = false }
        do {
            try await API.archiveGoal(goal.id)
            changed()
        } catch {
            self.error = error.displayMessage
        }
    }
}

private struct NewGoal: View {
    let timezone: String?
    let created: () -> Void

    @Environment(\.currency) private var currency
    @State private var name = ""
    @State private var target = ""
    @State private var due = ""
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                SectionLabel("New goal")
                Field(label: "Goal") { FranklyTextField(placeholder: "Trip to Lisbon", text: $name) }
                HStack(alignment: .bottom, spacing: 12) {
                    Field(label: "Target") {
                        FranklyTextField(placeholder: "1 200", text: $target, keyboard: .decimalPad, numeric: true)
                    }
                    Field(label: "Due (optional)") {
                        DateField(iso: $due, timezone: timezone, optional: true)
                    }
                }
                ErrorText(message: error)
                HStack {
                    Spacer()
                    Button(busy ? "Adding…" : "Add goal") { Task { await submit() } }
                        .buttonStyle(.primary)
                        .disabled(busy)
                }
            }
        }
    }

    private func submit() async {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { error = "Give your goal a name"; return }
        guard let cents = Money.parseCents(target, currency: currency) else { error = "Enter a target like 1 200"; return }
        error = nil
        busy = true
        defer { busy = false }
        do {
            try await API.createGoal(GoalCreate(name: trimmed, targetCents: cents, dueDate: due.isEmpty ? nil : due))
            name = ""
            target = ""
            due = ""
            created()
        } catch {
            self.error = error.displayMessage
        }
    }
}
