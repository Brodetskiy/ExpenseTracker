import SwiftUI
import SwiftData

struct TransactionsView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \MoneyTransaction.date, order: .reverse) private var transactions: [MoneyTransaction]
    @State private var showingAdd = false
    @AppStorage(AccountFilter.storageKey) private var accountFilter = ""

    private var filtered: [MoneyTransaction] {
        transactions.filter { AccountFilter.matches($0, accountFilter) }
    }

    /// Операції, згруповані по днях (найновіші зверху).
    private var groupedByDay: [(day: Date, items: [MoneyTransaction])] {
        let calendar = Calendar.current
        let groups = Dictionary(grouping: filtered) { calendar.startOfDay(for: $0.date) }
        return groups.keys.sorted(by: >).map { ($0, groups[$0] ?? []) }
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(groupedByDay, id: \.day) { group in
                    Section(group.day.formatted(date: .complete, time: .omitted)) {
                        ForEach(group.items) { tx in
                            TransactionRow(transaction: tx)
                                .contextMenu {
                                    Button {
                                        TransferMatcher.setInternal(!tx.isInternalTransfer, for: tx, context: context)
                                    } label: {
                                        if tx.isInternalTransfer {
                                            Label("Це не переказ між своїми", systemImage: "arrow.uturn.backward")
                                        } else {
                                            Label("Переказ між своїми рахунками", systemImage: "arrow.left.arrow.right")
                                        }
                                    }
                                    Picker("Категорія", selection: Binding(
                                        get: { tx.category },
                                        set: { CategoryRules.setCategory($0, for: tx, context: context) }
                                    )) {
                                        ForEach(Category.allCases) { cat in
                                            Label(cat.title, systemImage: cat.icon).tag(cat)
                                        }
                                    }
                                }
                        }
                        .onDelete { offsets in
                            for index in offsets { context.delete(group.items[index]) }
                        }
                    }
                }
            }
            .overlay {
                if filtered.isEmpty {
                    ContentUnavailableView(accountFilter.isEmpty ? "Поки немає операцій" : "Немає операцій за цим фільтром",
                                           systemImage: "tray",
                                           description: Text("Натисни +, щоб додати першу"))
                }
            }
            .navigationTitle("Операції")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    AccountFilterMenu(selection: $accountFilter)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showingAdd = true } label: { Image(systemName: "plus") }
                }
            }
            .sheet(isPresented: $showingAdd) {
                AddTransactionView()
            }
        }
    }
}

struct TransactionRow: View {
    let transaction: MoneyTransaction

    private var subtitle: String {
        let kind = transaction.isInternalTransfer ? "Між своїми рахунками" : transaction.category.title
        if let account = transaction.account {
            return "\(kind) · \(account.name)"
        }
        return kind
    }

    private var iconName: String {
        transaction.isInternalTransfer ? "arrow.left.arrow.right" : transaction.category.icon
    }

    private var iconColor: Color {
        transaction.isInternalTransfer ? .gray : transaction.category.color
    }

    private var amountColor: Color {
        if transaction.isInternalTransfer { return .secondary }
        return transaction.isExpense ? .primary : .green
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: iconName)
                .foregroundStyle(iconColor)
                .frame(width: 36, height: 36)
                .background(iconColor.opacity(0.15), in: Circle())
                .overlay(alignment: .bottomTrailing) {
                    if let bank = transaction.account?.bank {
                        Text(String(bank.shortTitle.prefix(1)))
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 16, height: 16)
                            .background(bank.color, in: Circle())
                            .overlay(Circle().stroke(Color(.systemBackground), lineWidth: 1.5))
                            .offset(x: 3, y: 3)
                    }
                }

            VStack(alignment: .leading, spacing: 2) {
                Text(transaction.title)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            Text(transaction.amount, format: .currency(code: transaction.currency))
                .monospacedDigit()
                .foregroundStyle(amountColor)
        }
    }
}
