import SwiftUI
import SwiftData
import UIKit

struct MonobankSettingsView: View {
    @Environment(\.modelContext) private var context
    @Environment(MonobankSync.self) private var sync

    @Query(filter: #Predicate<Account> { $0.bankRaw == "monobank" }, sort: \Account.name)
    private var monoAccounts: [Account]

    @State private var tokenInput = ""
    @State private var hasToken = false
    @State private var syncTask: Task<Void, Never>?
    @AppStorage("monobank.monthsBack") private var monthsBack = 3
    @AppStorage(MonobankSync.lastSyncKey) private var lastSync: Double = 0

    var body: some View {
        Form {
            Section {
                if hasToken {
                    Label("Токен збережено", systemImage: "checkmark.seal.fill")
                        .foregroundStyle(.green)
                    Button("Видалити токен", role: .destructive) {
                        Keychain.delete(MonobankSync.tokenKey)
                        hasToken = false
                    }
                } else {
                    SecureField("Встав токен", text: $tokenInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("Зберегти токен") {
                        Keychain.save(tokenInput.trimmingCharacters(in: .whitespacesAndNewlines),
                                      for: MonobankSync.tokenKey)
                        tokenInput = ""
                        hasToken = true
                    }
                    .disabled(tokenInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Link("Отримати токен на api.monobank.ua",
                         destination: URL(string: "https://api.monobank.ua/")!)
                }
            } header: {
                Text("Доступ")
            } footer: {
                Text("Токен дає доступ лише на читання і зберігається в Keychain на цьому iPhone.")
            }

            Section {
                Picker("Історія за", selection: $monthsBack) {
                    Text("1 місяць").tag(1)
                    Text("3 місяці").tag(3)
                    Text("6 місяців").tag(6)
                    Text("12 місяців").tag(12)
                }

                if sync.isRunning {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Синхронізація…")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Зупинити", role: .destructive) {
                            syncTask?.cancel()
                        }
                    }
                } else {
                    Button("Синхронізувати зараз") {
                        syncTask = Task { await sync.run(context: context, monthsBack: monthsBack) }
                    }
                    .disabled(!hasToken)
                }

                if !sync.status.isEmpty {
                    Text(sync.status)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if let error = sync.lastError {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
                if lastSync > 0 {
                    LabeledContent("Остання синхронізація",
                                   value: Date(timeIntervalSince1970: lastSync)
                                    .formatted(date: .abbreviated, time: .shortened))
                }
            } header: {
                Text("Синхронізація")
            } footer: {
                Text("Monobank дозволяє 1 запит на хвилину і виписку до 31 дня за раз, тож перший імпорт за кілька місяців триває кілька хвилин. Тримай додаток відкритим — екран не згасне.")
            }

            if !monoAccounts.isEmpty {
                Section("Картки для синхронізації") {
                    ForEach(monoAccounts) { account in
                        Toggle(account.name, isOn: Binding(
                            get: { account.syncEnabled },
                            set: { account.syncEnabled = $0 }
                        ))
                    }
                }
            }
        }
        .navigationTitle("Monobank")
        .onAppear { hasToken = sync.hasToken }
        .onChange(of: sync.isRunning) { _, running in
            UIApplication.shared.isIdleTimerDisabled = running
        }
    }
}
