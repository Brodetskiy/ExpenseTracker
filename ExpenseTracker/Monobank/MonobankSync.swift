import Foundation
import SwiftData
import Observation

/// Завантажує картки й виписки з Monobank у локальну базу.
/// Ліміт API: 1 запит на 60 секунд, виписка — до 31 дня і 500 операцій за запит.
@MainActor
@Observable
final class MonobankSync {
    static let tokenKey = "monobank.token"
    static let lastSyncKey = "monobank.lastSync"

    private(set) var isRunning = false
    private(set) var status = ""
    private(set) var lastError: String?

    private var lastRequestAt: Date?
    private let minInterval: TimeInterval = 61

    var hasToken: Bool { Keychain.read(Self.tokenKey)?.isEmpty == false }

    func run(context: ModelContext, monthsBack: Int) async {
        guard !isRunning else { return }
        guard let token = Keychain.read(Self.tokenKey), !token.isEmpty else {
            lastError = "Спершу додай токен Monobank."
            return
        }

        isRunning = true
        lastError = nil
        defer { isRunning = false }

        let client = MonobankClient(token: token)

        do {
            status = "Отримую список карток…"
            let info = try await throttled { try await client.clientInfo() }
            let accounts = try upsertAccounts(info.accounts, context: context)
            var knownIds = try existingTransactionIds(context: context)
            let rules = CategoryRules.rulesMap(context: context)

            // Фіксуємо кінець періоду один раз, інакше `.now` «тікає» і на кожну картку йде зайвий запит.
            let syncEnd = Date.now
            let earliest = Calendar.current.date(byAdding: .month, value: -monthsBack, to: syncEnd) ?? syncEnd
            var added = 0

            for account in accounts {
                // Картку могли вимкнути вже під час синхронізації — тоді пропускаємо.
                guard account.syncEnabled, let accountId = account.externalId else { continue }

                // Продовжуємо з останньої відомої операції (з запасом в 1 день), але не раніше межі історії.
                let resumeFrom = latestMonobankDate(of: account)?.addingTimeInterval(-24 * 3600)
                var windowStart = max(earliest, resumeFrom ?? earliest)

                // Вікна коротші за 10 хвилин не запитуємо — це марна хвилина очікування.
                while syncEnd.timeIntervalSince(windowStart) > 600 {
                    try Task.checkCancellation()
                    guard account.syncEnabled else { break }
                    let windowEnd = min(windowStart.addingTimeInterval(MonobankClient.maxWindow), syncEnd)
                    var pageEnd = windowEnd

                    // Пагінація: якщо прийшло 500 операцій, догружаємо старіші в межах вікна.
                    while true {
                        status = "\(account.name): \(windowStart.formatted(date: .abbreviated, time: .omitted)) – \(pageEnd.formatted(date: .abbreviated, time: .omitted))"
                        let items = try await throttled {
                            try await client.statement(accountId: accountId, from: windowStart, to: pageEnd)
                        }

                        for item in items where !knownIds.contains(item.id) {
                            context.insert(makeTransaction(item, account: account, rules: rules))
                            knownIds.insert(item.id)
                            added += 1
                        }

                        guard items.count >= MonobankClient.pageLimit,
                              let oldest = items.map(\.time).min() else { break }
                        pageEnd = Date(timeIntervalSince1970: TimeInterval(oldest - 1))
                    }

                    try context.save()
                    windowStart = windowEnd
                }
            }

            let transfers = TransferMatcher.run(context: context)
            UserDefaults.standard.set(Date.now.timeIntervalSince1970, forKey: Self.lastSyncKey)
            status = "Готово: нових операцій — \(added)" + (transfers > 0 ? ", переказів між своїми — \(transfers)" : "")
        } catch is CancellationError {
            try? context.save()
            status = "Зупинено. Вже завантажене збережено — наступна синхронізація продовжить з того ж місця."
        } catch let error as URLError where error.code == .cancelled {
            try? context.save()
            status = "Зупинено. Вже завантажене збережено — наступна синхронізація продовжить з того ж місця."
        } catch {
            try? context.save()
            lastError = error.localizedDescription
            status = ""
        }
    }

    // MARK: - Ліміт запитів

    private func throttled<T>(_ operation: () async throws -> T) async throws -> T {
        if let last = lastRequestAt {
            let wait = minInterval - Date.now.timeIntervalSince(last)
            if wait > 0 {
                let current = status
                status = "\(current)\nПауза \(Int(wait)) с — ліміт Monobank"
                try await Task.sleep(for: .seconds(wait))
                status = current
            }
        }
        lastRequestAt = .now
        do {
            return try await operation()
        } catch MonobankError.rateLimited {
            status = "Ліміт Monobank — чекаю хвилину…"
            try await Task.sleep(for: .seconds(minInterval))
            lastRequestAt = .now
            return try await operation()
        }
    }

    // MARK: - Робота з базою

    /// Створює рахунки для нових карток Моно; повертає ті, що треба синхронізувати.
    private func upsertAccounts(_ remote: [MonoAccount], context: ModelContext) throws -> [Account] {
        let monoRaw = Bank.monobank.rawValue
        let existing = try context.fetch(FetchDescriptor<Account>(predicate: #Predicate { $0.bankRaw == monoRaw }))

        var result: [Account] = []
        for card in remote {
            if let account = existing.first(where: { $0.externalId == card.id }) {
                result.append(account)
                continue
            }
            let currency = MonoMapping.currency(card.currencyCode)
            let pan = card.maskedPan.first.map { " *\($0.suffix(4))" } ?? ""
            let suffix = currency == "UAH" ? "" : " \(currency)"
            let account = Account(name: "Mono \(MonoMapping.cardTypeName(card.type))\(pan)\(suffix)",
                                  bank: .monobank,
                                  currency: currency,
                                  externalId: card.id)
            context.insert(account)
            result.append(account)
        }
        try context.save()
        return result.filter(\.syncEnabled)
    }

    private func existingTransactionIds(context: ModelContext) throws -> Set<String> {
        let monoRaw = TransactionSource.monobankAPI.rawValue
        let descriptor = FetchDescriptor<MoneyTransaction>(predicate: #Predicate { $0.sourceRaw == monoRaw })
        return Set(try context.fetch(descriptor).compactMap(\.externalId))
    }

    private func latestMonobankDate(of account: Account) -> Date? {
        account.transactions
            .filter { $0.source == .monobankAPI }
            .map(\.date)
            .max()
    }

    private func makeTransaction(_ item: MonoStatementItem, account: Account, rules: [String: Category]) -> MoneyTransaction {
        // Спершу правило користувача для цього магазину, інакше — категорія за MCC.
        let userCategory = item.amount < 0 ? rules[CategoryRule.key(for: item.description)] : nil
        return MoneyTransaction(
            amountMinor: item.amount,
            currency: account.currency,
            date: Date(timeIntervalSince1970: TimeInterval(item.time)),
            title: item.description,
            category: userCategory ?? MonoMapping.category(mcc: item.mcc, amount: item.amount),
            source: .monobankAPI,
            externalId: item.id,
            account: account
        )
    }
}
