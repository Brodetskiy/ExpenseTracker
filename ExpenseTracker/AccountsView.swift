import SwiftUI
import SwiftData
import UniformTypeIdentifiers

struct AccountsView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Account.name) private var accounts: [Account]
    @State private var showingAdd = false
    @State private var showingImporter = false
    @State private var importMessage: String?

    private var statementTypes: [UTType] {
        [UTType(filenameExtension: "xlsx") ?? .spreadsheet, .pdf]
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink {
                        MonobankSettingsView()
                    } label: {
                        Label("Monobank", systemImage: "arrow.triangle.2.circlepath")
                    }
                    Button {
                        showingImporter = true
                    } label: {
                        Label("Імпорт виписки", systemImage: "square.and.arrow.down")
                    }
                    NavigationLink {
                        LocalFilesImportView()
                    } label: {
                        Label("Файли в папці додатка", systemImage: "folder")
                    }
                } header: {
                    Text("Інтеграції")
                } footer: {
                    Text("Підтримується: ОТП (Excel), UKRSIBBANK (PDF). Повторний імпорт тієї ж виписки не створює дублів.")
                }

                Section("Рахунки") {
                    if accounts.isEmpty {
                        Text("Поки немає рахунків. Підключи Monobank або додай вручну через +.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(accounts) { acc in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(acc.name)
                            Text("\(acc.bank.title) · \(acc.currency) · операцій: \(acc.transactions.count)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .onDelete { offsets in
                        for index in offsets { context.delete(accounts[index]) }
                    }
                }
            }
            .navigationTitle("Рахунки")
            .toolbar {
                Button { showingAdd = true } label: { Image(systemName: "plus") }
            }
            .sheet(isPresented: $showingAdd) {
                AddAccountView()
            }
            .fileImporter(isPresented: $showingImporter,
                          allowedContentTypes: statementTypes,
                          allowsMultipleSelection: true) { result in
                handleImport(result)
            }
            .alert("Імпорт виписки",
                   isPresented: Binding(get: { importMessage != nil },
                                        set: { if !$0 { importMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(importMessage ?? "")
            }
        }
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            var lines: [String] = []
            for url in urls {
                do {
                    let r = try StatementImporter.importFile(at: url, context: context)
                    lines.append("\(r.accountName): додано \(r.added), пропущено дублів \(r.skipped)")
                } catch {
                    lines.append("\(url.lastPathComponent): \(error.localizedDescription)")
                }
            }
            importMessage = lines.joined(separator: "\n")
        case .failure(let error):
            importMessage = error.localizedDescription
        }
    }
}

struct AddAccountView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var bank: Bank = .privat
    @State private var currency = "UAH"

    var body: some View {
        NavigationStack {
            Form {
                Picker("Банк", selection: $bank) {
                    ForEach(Bank.allCases) { Text($0.title).tag($0) }
                }
                TextField("Назва (напр. «Приват Універсальна»)", text: $name)
                Picker("Валюта", selection: $currency) {
                    ForEach(["UAH", "USD", "EUR"], id: \.self) { Text($0).tag($0) }
                }
            }
            .navigationTitle("Новий рахунок")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Скасувати") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Зберегти") {
                        let finalName = name.trimmingCharacters(in: .whitespaces)
                        context.insert(Account(name: finalName.isEmpty ? bank.title : finalName,
                                               bank: bank,
                                               currency: currency))
                        dismiss()
                    }
                }
            }
        }
    }
}
