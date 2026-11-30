import Foundation
import PDFKit

/// PDF-виписка UKRSIBBANK («Виписка за картковим рахунком клієнта», UKRSIB online → Виписка → PDF).
///
/// Будова виписки:
/// - шапка з «Номер рахунку» (IBAN) і «Доступна сума … UAH»;
/// - блок «Операції за картковим рахунком»: дата операції, дата розрахунку, опис, валюта, сума, сума в валюті рахунку;
///   під деякими операціями після лінії «____» іде примітка (напр. призначення переказу);
/// - блок «Операції за платіжними картками»: перед операціями кожної картки — рядок із маскою картки,
///   у рядку додатково є код авторизації; опис переноситься на кілька рядків;
/// - блок «Поточні блокування» — ще не проведені операції, їх не імпортуємо
///   (після проведення вони з'являться в наступній виписці вже як операції за картками).
enum UkrsibStatementParser {
    static let titleMarker = "Виписка за картковим рахунком"

    private enum Section { case none, account, cards, holds }

    private struct Draft {
        let section: Section
        let dateRaw: String
        let date: Date
        let authCode: String?
        let cardSuffix: String?
        let amountMinor: Int
        let descriptionX: CGFloat
        let currencyX: CGFloat
        var description: [[PDFWord]]
        var note: [[PDFWord]] = []
        var inNote = false
    }

    private static let datePattern = "[0-9]{2}\\.[0-9]{2}\\.[0-9]{4}"
    private static let numberPattern = "[-−]?[0-9]+(\\.[0-9]{2})?"
    private static let currencyPattern = "[A-Z]{3}"
    private static let cardMaskPattern = "[0-9]{6}\\*{4}[0-9]{4}"

    static func parse(_ url: URL) throws -> ParsedStatement {
        guard let document = PDFDocument(url: url) else { throw StatementImportError.unreadable }
        let lines = PDFTextLayout.lines(in: document)
        guard lines.contains(where: { $0.text.contains(titleMarker) }) else {
            throw StatementImportError.unrecognizedStatement
        }

        var section = Section.none
        var sectionFound = false
        var iban: String?
        var currency = "UAH"
        var cardSuffix: String?
        var firstCardSuffix: String?
        var draft: Draft?
        var drafts: [Draft] = []

        func finish() {
            if let draft { drafts.append(draft) }
            draft = nil
        }

        for line in lines {
            let tokens = line.tokens
            guard let first = tokens.first else { continue }
            let text = line.text

            if iban == nil, let found = tokens.first(where: { $0.fullMatch("UA[0-9]{27}") }) {
                iban = found
            }
            if text.hasPrefix("Доступна сума"), let last = tokens.last, last.fullMatch(currencyPattern) {
                currency = last
            }

            // Заголовки блоків. На новій сторінці заголовок повторюється — тоді операцію не закриваємо,
            // бо її опис міг перенестися на цю сторінку.
            if text.hasPrefix("Операції за картковим рахунком") {
                if section != .account { finish() }
                section = .account
                sectionFound = true
                continue
            }
            if text.hasPrefix("Операції за платіжними картками") {
                if section != .cards { finish() }
                section = .cards
                sectionFound = true
                continue
            }
            if text.hasPrefix("Поточні блокування") {
                finish()
                section = .holds
                continue
            }
            if first == "Разом" {
                finish()
                continue
            }
            guard section == .account || section == .cards else { continue }

            // Новий рядок операції.
            if first.fullMatch(datePattern),
               let started = startDraft(line, section: section, cardSuffix: cardSuffix) {
                finish()
                draft = started
                continue
            }

            // Продовження опису: рядок починається в колонці «Опис операції».
            if var current = draft, let firstWord = line.words.first,
               firstWord.minX >= current.descriptionX - 8 {
                if tokens.allSatisfy({ token in token.allSatisfy { $0 == "_" } }) {
                    current.inNote = true
                } else if current.inNote {
                    current.note.append(line.words)
                } else {
                    current.description.append(line.words)
                }
                draft = current
                continue
            }

            // Рядок картки: «MASTERCARD PLATINUM 535129****3155 …».
            if let mask = tokens.first(where: { $0.fullMatch(cardMaskPattern) }) {
                finish()
                cardSuffix = ParseHelpers.lastFour(mask)
                if firstCardSuffix == nil { firstCardSuffix = cardSuffix }
            }
        }
        finish()

        guard sectionFound else { throw StatementImportError.unrecognizedStatement }

        let accountKey = iban ?? "ukrsib-unknown"
        var occurrences: [String: Int] = [:]
        let items: [ParsedTransaction] = drafts.map { draft in
            let description = joinLines(draft.description, currencyX: draft.currencyX)
            let note = joinLines(draft.note, currencyX: draft.currencyX)
            var title = merchantTitle(from: description)
            if !note.isEmpty { title += " · \(note)" }

            // Однакові операції в один день (напр. дві однакові комісії) розрізняємо порядковим номером.
            let base: String
            if draft.section == .cards {
                base = "ukrsib|\(accountKey)|\(draft.cardSuffix ?? "card")|\(draft.authCode ?? "-")|\(draft.dateRaw)|\(draft.amountMinor)"
            } else {
                base = "ukrsib|\(accountKey)|account|\(draft.dateRaw)|\(draft.amountMinor)|\(description)"
            }
            let number = (occurrences[base] ?? 0) + 1
            occurrences[base] = number

            return ParsedTransaction(
                externalId: "\(base)#\(number)",
                date: draft.date,
                amountMinor: draft.amountMinor,
                title: title,
                mcc: nil,
                categoryHint: categoryHint(for: description, amount: draft.amountMinor)
            )
        }

        let suffix = firstCardSuffix ?? String(accountKey.suffix(4))
        return ParsedStatement(
            bank: .ukrsib,
            accountId: accountKey,
            accountName: "UKRSIB *\(suffix)\(currency == "UAH" ? "" : " \(currency)")",
            currency: currency,
            transactions: items
        )
    }

    // MARK: - Рядок операції

    /// `дата [дата розрахунку] [код авторизації] опис… ВАЛЮТА сума сума_в_валюті_рахунку`
    private static func startDraft(_ line: PDFTextLine, section: Section, cardSuffix: String?) -> Draft? {
        let words = line.words
        var index = 1
        if words.count > index, words[index].text.fullMatch(datePattern) { index += 1 }

        var authCode: String?
        if section == .cards, words.count > index, words[index].text.fullMatch("[0-9A-Z]{4,8}") {
            authCode = words[index].text
            index += 1
        }

        // Справа наліво: числа, а перед ними код валюти.
        var end = words.count
        while end > index, words[end - 1].text.fullMatch(numberPattern) { end -= 1 }
        guard end < words.count, end > index + 1, words[end - 1].text.fullMatch(currencyPattern) else { return nil }

        // Тисячі відокремлені пробілами («-1 918.00»), тож одна сума — кілька слів; кожна закінчується на «.00».
        var amounts: [String] = []
        var part = ""
        for word in words[end...] {
            part += word.text.replacingOccurrences(of: "−", with: "-")
            if word.text.contains(".") {
                amounts.append(part)
                part = ""
            }
        }

        guard let raw = amounts.last,
              let amount = ParseHelpers.minorUnits(raw), amount != 0,
              let day = ParseHelpers.date(words[0].text, formats: ["dd.MM.yyyy"]) else { return nil }

        // У виписці лише дата без часу — ставимо полудень, щоб операція не «з'їжджала» на сусідній день.
        let date = Calendar.current.date(byAdding: .hour, value: 12, to: day) ?? day
        let descriptionWords = Array(words[index..<(end - 1)])

        return Draft(
            section: section,
            dateRaw: words[0].text,
            date: date,
            authCode: authCode,
            cardSuffix: section == .cards ? cardSuffix : nil,
            amountMinor: amount,
            descriptionX: descriptionWords.first?.minX ?? words[end - 1].minX,
            currencyX: words[end - 1].minX,
            description: [descriptionWords]
        )
    }

    /// Склеює перенесені рядки опису. Якщо рядок — одне довге слово, що впирається в праву межу колонки,
    /// банк розірвав його посередині («…\ZYN» + «GA - EMPIRE»), і склеюємо без пробілу.
    private static func joinLines(_ lines: [[PDFWord]], currencyX: CGFloat) -> String {
        var result = ""
        var previous: [PDFWord]?
        for words in lines where !words.isEmpty {
            let text = words.map(\.text).joined(separator: " ")
            if let previous, let last = previous.last {
                let hardBreak = previous.count == 1 && currencyX - last.maxX < 20
                result += hardBreak ? text : " " + text
            } else {
                result = text
            }
            previous = words
        }
        return result
    }

    // MARK: - Назва й категорія

    /// «Оплата товарів\послуг\S1K907T7\UA\KIEV\Pankivsk\DialogKafe : Apple Pay ****0604.» → «DialogKafe».
    /// Для інших операцій — перша частина опису («Переказ грошових коштів з картки на картку …»).
    static func merchantTitle(from description: String) -> String {
        let head = description.components(separatedBy: " : ").first ?? description
        let parts = head
            .components(separatedBy: "\\")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        if head.hasPrefix("Оплата товарів"), parts.count > 5, let merchant = parts.last {
            let cleaned = merchant.trimmingCharacters(in: CharacterSet(charactersIn: "*_ "))
            if !cleaned.isEmpty { return cleaned }
        }
        return parts.first ?? description
    }

    private static let keywordCategories: [(Category, [String])] = [
        (.groceries, ["silpo", "сільпо", "atb", "атб", "novus", "fora", "фора", "varus", "auchan", "ашан", "eko market", "tavria"]),
        (.cafe, ["glovo", "kafe", "cafe", "кафе", "kava", "кава", "coffee", "mcdonald", "kfc", "pizza", "sushi", "restoran", "ресторан", "khinkali"]),
        (.transport, ["uklon", "bolt", "uber", "wog", "okko", "socar"]),
        (.entertainment, ["zynga", "steam", "netflix", "spotify", "playstation", "megogo"]),
        (.health, ["apteka", "аптека", "pharm"]),
    ]

    /// MCC у PDF немає, тож категорію підказуємо за ключовими словами опису.
    static func categoryHint(for description: String, amount: Int) -> Category? {
        guard amount < 0 else { return nil }
        let lower = description.lowercased()
        if lower.contains("комісія") || lower.contains("готівк") { return .other }
        for (category, keywords) in keywordCategories where keywords.contains(where: { lower.contains($0) }) {
            return category
        }
        if lower.contains("переказ") || lower.contains("перерахування") { return .transfers }
        return nil
    }
}

private extension String {
    /// Повний збіг рядка з регулярним виразом.
    func fullMatch(_ pattern: String) -> Bool {
        range(of: "^(?:\(pattern))$", options: .regularExpression) != nil
    }
}
