import SwiftUI

struct SettingsView: View {
    let user: UserOut
    @Environment(Session.self) private var session
    @Environment(LedgerEvents.self) private var ledger

    @State private var currency = ""
    @State private var incomeText = ""
    @State private var busy = false
    @State private var saved = false
    @State private var error: String?
    @State private var confirmLogout = false
    @State private var showDelete = false

    private var deviceZone: String { TimeZone.current.identifier }

    private var incomeCents: Int64? { Money.parseCents(incomeText, currency: user.currency) }

    private var dirty: Bool {
        currency != user.currency || incomeCents != user.monthlyIncomeCents
    }

    var body: some View {
        Form {
            Section("Account") {
                LabeledContent("Email", value: user.email)
            }

            Section {
                Picker("Currency", selection: $currency) {
                    ForEach(Money.supportedCurrencies, id: \.self) { Text($0).tag($0) }
                }
                .disabled(user.currencyLocked)
                HStack {
                    Text("Monthly income")
                    Spacer()
                    TextField("Not set", text: $incomeText)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .monospacedDigit()
                    Text(Money.mark(for: user.currency)).foregroundStyle(.secondary)
                }
                if dirty {
                    Button(busy ? "Saving…" : "Save changes") { Task { await save() } }
                        .disabled(busy || (!incomeText.isEmpty && incomeCents == nil))
                }
            } header: {
                Text("Money")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    if user.currencyLocked {
                        // The reporting currency is the unit every stored figure is in.
                        Text("Your currency is fixed once you've logged anything in it, because every figure is stored in it.")
                    }
                    Text("Income is what lets Frankly work out what's safe to spend.")
                    if saved { Text("Saved.").foregroundStyle(.green) }
                    ErrorText(message: error)
                }
            }

            Section {
                LabeledContent("Timezone", value: user.timezone ?? "UTC")
                if user.timezone != deviceZone {
                    Button("Use this phone's timezone (\(deviceZone))") {
                        Task { await setTimezone() }
                    }
                }
            } footer: {
                Text("\"Today\" in Frankly is today where you are.")
            }

            Section("About") {
                Link("Privacy policy", destination: AppConfig.privacyPolicyURL)
                Link("Contact support", destination: AppConfig.supportURL)
                LabeledContent("Version", value: Bundle.main.appVersion)
            }

            Section {
                Button("Sign out") { confirmLogout = true }
            }

            Section {
                Button("Delete account", role: .destructive) { showDelete = true }
            } footer: {
                Text("Permanently deletes your account and everything in it.")
            }
        }
        .navigationTitle("Settings")
        .onAppear(perform: syncFromUser)
        .onChange(of: user) { _, _ in syncFromUser() }
        .confirmationDialog("Sign out of Frankly?", isPresented: $confirmLogout, titleVisibility: .visible) {
            Button("Sign out", role: .destructive) { Task { await session.logout() } }
        }
        .sheet(isPresented: $showDelete) {
            DeleteAccountView(email: user.email)
        }
    }

    private func syncFromUser() {
        currency = user.currency
        incomeText = user.monthlyIncomeCents.map { Money.format($0, currency: user.currency, symbol: false) } ?? ""
    }

    private func save() async {
        busy = true
        error = nil
        saved = false
        defer { busy = false }
        var update = UserUpdate()
        if currency != user.currency { update.currency = currency }
        if let incomeCents, incomeCents != user.monthlyIncomeCents { update.monthlyIncomeCents = incomeCents }
        do {
            try await session.updateUser(update)
            ledger.changed()
            saved = true
        } catch {
            self.error = error.displayMessage
        }
    }

    private func setTimezone() async {
        do {
            try await session.updateUser(UserUpdate(timezone: deviceZone))
            ledger.changed()
        } catch {
            self.error = error.displayMessage
        }
    }
}

/// Deleting is permanent, so the server asks for the address typed out: hard to do
/// by accident, possible for everyone.
private struct DeleteAccountView: View {
    let email: String
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var typed = ""
    @State private var busy = false
    @State private var error: String?

    private var matches: Bool {
        typed.trimmingCharacters(in: .whitespaces).lowercased() == email.lowercased()
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("This deletes your account, every entry, budget and setting. It can't be undone.")
                }
                Section {
                    TextField(email, text: $typed)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("Type your email to confirm")
                } footer: {
                    ErrorText(message: error)
                }
                Section {
                    Button(role: .destructive) {
                        Task { await delete() }
                    } label: {
                        HStack {
                            Text("Delete my account")
                            if busy { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(!matches || busy)
                }
            }
            .navigationTitle("Delete account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        .interactiveDismissDisabled(busy)
    }

    private func delete() async {
        busy = true
        error = nil
        defer { busy = false }
        do {
            try await session.deleteAccount(confirmingEmail: typed.trimmingCharacters(in: .whitespaces))
        } catch {
            self.error = error.displayMessage
        }
    }
}

extension Bundle {
    var appVersion: String {
        let version = object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let build = object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "\(version) (\(build))"
    }
}
