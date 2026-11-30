import Foundation

// MARK: - Відповіді API (https://api.monobank.ua/docs/)

struct MonoClientInfo: Decodable {
    let clientId: String
    let name: String
    let accounts: [MonoAccount]
}

struct MonoAccount: Decodable {
    let id: String
    let balance: Int
    let creditLimit: Int
    let type: String          // black, white, platinum, iron, fop, yellow, eAid, ...
    let currencyCode: Int     // ISO 4217 numeric: 980 = UAH
    let maskedPan: [String]
    let iban: String?
}

struct MonoStatementItem: Decodable {
    let id: String
    let time: Int             // Unix time, секунди
    let description: String
    let mcc: Int
    let hold: Bool
    let amount: Int           // у копійках валюти рахунку, від'ємна = витрата
    let currencyCode: Int
    let comment: String?
}

enum MonobankError: LocalizedError {
    case invalidToken
    case rateLimited
    case http(Int, String)

    var errorDescription: String? {
        switch self {
        case .invalidToken: "Токен недійсний. Згенеруй новий на api.monobank.ua."
        case .rateLimited:  "Monobank просить зачекати (ліміт запитів)."
        case .http(let code, let body): "Помилка Monobank (\(code)): \(body)"
        }
    }
}

// MARK: - Клієнт

struct MonobankClient {
    let token: String
    private let baseURL = "https://api.monobank.ua"

    /// Максимум операцій в одній відповіді виписки.
    static let pageLimit = 500
    /// Максимальна довжина періоду виписки (31 день).
    static let maxWindow: TimeInterval = 31 * 24 * 3600

    func clientInfo() async throws -> MonoClientInfo {
        try await get("/personal/client-info")
    }

    func statement(accountId: String, from: Date, to: Date) async throws -> [MonoStatementItem] {
        let f = Int(from.timeIntervalSince1970)
        let t = Int(to.timeIntervalSince1970)
        return try await get("/personal/statement/\(accountId)/\(f)/\(t)")
    }

    private func get<T: Decodable>(_ path: String) async throws -> T {
        guard let url = URL(string: baseURL + path) else { throw URLError(.badURL) }
        var request = URLRequest(url: url)
        request.setValue(token, forHTTPHeaderField: "X-Token")
        request.timeoutInterval = 30

        let (data, response) = try await URLSession.shared.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0

        switch code {
        case 200:      return try JSONDecoder().decode(T.self, from: data)
        case 401, 403: throw MonobankError.invalidToken
        case 429:      throw MonobankError.rateLimited
        default:       throw MonobankError.http(code, String(data: data, encoding: .utf8) ?? "")
        }
    }
}

// MARK: - Перетворення даних Monobank у наші моделі

enum MonoMapping {
    static func currency(_ code: Int) -> String {
        switch code {
        case 980: "UAH"
        case 840: "USD"
        case 978: "EUR"
        case 985: "PLN"
        case 826: "GBP"
        default:  "XXX"
        }
    }

    static func cardTypeName(_ type: String) -> String {
        switch type {
        case "black":         "Чорна"
        case "white":         "Біла"
        case "platinum":      "Platinum"
        case "iron":          "Iron"
        case "fop":           "ФОП"
        case "yellow":        "Жовта"
        case "eAid":          "єПідтримка"
        case "madeInUkraine": "Made in Ukraine"
        case "rebuilding":    "Відновлення"
        default:              type
        }
    }

    /// Категорія за MCC-кодом торговця.
    static func category(mcc: Int, amount: Int) -> Category {
        if amount > 0 { return .income }
        switch mcc {
        case 5411, 5412, 5422, 5441, 5451, 5462, 5499:
            return .groceries
        case 5811, 5812, 5813, 5814:
            return .cafe
        case 4111, 4121, 4131, 4784, 4789, 5172, 5541, 5542, 7523:
            return .transport
        case 5912, 8011, 8021, 8031, 8041, 8042, 8043, 8049, 8050, 8062, 8071, 8099:
            return .health
        case 4812, 4814, 4899, 4900:
            return .utilities
        case 5815, 5816, 5817, 5818, 7832, 7841, 7922, 7991, 7994, 7995, 7996, 7997, 7999:
            return .entertainment
        case 4829, 6010, 6011, 6012, 6538, 6540:
            return .transfers
        case 5200...5999:
            return .shopping
        default:
            return .other
        }
    }
}
