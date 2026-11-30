import Foundation
import PDFKit

/// Слово на сторінці PDF разом із горизонтальними межами — щоб розуміти, в якій колонці воно стоїть.
struct PDFWord {
    let text: String
    let minX: CGFloat
    let maxX: CGFloat
}

/// Візуальний рядок сторінки: слова зліва направо.
struct PDFTextLine {
    let words: [PDFWord]

    var tokens: [String] { words.map(\.text) }
    var text: String { tokens.joined(separator: " ") }
}

/// Відновлює рядки й колонки PDF за координатами символів.
/// `PDFPage.string` віддає текст у порядку потоку PDF, а не так, як його видно на сторінці,
/// тому збираємо рядки самі: символи з однаковою висотою → рядок, великі проміжки → нове слово.
enum PDFTextLayout {
    static func lines(in document: PDFDocument) -> [PDFTextLine] {
        var result: [PDFTextLine] = []
        for index in 0..<document.pageCount {
            if let page = document.page(at: index) {
                result.append(contentsOf: lines(on: page))
            }
        }
        return result
    }

    private struct Glyph {
        let char: String
        let rect: CGRect
        var isSpace: Bool { char == " " }
    }

    static func lines(on page: PDFPage) -> [PDFTextLine] {
        guard let string = page.string else { return [] }
        let text = string as NSString
        let count = min(page.numberOfCharacters, text.length)
        guard count > 0 else { return [] }

        var glyphs: [Glyph] = []
        glyphs.reserveCapacity(count)
        for index in 0..<count {
            let rect = page.characterBounds(at: index)
            guard rect.width > 0, rect.height > 0 else { continue }
            let char = text.substring(with: NSRange(location: index, length: 1))
            let isBlank = char.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            glyphs.append(Glyph(char: isBlank ? " " : char, rect: rect))
        }

        // Групуємо в рядки: у PDF вісь Y іде знизу вгору, тож верх сторінки — більший Y.
        glyphs.sort { $0.rect.midY > $1.rect.midY }
        var rows: [[Glyph]] = []
        var rowY: CGFloat = 0
        for glyph in glyphs {
            let tolerance = max(2, glyph.rect.height * 0.4)
            if !rows.isEmpty, abs(rowY - glyph.rect.midY) <= tolerance {
                rows[rows.count - 1].append(glyph)
            } else {
                rows.append([glyph])
                rowY = glyph.rect.midY
            }
        }

        return rows.compactMap { row in
            let words = words(from: row.sorted { $0.rect.minX < $1.rect.minX })
            return words.isEmpty ? nil : PDFTextLine(words: words)
        }
    }

    private static func words(from row: [Glyph]) -> [PDFWord] {
        var words: [PDFWord] = []
        var current = ""
        var minX: CGFloat = 0
        var maxX: CGFloat = 0

        func flush() {
            if !current.isEmpty { words.append(PDFWord(text: current, minX: minX, maxX: maxX)) }
            current = ""
        }

        for glyph in row {
            if glyph.isSpace {
                flush()
                continue
            }
            let gap = glyph.rect.minX - maxX
            if !current.isEmpty, gap > max(1, glyph.rect.height * 0.18) {
                flush()
            }
            if current.isEmpty { minX = glyph.rect.minX }
            current += glyph.char
            maxX = glyph.rect.maxX
        }
        flush()
        return words
    }
}
