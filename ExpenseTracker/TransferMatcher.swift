import Foundation
import SwiftData

/// Знаходить перекази між власними рахунками: списання з одного рахунку
/// і зарахування тієї ж суми на інший протягом кількох днів.
@MainActor
enum TransferMatcher {
    /// Банки можуть проводити зарахування з затримкою.
    static let maxGap: TimeInterval = 3 * 24 * 3600
    static let excludedMarker = "excluded"

    @discardableResult
    static func run(context: ModelContext) -> Int {
        guard let all = try? context.fetch(FetchDescriptor<MoneyTransaction>()) else { return 0 }

        // Кандидати на списання: схожі на переказ, ще не в парі.
        var expensesByAmount: [Int: [MoneyTransaction]] = [:]
        for tx in all where tx.isExpense && tx.transferPairId == nil && tx.account != nil && looksLikeTransfer(tx) {
            expensesByAmount[-tx.amountMinor, default: []].append(tx)
        }

        let incomes = all
            .filter { !$0.isExpense && $0.transferPairId == nil && $0.account != nil }
            .sorted { $0.date < $1.date }

        var pairs = 0
        for income in incomes {
            guard var candidates = expensesByAmount[income.amountMinor], !candidates.isEmpty else { continue }

            let best = candidates.enumerated()
                .filter { _, expense in
                    expense.account?.persistentModelID != income.account?.persistentModelID
                        && expense.currency == income.currency
                        && abs(expense.date.timeIntervalSince(income.date)) <= maxGap
                }
                .min { abs($0.element.date.timeIntervalSince(income.date)) < abs($1.element.date.timeIntervalSince(income.date)) }

            guard let best else { continue }

            let pairId = UUID().uuidString
            for tx in [best.element, income] {
                tx.isInternalTransfer = true
                tx.transferPairId = pairId
                tx.category = .transfers
            }
            candidates.remove(at: best.offset)
            expensesByAmount[income.amountMinor] = candidates
            pairs += 1
        }

        if pairs > 0 { try? context.save() }
        return pairs
    }

    /// Ручне позначення/зняття позначки «між своїми рахунками».
    static func setInternal(_ isInternal: Bool, for tx: MoneyTransaction, context: ModelContext) {
        if isInternal {
            tx.isInternalTransfer = true
            tx.transferPairId = tx.transferPairId.flatMap { $0 == excludedMarker ? nil : $0 } ?? "manual-\(UUID().uuidString)"
            tx.category = .transfers
        } else {
            // Знімаємо позначку з обох операцій пари і забороняємо повторне автоспівставлення.
            let pairId = tx.transferPairId
            let all = (try? context.fetch(FetchDescriptor<MoneyTransaction>())) ?? []
            let group = pairId == nil ? [tx] : all.filter { $0.transferPairId == pairId }
            for item in group {
                item.isInternalTransfer = false
                item.transferPairId = excludedMarker
                if !item.isExpense { item.category = .income }
            }
        }
        try? context.save()
    }

    private static func looksLikeTransfer(_ tx: MoneyTransaction) -> Bool {
        if tx.category == .transfers { return true }
        let title = tx.title.lowercased()
        return ["переказ", "перерахування", "на картку", "з картки", "card", "p2p"].contains { title.contains($0) }
    }
}
