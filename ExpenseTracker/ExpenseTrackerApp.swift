import SwiftUI
import SwiftData

@main
struct ExpenseTrackerApp: App {
    @State private var monobankSync = MonobankSync()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(monobankSync)
        }
        .modelContainer(for: [Account.self, MoneyTransaction.self, CategoryRule.self])
    }
}

struct RootView: View {
    @Environment(\.modelContext) private var context

    var body: some View {
        TabView {
            TransactionsView()
                .tabItem { Label("Операції", systemImage: "list.bullet") }

            StatsView()
                .tabItem { Label("Статистика", systemImage: "chart.bar") }

            AccountsView()
                .tabItem { Label("Рахунки", systemImage: "creditcard") }
        }
        .task { TransferMatcher.run(context: context) }
    }
}
