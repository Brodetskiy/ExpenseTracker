import Foundation
import SwiftData

@MainActor
enum CategoryRules {
    /// Змінює категорію операції. Для витрат запам'ятовує правило
    /// і перекатегоризовує всі інші витрати в цьому ж магазині.
    static func setCategory(_ category: Category, for transaction: MoneyTransaction, context: ModelContext) {
        // Доходи та разові зміни — лише для цієї операції.
        guard transaction.isExpense, category != .income else {
            transaction.category = category
            try? context.save()
            return
        }

        let key = CategoryRule.key(for: transaction.title)
        let ruleFetch = FetchDescriptor<CategoryRule>(predicate: #Predicate { $0.merchantKey == key })
        if let rule = try? context.fetch(ruleFetch).first {
            rule.category = category
        } else {
            context.insert(CategoryRule(merchantKey: key, category: category))
        }

        let all = (try? context.fetch(FetchDescriptor<MoneyTransaction>())) ?? []
        for tx in all where tx.isExpense && CategoryRule.key(for: tx.title) == key {
            tx.category = category
        }
        try? context.save()
    }

    /// Усі правила у вигляді словника для швидкого пошуку під час імпорту.
    static func rulesMap(context: ModelContext) -> [String: Category] {
        let rules = (try? context.fetch(FetchDescriptor<CategoryRule>())) ?? []
        return Dictionary(rules.map { ($0.merchantKey, $0.category) }, uniquingKeysWith: { _, last in last })
    }
}
