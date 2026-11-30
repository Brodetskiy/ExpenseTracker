import SwiftUI
import SwiftData

enum FlowKind {
    case expense, income

    var title: String {
        switch self {
        case .expense: "Витрати"
        case .income:  "Доходи"
        }
    }
}

/// Детальний екран витрат або доходів за період (опційно — лише однієї категорії).
struct StatsDetailView: View {
    let kind: FlowKind
    let interval: DateInterval
    let periodLabel: String
    let includeTransfers: Bool
    var accountFilter: String = ""
    var category: Category? = nil

    @Query(sort: \MoneyTransaction.date, order: .reverse) private var transactions: [MoneyTransaction]

    private let calendar = Calendar.current
    private let money = FloatingPointFormatStyle<Double>.Currency(code: "UAH").precision(.fractionLength(0))

    private struct CategoryTotal: Identifiable {
        let category: Category
        let amount: Double
        let count: Int
        var id: Category { category }
    }

    private struct MerchantTotal: Identifiable {
        let name: String
        let amount: Double
        let count: Int
        var id: String { name }
    }

    // MARK: Дані

    private var items: [MoneyTransaction] {
        transactions.filter { tx in
            guard tx.currency == "UAH", tx.date >= interval.start, tx.date < interval.end,
                  AccountFilter.matches(tx, accountFilter),
                  !tx.isInternalTransfer else { return false }
            switch kind {
            case .expense:
                guard tx.isExpense else { return false }
                if !includeTransfers && tx.category == .transfers && category != .transfers { return false }
            case .income:
                guard !tx.isExpense else { return false }
            }
            if let category { return tx.category == category }
            return true
        }
    }

    private func value(_ tx: MoneyTransaction) -> Double {
        Double(abs(tx.amountMinor)) / 100
    }

    private var total: Double { items.reduce(0) { $0 + value($1) } }

    private var dayCount: Int {
        let end = min(interval.end, .now)
        let days = calendar.dateComponents([.day], from: interval.start, to: end).day ?? 0
        return max(1, days + 1)
    }

    private var byCategory: [CategoryTotal] {
        Dictionary(grouping: items, by: \.category)
            .map { CategoryTotal(category: $0.key,
                                 amount: $0.value.reduce(0) { $0 + value($1) },
                                 count: $0.value.count) }
            .sorted { $0.amount > $1.amount }
    }

    private var topMerchants: [MerchantTotal] {
        Dictionary(grouping: items) { CategoryRule.key(for: $0.title) }
            .compactMap { _, group -> MerchantTotal? in
                guard let first = group.first else { return nil }
                return MerchantTotal(name: first.title,
                                     amount: group.reduce(0) { $0 + value($1) },
                                     count: group.count)
            }
            .sorted { $0.amount > $1.amount }
            .prefix(7)
            .map { $0 }
    }

    private var groupedByDay: [(day: Date, items: [MoneyTransaction])] {
        let groups = Dictionary(grouping: items) { calendar.startOfDay(for: $0.date) }
        return groups.keys.sorted(by: >).map { ($0, groups[$0] ?? []) }
    }

    // MARK: UI

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text(accountFilter.isEmpty ? periodLabel : "\(periodLabel) · \(AccountFilter.title(accountFilter))")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Text(total, format: money)
                        .font(.largeTitle.bold())
                        .monospacedDigit()
                        .foregroundStyle(kind == .income ? Color.green : Color.primary)
                    Text("Операцій: \(items.count) · у середньому \((total / Double(dayCount)).formatted(money)) на день")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
            }

            if items.isEmpty {
                ContentUnavailableView("Немає операцій", systemImage: "tray")
            }

            if kind == .expense && category == nil && !byCategory.isEmpty {
                Section("За категоріями") {
                    ForEach(byCategory) { row in
                        NavigationLink {
                            StatsDetailView(kind: kind,
                                            interval: interval,
                                            periodLabel: periodLabel,
                                            includeTransfers: includeTransfers,
                                            accountFilter: accountFilter,
                                            category: row.category)
                        } label: {
                            categoryRow(row)
                        }
                    }
                }
            }

            if !topMerchants.isEmpty {
                Section(kind == .expense ? "Де витрачено найбільше" : "Звідки надходження") {
                    ForEach(topMerchants) { merchant in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(merchant.name)
                                    .lineLimit(1)
                                Text("операцій: \(merchant.count)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(merchant.amount, format: money)
                                .monospacedDigit()
                        }
                    }
                }
            }

            ForEach(groupedByDay, id: \.day) { group in
                Section(group.day.formatted(date: .complete, time: .omitted)) {
                    ForEach(group.items) { tx in
                        TransactionRow(transaction: tx)
                    }
                }
            }
        }
        .navigationTitle(category?.title ?? kind.title)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func categoryRow(_ row: CategoryTotal) -> some View {
        HStack(spacing: 10) {
            Image(systemName: row.category.icon)
                .foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(row.category.color, in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(row.category.title)
                Text("операцій: \(row.count)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 0) {
                Text(row.amount, format: money)
                    .monospacedDigit()
                Text(total > 0 ? row.amount / total : 0, format: .percent.precision(.fractionLength(0)))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
