import Foundation
import CoreXLSX

/// Виписка ОТП Банку у форматі .xlsx (ОТП Smart → Виписка → Excel).
enum OTPStatementParser {
    private static let headerMarker = "Дата та час проведення операції"

    static func parse(_ url: URL) throws -> ParsedStatement {
        guard let file = XLSXFile(filepath: url.path) else { throw StatementImportError.unreadable }
        let sharedStrings = try file.parseSharedStrings()

        guard let workbook = try file.parseWorkbooks().first,
              let sheetPath = try file.parseWorksheetPathsAndNames(workbook: workbook).first?.path else {
            throw StatementImportError.unreadable
        }
        let rows = try file.parseWorksheet(at: sheetPath).data?.rows ?? []

        func text(_ cell: Cell?) -> String? {
            guard let cell else { return nil }
            var value: String?
            if cell.type == .sharedString, let sharedStrings {
                value = cell.stringValue(sharedStrings)
            } else if let inline = cell.inlineString?.text {
                value = inline
            } else {
                value = cell.value
            }
            let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines)
            return (trimmed?.isEmpty ?? true) ? nil : trimmed
        }

        var meta: [String: String] = [:]          // шапка: «Номер рахунку» → IBAN тощо
        var columns: [String: String] = [:]       // назва колонки → літера колонки
        var headerFound = false
        var currency = "UAH"
        var cardMask: String?
        var items: [ParsedTransaction] = []

        for row in rows {
            var byColumn: [String: Cell] = [:]
            for cell in row.cells { byColumn[cell.reference.column.value] = cell }

            if !headerFound {
                if text(byColumn["A"]) == headerMarker {
                    for (column, cell) in byColumn {
                        if let name = text(cell) { columns[name] = column }
                    }
                    headerFound = true
                } else if let key = text(byColumn["A"]), let value = text(byColumn["B"]) {
                    meta[key] = value
                }
                continue
            }

            func field(_ name: String) -> String? {
                columns[name].flatMap { text(byColumn[$0]) }
            }

            guard let dateRaw = field(headerMarker),
                  let date = Double(dateRaw).flatMap(ParseHelpers.excelDate)
                    ?? ParseHelpers.date(dateRaw, formats: ["dd.MM.yyyy HH:mm:ss", "dd.MM.yyyy HH:mm", "dd.MM.yyyy"]),
                  let amountRaw = field("Сума операції в валюті рахунку"),
                  let amount = ParseHelpers.minorUnits(amountRaw),
                  amount != 0 else { continue }

            if let status = field("Статус")?.lowercased(),
               status.contains("відхил") || status.contains("скасов") { continue }

            if let accountCurrency = field("Валюта рахунку") { currency = accountCurrency }

            let isExpense = amount < 0
            if cardMask == nil {
                cardMask = isExpense ? field("Картка відправника") : field("Картка отримувача")
            }

            let title: String = isExpense
                ? field("Місце проведення платежу") ?? field("Отримувач") ?? field("Призначення платежу") ?? "Списання"
                : field("Платник") ?? field("Призначення платежу") ?? field("Місце проведення платежу") ?? "Поповнення"

            let mcc = field("MCC").flatMap(Double.init).map { Int($0) }

            let accountKey = meta["Номер рахунку"] ?? "otp"
            items.append(ParsedTransaction(
                externalId: "otp|\(accountKey)|\(Int(date.timeIntervalSince1970))|\(amount)|\(title)",
                date: date,
                amountMinor: amount,
                title: title,
                mcc: mcc
            ))
        }

        guard headerFound else { throw StatementImportError.unreadable }

        let iban = meta["Номер рахунку"] ?? "otp-unknown"
        let suffix = ParseHelpers.lastFour(cardMask) ?? String(iban.suffix(4))
        return ParsedStatement(
            bank: .otp,
            accountId: iban,
            accountName: "ОТП *\(suffix)\(currency == "UAH" ? "" : " \(currency)")",
            currency: currency,
            transactions: items
        )
    }
}
