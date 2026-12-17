import SwiftUI

/// First-run setup: currency and monthly income, the two things safe-to-spend needs.
///
/// "Done or skipped" is remembered per user on this device, like the web app's
/// `lib/onboarding.ts`: dismissing a prompt is a property of a device, not an account.
enum Onboarding {
    private static func key(_ userId: String) -> String { "frankly-onboarded:\(userId)" }

    static func isNeeded(for user: UserOut) -> Bool {
        user.monthlyIncomeCents == nil && !UserDefaults.standard.bool(forKey: key(user.id))
    }

    static func markDone(for userId: String) {
        UserDefaults.standard.set(true, forKey: key(userId))
    }
}

struct OnboardingView: View {
    let user: UserOut
    @Environment(Session.self) private var session
    @State private var currency = ""
    @State private var incomeText = ""
    @State private var busy = false
    @State private var error: String?

    private var incomeCents: Int64? { Money.parseCents(incomeText, currency: currency) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("Two things and you're set. Frankly uses them to tell you, honestly, what's safe to spend this month.")
                        .foregroundStyle(.secondary)
                }

                Section {
                    Picker("Currency", selection: $currency) {
                        ForEach(Money.supportedCurrencies, id: \.self) { Text($0).tag($0) }
                    }
                    .disabled(user.currencyLocked)
                } footer: {
                    Text("Everything is recorded in this currency, so it can't be changed once you've logged an entry.")
                }

                Section {
                    HStack {
                        TextField("Monthly income", text: $incomeText)
                            .keyboardType(.decimalPad)
                            .monospacedDigit()
                        Text(Money.mark(for: currency)).foregroundStyle(.secondary)
                    }
                } header: {
                    Text("What comes in each month, after tax")
                } footer: {
                    ErrorText(message: error)
                }

                Section {
                    Button {
                        Task { await finish() }
                    } label: {
                        HStack {
                            Text("Continue")
                            if busy { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(busy || incomeCents == nil)

                    Button("Skip for now") {
                        Onboarding.markDone(for: user.id)
                        Task { await session.reloadUser() }
                    }
                    .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Welcome")
            .onAppear { if currency.isEmpty { currency = user.currency } }
        }
    }

    private func finish() async {
        guard let incomeCents else { return }
        busy = true
        error = nil
        defer { busy = false }
        var update = UserUpdate(monthlyIncomeCents: incomeCents)
        if currency != user.currency { update.currency = currency }
        do {
            try await session.updateUser(update)
            Onboarding.markDone(for: user.id)
        } catch {
            self.error = error.displayMessage
        }
    }
}
