import Foundation
import SwiftData

// MARK: - Довідники

enum Bank: String, CaseIterable, Codable, Identifiable {
    case monobank, privat, ukrsib, otp, cash

    var id: String { rawValue }

    var title: String {
        switch self {
        case .monobank: "Monobank"
        case .privat:   "ПриватБанк"
        case .ukrsib:   "UKRSIBBANK"
        case .otp:      "ОТП Банк"
        case .cash:     "Готівка"
        }
    }
}

enum Category: String, CaseIterable, Codable, Identifiable {
    case groceries, cafe, transport, shopping, utilities, health, entertainment, transfers, income, other

    var id: String { rawValue }

    var title: String {
        switch self {
        case .groceries:     "Продукти"
        case .cafe:          "Кафе й ресторани"
        case .transport:     "Транспорт"
        case .shopping:      "Покупки"
        case .utilities:     "Комуналка та зв'язок"
        case .health:        "Здоров'я"
        case .entertainment: "Розваги"
        case .transfers:     "Перекази"
        case .income:        "Дохід"
        case .other:         "Інше"
        }
    }

    var icon: String {
        switch self {
        case .groceries:     "cart"
        case .cafe:          "cup.and.saucer"
        case .transport:     "car"
        case .shopping:      "bag"
        case .utilities:     "house"
        case .health:        "cross.case"
        case .entertainment: "gamecontroller"
        case .transfers:     "arrow.left.arrow.right"
        case .income:        "arrow.down.circle"
        case .other:         "ellipsis.circle"
        }
    }
}

/// Звідки прийшла операція — знадобиться для дедуплікації та імпорту.
enum TransactionSource: String, Codable {
    case manual, monobankAPI, statementImport, applePay
}

// MARK: - Моделі SwiftData

@Model
final class Account {
    var name: String
    var bankRaw: String
    var currency: String          // ISO-код: "UAH", "USD", "EUR"
    var externalId: String?       // ID рахунку в банку (для Monobank API)
    var syncEnabled: Bool = true  // чи синхронізувати рахунок автоматично

    @Relationship(deleteRule: .cascade, inverse: \MoneyTransaction.account)
    var transactions: [MoneyTransaction] = []

    init(name: String, bank: Bank, currency: String = "UAH", externalId: String? = nil) {
        self.name = name
        self.bankRaw = bank.rawValue
        self.currency = currency
        self.externalId = externalId
    }

    var bank: Bank {
        get { Bank(rawValue: bankRaw) ?? .cash }
        set { bankRaw = newValue.rawValue }
    }
}

/// Назва не `Transaction`, щоб не конфліктувати з однойменним типом SwiftUI.
@Model
final class MoneyTransaction {
    /// Сума в копійках (як у Monobank API). Від'ємна — витрата, додатна — дохід.
    var amountMinor: Int
    var currency: String
    var date: Date
    var title: String
    var categoryRaw: String
    var sourceRaw: String
    var externalId: String?       // ID операції в банку, щоб не імпортувати двічі
    var account: Account?
    /// Переказ між власними рахунками — не рахується ні у витратах, ні в доходах.
    var isInternalTransfer: Bool = false
    /// Спільний ID пари «списання ↔ зарахування». "excluded" — користувач вручну скасував пару.
    var transferPairId: String?

    init(amountMinor: Int,
         currency: String = "UAH",
         date: Date = .now,
         title: String,
         category: Category,
         source: TransactionSource = .manual,
         externalId: String? = nil,
         account: Account? = nil) {
        self.amountMinor = amountMinor
        self.currency = currency
        self.date = date
        self.title = title
        self.categoryRaw = category.rawValue
        self.sourceRaw = source.rawValue
        self.externalId = externalId
        self.account = account
    }

    var category: Category {
        get { Category(rawValue: categoryRaw) ?? .other }
        set { categoryRaw = newValue.rawValue }
    }

    var source: TransactionSource {
        TransactionSource(rawValue: sourceRaw) ?? .manual
    }

    var amount: Decimal { Decimal(amountMinor) / 100 }
    var isExpense: Bool { amountMinor < 0 }
}

/// Правило «магазин → категорія», яке користувач задав вручну.
/// Застосовується до всіх наявних і майбутніх витрат у цьому магазині.
@Model
final class CategoryRule {
    @Attribute(.unique) var merchantKey: String
    var categoryRaw: String

    init(merchantKey: String, category: Category) {
        self.merchantKey = merchantKey
        self.categoryRaw = category.rawValue
    }

    var category: Category {
        get { Category(rawValue: categoryRaw) ?? .other }
        set { categoryRaw = newValue.rawValue }
    }

    /// Нормалізована назва магазину: без зайвих пробілів і регістру.
    static func key(for title: String) -> String {
        title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}
