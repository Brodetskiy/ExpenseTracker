import SwiftUI
import SwiftData

struct AddTransactionView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Account.name) private var accounts: [Account]

    @State private var isExpense = true
    @State private var amountText = ""
    @State private var title = ""
    @State private var category: Category = .groceries
    @State private var account: Account?
    @State private var date = Date.now

    var body: some View {
        NavigationStack {
            Form {
                Picker("Тип", selection: $isExpense) {
                    Text("Витрата").tag(true)
                    Text("Дохід").tag(false)
                }
                .pickerStyle(.segmented)

                Section {
                    TextField("Сума", text: $amountText)
                        .keyboardType(.decimalPad)
                    TextField("Опис (необов'язково)", text: $title)
                }

                Section {
                    if isExpense {
                        Picker("Категорія", selection: $category) {
                            ForEach(Category.allCases.filter { $0 != .income }) { cat in
                                Label(cat.title, systemImage: cat.icon).tag(cat)
                            }
                        }
                    }
                    Picker("Рахунок", selection: $account) {
                        Text("Без рахунку").tag(Account?.none)
                        ForEach(accounts) { acc in
                            Text(acc.name).tag(Optional(acc))
                        }
                    }
                    DatePicker("Дата", selection: $date)
                }
            }
            .navigationTitle("Нова операція")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Скасувати") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Зберегти", action: save)
                        .disabled(amountInMinorUnits == nil)
                }
            }
        }
    }

    /// "123,45" або "123.45" → 12345 копійок.
    private var amountInMinorUnits: Int? {
        let normalized = amountText
            .replacingOccurrences(of: ",", with: ".")
            .replacingOccurrences(of: " ", with: "")
        guard let value = Decimal(string: normalized), value > 0 else { return nil }
        return Int(NSDecimalNumber(decimal: value * 100).doubleValue.rounded())
    }

    private func save() {
        guard let minor = amountInMinorUnits else { return }
        let finalCategory: Category = isExpense ? category : .income
        let tx = MoneyTransaction(
            amountMinor: isExpense ? -minor : minor,
            currency: account?.currency ?? "UAH",
            date: date,
            title: title.trimmingCharacters(in: .whitespaces).isEmpty ? finalCategory.title : title,
            category: finalCategory,
            source: .manual,
            account: account
        )
        context.insert(tx)
        dismiss()
    }
}
