import SwiftUI
import SwiftData

extension Bank {
    var color: Color {
        switch self {
        case .monobank: Color(white: 0.15)
        case .privat:   .green
        case .ukrsib:   .orange
        case .otp:      .teal
        case .cash:     .gray
        }
    }

    var shortTitle: String {
        switch self {
        case .monobank: "Mono"
        case .privat:   "Приват"
        case .ukrsib:   "UKRSIB"
        case .otp:      "ОТП"
        case .cash:     "Готівка"
        }
    }
}

/// Спільний фільтр рахунків для «Операцій» і «Статистики».
/// Значення: "" — усі, "bank:<bank>" — увесь банк, "acc:<назва>" — одна картка.
enum AccountFilter {
    static let storageKey = "filter.accounts"

    static func matches(_ tx: MoneyTransaction, _ value: String) -> Bool {
        if value.hasPrefix("bank:") { return tx.account?.bankRaw == String(value.dropFirst(5)) }
        if value.hasPrefix("acc:")  { return tx.account?.name == String(value.dropFirst(4)) }
        return true
    }

    static func title(_ value: String) -> String {
        if value.hasPrefix("bank:"), let bank = Bank(rawValue: String(value.dropFirst(5))) { return bank.title }
        if value.hasPrefix("acc:") { return String(value.dropFirst(4)) }
        return "Усі рахунки"
    }
}

struct AccountFilterMenu: View {
    @Binding var selection: String
    @Query(sort: \Account.name) private var accounts: [Account]

    private var banks: [Bank] {
        Bank.allCases.filter { bank in accounts.contains { $0.bank == bank } }
    }

    private var accountsWithData: [Account] {
        accounts.filter { !$0.transactions.isEmpty }
    }

    var body: some View {
        Menu {
            Picker("Рахунки", selection: $selection) {
                Text("Усі рахунки").tag("")
            }
            Section("Банки") {
                Picker("Банки", selection: $selection) {
                    ForEach(banks) { bank in
                        Text(bank.title).tag("bank:\(bank.rawValue)")
                    }
                }
            }
            Section("Картки") {
                Picker("Картки", selection: $selection) {
                    ForEach(accountsWithData) { account in
                        Text(account.name).tag("acc:\(account.name)")
                    }
                }
            }
        } label: {
            Label(AccountFilter.title(selection),
                  systemImage: selection.isEmpty
                    ? "line.3.horizontal.decrease.circle"
                    : "line.3.horizontal.decrease.circle.fill")
                .labelStyle(.titleAndIcon)
        }
    }
}
