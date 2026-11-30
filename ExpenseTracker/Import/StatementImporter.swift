import Foundation
import SwiftData

// MARK: - Спільні структури для всіх банків

struct ParsedTransaction {
    let externalId: String
    let date: Date
    let amountMinor: Int       // копійки, від'ємна = витрата
    let title: String
    let mcc: Int?
    /// Категорія, яку парсер визначив сам (коли в виписці немає MCC).
    var categoryHint: Category? = nil
}

struct ParsedStatement {
    let bank: Bank
    let accountId: String      // IBAN рахунку
    let accountName: String
    let currency: String
    let transactions: [ParsedTransaction]
}

struct ImportResult {
    let accountName: String
    let added: Int
    let skipped: Int
}

enum StatementImportError: LocalizedError {
    case unsupportedFormat(String)
    case unreadable
    case noTransactions
    case unrecognizedStatement

    var errorDescription: String? {
        switch self {
        case .unsupportedFormat(let ext): "Формат .\(ext) поки не підтримується."
        case .unreadable:                 "Не вдалося прочитати файл виписки."
        case .noTransactions:             "У файлі не знайдено операцій."
        case .unrecognizedStatement:      "Не вдалося розпізнати виписку. Поки підтримуються PDF-виписки UKRSIBBANK."
        }
    }
}

// MARK: - Імпорт

@MainActor
enum StatementImporter {
    static func importFile(at url: URL, context: ModelContext) throws -> ImportResult {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }

        let statement: ParsedStatement
        switch url.pathExtension.lowercased() {
        case "xlsx":
            statement = try OTPStatementParser.parse(url)
        case "pdf":
            statement = try UkrsibStatementParser.parse(url)
        default:
            throw StatementImportError.unsupportedFormat(url.pathExtension.lowercased())
        }
        guard !statement.transactions.isEmpty else { throw StatementImportError.noTransactions }

        let account = try findOrCreateAccount(for: statement, context: context)

        let importRaw = TransactionSource.statementImport.rawValue
        var knownIds = Set(try context.fetch(
            FetchDescriptor<MoneyTransaction>(predicate: #Predicate { $0.sourceRaw == importRaw })
        ).compactMap(\.externalId))
        let rules = CategoryRules.rulesMap(context: context)

        var added = 0
        var skipped = 0
        for item in statement.transactions {
            guard !knownIds.contains(item.externalId) else {
                skipped += 1
                continue
            }
            context.insert(MoneyTransaction(
                amountMinor: item.amountMinor,
                currency: statement.currency,
                date: item.date,
                title: item.title,
                category: category(for: item, rules: rules),
                source: .statementImport,
                externalId: item.externalId,
                account: account
            ))
            knownIds.insert(item.externalId)
            added += 1
        }
        try context.save()
        TransferMatcher.run(context: context)
        return ImportResult(accountName: account.name, added: added, skipped: skipped)
    }

    private static func category(for item: ParsedTransaction, rules: [String: Category]) -> Category {
        if item.amountMinor < 0, let userCategory = rules[CategoryRule.key(for: item.title)] {
            return userCategory
        }
        if let hint = item.categoryHint {
            return hint
        }
        if let mcc = item.mcc {
            return MonoMapping.category(mcc: mcc, amount: item.amountMinor)
        }
        if item.amountMinor > 0 { return .income }
        let lower = item.title.lowercased()
        if lower.contains("переказ") || lower.contains("перерахування") { return .transfers }
        return .other
    }

    private static func findOrCreateAccount(for statement: ParsedStatement, context: ModelContext) throws -> Account {
        let accounts = try context.fetch(FetchDescriptor<Account>())
        if let existing = accounts.first(where: { $0.externalId == statement.accountId }) {
            return existing
        }
        let account = Account(name: statement.accountName,
                              bank: statement.bank,
                              currency: statement.currency,
                              externalId: statement.accountId)
        context.insert(account)
        return account
    }
}

// MARK: - Допоміжне

enum ParseHelpers {
    /// "-1 360,96" / "-1360.96" → -136096
    static func minorUnits(_ raw: String) -> Int? {
        let cleaned = raw
            .replacingOccurrences(of: "\u{00A0}", with: "")
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: ",", with: ".")
        guard let value = Double(cleaned) else { return nil }
        return Int((value * 100).rounded())
    }

    /// Excel зберігає дату як кількість днів від 30.12.1899 (локальний час).
    static func excelDate(_ serial: Double) -> Date? {
        let calendar = Calendar.current
        guard let base = calendar.date(from: DateComponents(year: 1899, month: 12, day: 30)) else { return nil }
        let days = Int(serial.rounded(.down))
        let seconds = Int(((serial - Double(days)) * 86400).rounded())
        guard let day = calendar.date(byAdding: .day, value: days, to: base) else { return nil }
        return calendar.date(byAdding: .second, value: seconds, to: day)
    }

    static func date(_ raw: String, formats: [String]) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "uk_UA")
        formatter.timeZone = .current
        for format in formats {
            formatter.dateFormat = format
            if let date = formatter.date(from: raw) { return date }
        }
        return nil
    }

    static func lastFour(_ mask: String?) -> String? {
        guard let mask else { return nil }
        let digits = mask.filter(\.isNumber)
        return digits.count >= 4 ? String(digits.suffix(4)) : nil
    }
}
