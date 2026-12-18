import SwiftUI
import UniformTypeIdentifiers

/// Bring a bank statement in (`components/ImportSheet.tsx`). Pick a file → say what its
/// columns mean → see what would be created (a dry run) → confirm. It refuses to guess
/// the three things a confident guess gets plausibly wrong: which way amounts point,
/// day-first or month-first, and what is a duplicate.
struct ImportSheet: View {
    let user: UserOut

    @Environment(\.dismiss) private var dismiss
    @Environment(LedgerEvents.self) private var ledger

    @State private var accounts: [AccountOut] = []
    @State private var categories: [CategoryOut] = []
    @State private var labels: [LabelSuggestion] = []

    @State private var picking = false
    @State private var fileName: String?
    @State private var table: [[String]] = []
    @State private var roles: [StatementCSV.Role] = []
    @State private var hasHeader = true
    @State private var dayFirst = true
    @State private var positiveIsSpend = false
    @State private var accountId = ""
    @State private var preview: (rows: [ImportRowIn], duplicates: [ImportMatch])?
    @State private var keep: Set<Int> = []
    @State private var done: Int?
    @State private var readError: String?
    @State private var error: String?
    @State private var busy = false
    @State private var showRejected = false

    private var body_: [[String]] { hasHeader ? Array(table.dropFirst()) : table }
    private var header: [String] {
        guard let first = table.first else { return [] }
        return hasHeader ? first : first.indices.map { "Column \($0 + 1)" }
    }
    private var built: (rows: [StatementCSV.Row], rejected: [StatementCSV.Rejected]) {
        StatementCSV.buildRows(body_, roles: roles, dayFirst: dayFirst, positiveIsSpend: positiveIsSpend)
    }
    private var ready: Bool { roles.contains(.date) && (roles.contains(.amount) || roles.contains(.debit)) }
    private var willImport: Int {
        guard let preview else { return 0 }
        return preview.rows.count - preview.duplicates.filter { !keep.contains($0.index) }.count
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Import a statement").font(.display(19)).tracking(-0.38).foregroundStyle(Color.ink)
                        Text("Your file is read here on your phone. Nothing is sent until you confirm.")
                            .font(.body(13.5)).foregroundStyle(Color.muted)
                    }
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark").font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.muted).frame(width: 36, height: 36)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Close")
                }

                if let done {
                    (Text("Imported ") + Text("\(done)").font(.num(15, .semibold)) + Text(done == 1 ? " transaction." : " transactions."))
                        .font(.body(15)).foregroundStyle(Color.ink)
                    Button("Done") { dismiss() }.buttonStyle(.primary)
                } else {
                    form
                }
            }
            .padding(20)
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.commaSeparatedText, .plainText, .text, .data]) { result in
            if case .success(let url) = result { read(url) }
        }
        .task {
            async let a = API.accounts()
            async let c = API.categories()
            async let l = API.labels()
            accounts = (try? await a)?.accounts.filter(\.isSpendable) ?? []
            categories = (try? await c) ?? []
            labels = (try? await l) ?? []
        }
    }

    @ViewBuilder
    private var form: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("CSV from your bank").font(.body(13)).foregroundStyle(Color.muted)
            Button(fileName == nil ? "Choose a file" : "Choose another file") { picking = true }
                .buttonStyle(.secondary)
        }
        ErrorText(message: readError)

        if !table.isEmpty {
            (Text("\(fileName ?? "") · ") + Text("\(body_.count)").font(.num(13)) + Text(" lines"))
                .font(.body(13)).foregroundStyle(Color.muted)

            VStack(alignment: .leading, spacing: 8) {
                Text("What is each column?").font(.body(14, .semibold)).foregroundStyle(Color.ink)
                ForEach(header.indices, id: \.self) { i in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(header[i].isEmpty ? "Column \(i + 1)" : header[i])
                            .font(.body(12.5)).foregroundStyle(Color.muted).lineLimit(1)
                        SelectField(
                            options: StatementCSV.Role.allCases.map { ($0, $0.label) },
                            selection: Binding(
                                get: { i < roles.count ? roles[i] : .ignore },
                                set: { v in
                                    while roles.count <= i { roles.append(.ignore) }
                                    roles[i] = v
                                    preview = nil
                                }
                            ),
                            height: 40, fontSize: 14, accessibilityLabel: "Column \(header[i])"
                        )
                    }
                }
            }

            InsetPanel {
                VStack(alignment: .leading, spacing: 4) {
                    toggle("The first line is column titles", $hasHeader)
                    toggle("Dates are day first (01/06 is 1 June)", $dayFirst)
                    if roles.contains(.amount) {
                        toggle("A positive amount means money going out", $positiveIsSpend)
                    }
                }
            }

            Field(label: "Which account is this?") {
                SelectField(
                    options: [("", "No account — counts as spending only")] + accounts.map { ($0.id, $0.name) },
                    selection: Binding(get: { accountId }, set: { accountId = $0; preview = nil }),
                    accessibilityLabel: "Account"
                )
            }

            if ready { reading }
            if let preview { previewBox(preview) }

            HStack(spacing: 10) {
                if preview != nil {
                    Button(busy ? "Importing…" : "Import \(willImport)") { Task { await commit() } }
                        .buttonStyle(.primary)
                        .disabled(busy || willImport == 0)
                } else {
                    Button(busy ? "Checking…" : "Check what this would do") { Task { await check() } }
                        .buttonStyle(.primary)
                        .disabled(!ready || built.rows.isEmpty || busy)
                }
                Button("Cancel") { dismiss() }.buttonStyle(.ghost)
            }
            if !ready {
                Text("Pick which column holds the date, and which holds the amount.")
                    .font(.body(13)).foregroundStyle(Color.muted)
            }
            ErrorText(message: error)
        }
    }

    private func toggle(_ label: String, _ value: Binding<Bool>) -> some View {
        Toggle(isOn: Binding(get: { value.wrappedValue }, set: { value.wrappedValue = $0; preview = nil })) {
            Text(label).font(.body(13.5)).foregroundStyle(Color.ink2)
        }
        .tint(.go)
    }

    private var reading: some View {
        let b = built
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 0) {
                Text("Reads as ").foregroundStyle(Color.muted)
                Text("\(b.rows.count)").font(.num(13.5)).foregroundStyle(Color.ink)
                Text(b.rows.count == 1 ? " transaction" : " transactions").foregroundStyle(Color.muted)
                if !b.rejected.isEmpty {
                    Text(" · \(b.rejected.count) unreadable \(b.rejected.count == 1 ? "line" : "lines")").foregroundStyle(Color.over)
                }
                Text(".").foregroundStyle(Color.muted)
            }
            .font(.body(13.5))
            if let first = b.rows.first {
                (Text("First: \(first.occurredOn) · \(first.description) · ")
                 + Text((first.kind == .income ? "+" : Money.minus) + Money.format(first.amountCents, currency: user.currency, symbol: false))
                    .foregroundColor(first.kind == .income ? .go : .muted))
                    .font(.body(12.5)).foregroundStyle(Color.muted).lineLimit(2)
            }
            if !b.rejected.isEmpty {
                Button { showRejected.toggle() } label: {
                    Text("\(showRejected ? "Hide" : "Show") the lines I couldn't read").font(.body(12.5)).underline().foregroundStyle(Color.muted)
                }
                .buttonStyle(.plain)
                if showRejected {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(b.rejected, id: \.line) { r in
                            Text("Line \(r.line): \(r.reason) — \(r.cells.joined(separator: " · "))")
                                .font(.body(12.5)).foregroundStyle(Color.muted).lineLimit(1)
                        }
                    }
                }
            }
        }
    }

    private func previewBox(_ p: (rows: [ImportRowIn], duplicates: [ImportMatch])) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            (Text("Ready to import ") + Text("\(willImport)").font(.num(13.5, .semibold)) + Text("."))
                .font(.body(13.5)).foregroundStyle(Color.ink)
            if !p.duplicates.isEmpty {
                Text("\(p.duplicates.count) look like entries you already have. They'll be skipped unless you say otherwise.")
                    .font(.body(12.5)).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                ForEach(p.duplicates, id: \.index) { d in
                    Toggle(isOn: Binding(
                        get: { keep.contains(d.index) },
                        set: { if $0 { keep.insert(d.index) } else { keep.remove(d.index) } }
                    )) {
                        Text("\(d.occurredOn) · \(Money.format(d.amountCents, currency: user.currency)) · already: \(d.existingDescription)")
                            .font(.body(12.5)).foregroundStyle(Color.muted).lineLimit(1)
                    }
                    .tint(.go)
                }
            }
        }
        .padding(12)
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.line2))
    }

    // MARK: Actions

    private func read(_ url: URL) {
        readError = nil
        preview = nil
        done = nil
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url),
              let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            readError = "Couldn't read that file."
            return
        }
        let parsed = StatementCSV.parse(text)
        guard let first = parsed.first else {
            readError = "That file has no rows in it — check it's the right one."
            return
        }
        fileName = url.lastPathComponent
        table = parsed
        roles = StatementCSV.guessColumns(first)
    }

    /// A category from what the ledger remembers, for expenses only. Advisory: it is the
    /// same suggestion the capture sheet makes, never a stored rule.
    private func withCategories(_ rows: [StatementCSV.Row]) -> [ImportRowIn] {
        let expenseCats = categories.filter { $0.kind == .expense }
        return rows.map { r in
            ImportRowIn(
                occurredOn: r.occurredOn, amountCents: r.amountCents, description: r.description, kind: r.kind.rawValue,
                categoryId: r.kind == .expense ? Ledger.suggestCategory(r.description, suggestions: labels, available: expenseCats) : nil
            )
        }
    }

    private func check() async {
        busy = true
        defer { busy = false }
        error = nil
        let rows = withCategories(built.rows)
        do {
            let result = try await API.importRows(ImportIn(rows: rows, accountId: accountId.isEmpty ? nil : accountId, allowDuplicates: []), dry: true)
            keep = []
            preview = (rows, result.duplicates)
        } catch {
            self.error = (error as? APIError)?.status != nil ? error.displayMessage : "Couldn't reach the server — nothing was imported."
        }
    }

    private func commit() async {
        guard let preview else { return }
        busy = true
        defer { busy = false }
        error = nil
        do {
            let result = try await API.importRows(
                ImportIn(rows: preview.rows, accountId: accountId.isEmpty ? nil : accountId, allowDuplicates: Array(keep).sorted()),
                dry: false
            )
            done = result.imported
            ledger.changed()
        } catch {
            self.error = (error as? APIError)?.status != nil ? error.displayMessage : "Couldn't reach the server — nothing was imported."
        }
    }
}
