import SwiftUI

/// Natural-language capture (`components/Capture.tsx`): type it the way you'd say it and
/// Frankly drafts entries you confirm before anything saves. Shown only when `/features`
/// turns parsing on; otherwise Home shows the plain "Log an expense" button, so logging
/// never depends on a model.
struct SentenceCapture: View {
    let user: UserOut

    @Environment(LedgerEvents.self) private var ledger
    @State private var text = ""
    @State private var reading = ""
    @State private var parsing = false
    @State private var tick = 0
    @State private var drafts: [Draft] = []
    @State private var categories: [CategoryOut] = []
    @State private var error: String?

    struct Draft: Identifiable {
        let id = UUID()
        let source: NlDraft
    }

    private let ticks = ["Reading the amount", "Picking a category", "Spotting the merchant", "Setting the date"]

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 10) {
                Image(systemName: "arrow.up").font(.system(size: 16, weight: .semibold)).foregroundStyle(Color.muted)
                TextField("", text: Binding(get: { text }, set: { text = String($0.prefix(500)) }),
                          prompt: Text("Say what you spent — “8,40 coffee and croissant”").foregroundStyle(Color.faint))
                    .font(.body(16)).foregroundStyle(Color.ink)
                    .submitLabel(.send)
                    .onSubmit { Task { await parse() } }
                    .accessibilityLabel("Natural-language capture")
                Button(parsing ? "Reading…" : "Log it") { Task { await parse() } }
                    .buttonStyle(.primary)
                    .disabled(parsing || text.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(.leading, 18).padding(.trailing, 8).padding(.vertical, 8)
            .background(Color.surface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).strokeBorder(Color.line2))
            .cardShadow()

            if parsing {
                Card(padding: .all(22)) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 10) {
                            RingSpinner(size: 16)
                            Text("Frankly is reading “\(reading)”").font(.body(14.5, .semibold)).foregroundStyle(Color.ink)
                        }
                        .padding(.bottom, 6)
                        ForEach(Array(ticks.enumerated()), id: \.offset) { i, label in
                            let done = tick > i
                            HStack(spacing: 10) {
                                Circle().strokeBorder(done ? Color.go : Color.line2, lineWidth: 1.5)
                                    .frame(width: 18, height: 18)
                                    .overlay { if done { Image(systemName: "checkmark").font(.system(size: 9, weight: .heavy)).foregroundStyle(Color.go) } }
                                Text(label).font(.body(14)).foregroundStyle(done ? Color.ink : Color.muted)
                            }
                        }
                    }
                }
                .task {
                    // The beats the web plays while the model works, so the wait reads as work.
                    for (i, ms) in [420, 760, 1080, 1360].enumerated() {
                        try? await Task.sleep(for: .milliseconds(ms - (i == 0 ? 0 : [420, 760, 1080][i - 1])))
                        tick = i + 1
                    }
                }
            }

            ErrorText(message: error)

            if !drafts.isEmpty {
                VStack(alignment: .leading, spacing: 14) {
                    Text((drafts.count == 1 ? "Confirm to save" : "Confirm these \(drafts.count)").uppercased())
                        .font(.body(11, .semibold)).tracking(1.1).foregroundStyle(Color.muted)
                    ForEach(drafts) { d in
                        DraftCard(draft: d.source, categories: categories, currency: user.currency, timezone: user.timezone) {
                            drafts.removeAll { $0.id == d.id }
                        } saved: {
                            ledger.changed()
                        }
                    }
                }
            }
        }
        .task { categories = (try? await API.categories()) ?? [] }
    }

    private func parse() async {
        let value = text.trimmingCharacters(in: .whitespaces)
        guard !value.isEmpty, !parsing else { return }
        error = nil
        tick = 0
        reading = value
        parsing = true
        defer { parsing = false }
        do {
            drafts = try await API.parse(value).map { Draft(source: $0) }
            text = ""
        } catch {
            self.error = (error as? APIError)?.status != nil ? error.displayMessage : "Frankly could not read that."
        }
    }
}

private struct DraftCard: View {
    let draft: NlDraft
    let categories: [CategoryOut]
    let currency: String
    let timezone: String?
    let done: () -> Void
    let saved: () -> Void

    @State private var amount = ""
    @State private var description = ""
    @State private var kind: Kind = .expense
    @State private var categoryId = ""
    @State private var occurredOn = ""
    @State private var invalid = false
    @State private var busy = false
    @State private var logged = false

    private var confidence: (String, Color) {
        draft.confidence >= 0.85 ? ("sure", .go) : draft.confidence >= 0.6 ? ("fairly sure", .wait) : ("a guess", .over)
    }

    var body: some View {
        if logged {
            HStack(spacing: 12) {
                Image(systemName: "checkmark").font(.system(size: 13, weight: .heavy)).foregroundStyle(Color.go)
                    .frame(width: 28, height: 28).background(Color.goSoft, in: Circle())
                (Text("Logged. ").font(.body(14.5, .semibold)).foregroundColor(.ink) + Text("Frankly's got it.").foregroundColor(.muted))
                    .font(.body(14.5))
            }
            .padding(.horizontal, 18).padding(.vertical, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.surface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).strokeBorder(Color.line2))
        } else {
            Card(padding: .zero, border: .line2) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        (Text("Frankly is ") + Text(confidence.0).font(.body(12, .semibold)).foregroundColor(confidence.1)
                         + Text(draft.merchant.map { " · \($0)" } ?? ""))
                            .font(.body(12)).foregroundStyle(Color.muted)
                        Spacer()
                        Button("Discard", action: done).font(.body(13)).foregroundStyle(Color.faint).buttonStyle(.plain)
                    }
                    .padding(.horizontal, 18).padding(.vertical, 12)
                    Hairline()
                    VStack(alignment: .leading, spacing: 12) {
                        PillSwitch(options: [(Kind.expense, "Expense"), (.income, "Income")], selection: $kind)
                        Field(label: "Amount") { FranklyTextField(placeholder: "", text: $amount, keyboard: .decimalPad, numeric: true) }
                        Field(label: "What") { FranklyTextField(placeholder: "", text: $description) }
                        Field(label: "Category") {
                            SelectField(options: [("", "No category")] + categories.filter { $0.kind == kind }.map { ($0.id, $0.name) },
                                        selection: $categoryId, accessibilityLabel: "Category")
                        }
                        Field(label: "Date") { DateField(iso: $occurredOn, timezone: timezone) }
                        if invalid { ErrorText(message: "Check the amount and description.") }
                        Button(busy ? "Saving…" : "Log it") { Task { await log() } }
                            .buttonStyle(.primary(fullWidth: true))
                            .disabled(busy)
                    }
                    .padding(18)
                }
            }
            .onAppear {
                amount = Ledger.inputString(draft.amountCents, currency: currency)
                description = draft.description
                kind = draft.kind
                categoryId = draft.categoryId ?? ""
                occurredOn = draft.occurredOn
            }
        }
    }

    private func log() async {
        guard let cents = Money.parseCents(amount, currency: currency),
              !description.trimmingCharacters(in: .whitespaces).isEmpty else { invalid = true; return }
        invalid = false
        busy = true
        defer { busy = false }
        do {
            _ = try await API.createTransaction(TransactionCreate(
                kind: kind == .income ? .income : .expense,
                amountCents: cents,
                description: description.trimmingCharacters(in: .whitespaces),
                occurredOn: occurredOn,
                categoryId: categoryId.isEmpty ? nil : categoryId
            ))
            withAnimation(.frankly(0.3)) { logged = true }
            saved()
            try? await Task.sleep(for: .milliseconds(900))
            done()
        } catch {
            invalid = true
        }
    }
}
