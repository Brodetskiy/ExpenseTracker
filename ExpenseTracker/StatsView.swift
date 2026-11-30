import SwiftUI
import SwiftData
import Charts

// MARK: - Період

enum StatsPeriod: String, CaseIterable, Identifiable {
    case week, month, year

    var id: String { rawValue }

    var title: String {
        switch self {
        case .week:  "Тиждень"
        case .month: "Місяць"
        case .year:  "Рік"
        }
    }

    /// Чим «крокуємо» стрілками.
    var component: Calendar.Component {
        switch self {
        case .week:  .weekOfYear
        case .month: .month
        case .year:  .year
        }
    }

    /// Стовпчик графіка динаміки: день для тижня/місяця, місяць для року.
    var bucket: Calendar.Component {
        switch self {
        case .week, .month: .day
        case .year:         .month
        }
    }
}

extension Category {
    var color: Color {
        switch self {
        case .groceries:     .green
        case .cafe:          .orange
        case .transport:     .blue
        case .shopping:      .pink
        case .utilities:     .teal
        case .health:        .red
        case .entertainment: .purple
        case .transfers:     .gray
        case .income:        .mint
        case .other:         .brown
        }
    }
}

// MARK: - Екран

struct StatsView: View {
    @Query(sort: \MoneyTransaction.date) private var transactions: [MoneyTransaction]

    @State private var period: StatsPeriod = .month
    @State private var anchor = Date.now
    @AppStorage("stats.includeTransfers") private var includeTransfers = false
    @AppStorage(AccountFilter.storageKey) private var accountFilter = ""

    private let calendar = Calendar.current
    private let money = FloatingPointFormatStyle<Double>.Currency(code: "UAH").precision(.fractionLength(0))

    private struct Slice: Identifiable {
        let category: Category
        let amount: Double
        var id: Category { category }
    }

    private struct Bucket: Identifiable {
        let date: Date
        let amount: Double
        var id: Date { date }
    }

    // MARK: Дані

    private var interval: DateInterval {
        calendar.dateInterval(of: period.component, for: anchor) ?? DateInterval(start: anchor, duration: 1)
    }

    /// Поки що рахуємо лише гривневі операції, щоб не змішувати валюти.
    private var uahTransactions: [MoneyTransaction] {
        transactions.filter { $0.currency == "UAH" && AccountFilter.matches($0, accountFilter) }
    }

    private func isCountedExpense(_ tx: MoneyTransaction) -> Bool {
        tx.isExpense && !tx.isInternalTransfer && (includeTransfers || tx.category != .transfers)
    }

    private func inPeriod(_ tx: MoneyTransaction) -> Bool {
        tx.date >= interval.start && tx.date < interval.end
    }

    private var periodExpenses: [MoneyTransaction] {
        uahTransactions.filter { inPeriod($0) && isCountedExpense($0) }
    }

    private var totalExpense: Double {
        periodExpenses.reduce(0) { $0 + Double(-$1.amountMinor) / 100 }
    }

    private var totalIncome: Double {
        uahTransactions
            .filter { inPeriod($0) && !$0.isExpense && !$0.isInternalTransfer }
            .reduce(0) { $0 + Double($1.amountMinor) / 100 }
    }

    private var slices: [Slice] {
        Dictionary(grouping: periodExpenses, by: \.category)
            .map { Slice(category: $0.key, amount: $0.value.reduce(0) { $0 + Double(-$1.amountMinor) / 100 }) }
            .sorted { $0.amount > $1.amount }
    }

    private struct AccountSlice: Identifiable {
        let name: String
        let bank: Bank
        let amount: Double
        var id: String { name }
    }

    private var byAccount: [AccountSlice] {
        Dictionary(grouping: periodExpenses) { $0.account?.name ?? "Без рахунку" }
            .map { name, items in
                AccountSlice(name: name,
                             bank: items.first?.account?.bank ?? .cash,
                             amount: items.reduce(0) { $0 + Double(-$1.amountMinor) / 100 })
            }
            .sorted { $0.amount > $1.amount }
    }

    private var periodBuckets: [Bucket] {
        var sums: [Date: Double] = [:]
        var day = interval.start
        while day < interval.end {
            sums[day] = 0
            guard let next = calendar.date(byAdding: period.bucket, value: 1, to: day) else { break }
            day = next
        }
        for tx in periodExpenses {
            guard let key = calendar.dateInterval(of: period.bucket, for: tx.date)?.start else { continue }
            sums[key, default: 0] += Double(-tx.amountMinor) / 100
        }
        return sums.map { Bucket(date: $0.key, amount: $0.value) }.sorted { $0.date < $1.date }
    }

    private var last12Months: [Bucket] {
        guard let thisMonth = calendar.dateInterval(of: .month, for: .now)?.start,
              let start = calendar.date(byAdding: .month, value: -11, to: thisMonth) else { return [] }

        var sums: [Date: Double] = [:]
        for offset in 0..<12 {
            if let month = calendar.date(byAdding: .month, value: offset, to: start) { sums[month] = 0 }
        }
        for tx in uahTransactions where tx.date >= start && isCountedExpense(tx) {
            guard let key = calendar.dateInterval(of: .month, for: tx.date)?.start else { continue }
            sums[key, default: 0] += Double(-tx.amountMinor) / 100
        }
        return sums.map { Bucket(date: $0.key, amount: $0.value) }.sorted { $0.date < $1.date }
    }

    private var periodLabel: String {
        switch period {
        case .week:
            let end = interval.end.addingTimeInterval(-1)
            return "\(interval.start.formatted(.dateTime.day().month(.abbreviated))) – \(end.formatted(.dateTime.day().month(.abbreviated)))"
        case .month:
            return anchor.formatted(.dateTime.month(.wide).year())
        case .year:
            return anchor.formatted(.dateTime.year())
        }
    }

    private var canGoForward: Bool { interval.end <= .now }

    // MARK: UI

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    Picker("Період", selection: $period) {
                        ForEach(StatsPeriod.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)

                    periodNavigator

                    HStack(spacing: 10) {
                        NavigationLink { detail(.expense) } label: {
                            summaryTile("Витрати", totalExpense, .primary, tappable: true)
                        }
                        NavigationLink { detail(.income) } label: {
                            summaryTile("Доходи", totalIncome, .green, tappable: true)
                        }
                        summaryTile("Різниця", totalIncome - totalExpense,
                                    totalIncome - totalExpense >= 0 ? .green : .red)
                    }
                    .buttonStyle(.plain)

                    if periodExpenses.isEmpty {
                        ContentUnavailableView("Немає витрат за цей період",
                                               systemImage: "chart.pie",
                                               description: Text("Синхронізуй Monobank або додай операції вручну"))
                            .padding(.vertical, 24)
                    } else {
                        card("За категоріями") { categoryBreakdown }
                        card("Динаміка") { dynamicsChart }
                        if byAccount.count > 1 {
                            card("За рахунками") { accountBreakdown }
                        }
                    }

                    card("Останні 12 місяців") { yearTrendChart }

                    VStack(alignment: .leading, spacing: 6) {
                        Toggle("Враховувати перекази іншим людям", isOn: $includeTransfers)
                        Text("Перекази між власними рахунками не рахуються ніколи — ні у витратах, ні в доходах. Цей перемикач стосується переказів іншим людям. Враховано лише операції в гривні.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .padding()
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
                }
                .padding()
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Статистика")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    AccountFilterMenu(selection: $accountFilter)
                }
            }
            .onChange(of: period) { _, _ in anchor = .now }
        }
    }

    private var periodNavigator: some View {
        HStack {
            Button { shift(-1) } label: {
                Image(systemName: "chevron.left").padding(8)
            }
            Spacer()
            Text(periodLabel)
                .font(.headline)
            Spacer()
            Button { shift(1) } label: {
                Image(systemName: "chevron.right").padding(8)
            }
            .disabled(!canGoForward)
        }
    }

    private func shift(_ value: Int) {
        if let next = calendar.date(byAdding: period.component, value: value, to: anchor) {
            anchor = next
        }
    }

    private var categoryBreakdown: some View {
        VStack(spacing: 16) {
            ZStack {
                Chart(slices) { slice in
                    SectorMark(angle: .value("Сума", slice.amount),
                               innerRadius: .ratio(0.62),
                               angularInset: 1.5)
                        .cornerRadius(4)
                        .foregroundStyle(slice.category.color)
                }
                .frame(height: 220)

                VStack(spacing: 2) {
                    Text("Усього")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(totalExpense, format: money)
                        .font(.title3.bold())
                        .monospacedDigit()
                }
            }

            VStack(spacing: 10) {
                ForEach(slices) { slice in
                    NavigationLink { detail(.expense, category: slice.category) } label: {
                    HStack(spacing: 10) {
                        Image(systemName: slice.category.icon)
                            .foregroundStyle(.white)
                            .frame(width: 28, height: 28)
                            .background(slice.category.color, in: Circle())
                        Text(slice.category.title)
                        Spacer()
                        VStack(alignment: .trailing, spacing: 0) {
                            Text(slice.amount, format: money)
                                .monospacedDigit()
                            Text(totalExpense > 0 ? slice.amount / totalExpense : 0,
                                 format: .percent.precision(.fractionLength(0)))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func detail(_ kind: FlowKind, category: Category? = nil) -> some View {
        StatsDetailView(kind: kind,
                        interval: interval,
                        periodLabel: periodLabel,
                        includeTransfers: includeTransfers,
                        accountFilter: accountFilter,
                        category: category)
    }

    private var accountBreakdown: some View {
        let maxAmount = byAccount.map(\.amount).max() ?? 1
        return VStack(spacing: 12) {
            ForEach(byAccount) { slice in
                Button {
                    accountFilter = "acc:\(slice.name)"
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Circle()
                                .fill(slice.bank.color)
                                .frame(width: 10, height: 10)
                            Text(slice.name)
                                .lineLimit(1)
                            Spacer()
                            Text(slice.amount, format: money)
                                .monospacedDigit()
                        }
                        GeometryReader { geo in
                            Capsule()
                                .fill(slice.bank.color.opacity(0.8))
                                .frame(width: max(4, geo.size.width * slice.amount / maxAmount))
                        }
                        .frame(height: 6)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Text("Тапни рахунок, щоб відфільтрувати всю статистику за ним.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var dynamicsChart: some View {
        Chart(periodBuckets) { bucket in
            BarMark(x: .value("Дата", bucket.date, unit: period.bucket),
                    y: .value("Сума", bucket.amount))
                .foregroundStyle(Color.accentColor.gradient)
                .cornerRadius(3)
        }
        .chartYAxis {
            AxisMarks { value in
                AxisGridLine()
                AxisValueLabel {
                    if let v = value.as(Double.self) {
                        Text(v.formatted(.number.notation(.compactName)))
                    }
                }
            }
        }
        .frame(height: 180)
    }

    private var yearTrendChart: some View {
        let selectedMonth = calendar.dateInterval(of: .month, for: anchor)?.start
        return Chart(last12Months) { bucket in
            BarMark(x: .value("Місяць", bucket.date, unit: .month),
                    y: .value("Сума", bucket.amount))
                .foregroundStyle(period == .month && bucket.date == selectedMonth
                                 ? Color.accentColor : Color.secondary.opacity(0.5))
                .cornerRadius(3)
        }
        .chartXAxis {
            AxisMarks(values: .stride(by: .month)) { _ in
                AxisValueLabel(format: .dateTime.month(.narrow), centered: true)
            }
        }
        .chartYAxis {
            AxisMarks { value in
                AxisGridLine()
                AxisValueLabel {
                    if let v = value.as(Double.self) {
                        Text(v.formatted(.number.notation(.compactName)))
                    }
                }
            }
        }
        .frame(height: 180)
    }

    private func summaryTile(_ title: String, _ value: Double, _ color: Color, tappable: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 2) {
                Text(title)
                if tappable {
                    Image(systemName: "chevron.right")
                        .imageScale(.small)
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            Text(value, format: money)
                .font(.headline)
                .monospacedDigit()
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
    }

    private func card<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.headline)
            content()
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }
}
