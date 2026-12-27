import UIKit

/// Lays out a dispute summary on US Letter pages.
enum DisputePDF {
    /// Under every page, and under the summary in the app. A summary that
    /// Claude wrote says so, because it can get things wrong.
    static func footer(for summary: DisputeSummary) -> String {
        summary.isWrittenByAI
            ? String(localized: "Written by AI (Anthropic Claude). Check it before you rely on it. Not legal advice.")
            : String(localized: "A factual timeline of recorded commitments. Not legal advice.")
    }

    private static let page = CGRect(x: 0, y: 0, width: 612, height: 792)
    private static let margin: CGFloat = 54

    /// Paper is white in dark mode too, so these don't adapt.
    private enum Ink {
        static let text = UIColor(rgb: 0x14152B)
        static let muted = UIColor(rgb: 0x575A77)
        static let line = UIColor(rgb: 0xDFE1EC)
    }

    /// Writes the document to a temporary file with a readable name.
    static func write(_ summary: DisputeSummary, date: Date = .now) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(fileName(for: summary.entityName))
        // Names and promises are in it, so it is readable only while unlocked.
        try data(for: summary, date: date).write(to: url, options: [.atomic, .completeFileProtection])
        return url
    }

    static func fileName(for entityName: String) -> String {
        let safe = entityName
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: "-")
        return "Dispute-Summary-\(safe.isEmpty ? "Seddly" : String(safe.prefix(60))).pdf"
    }

    static func data(for summary: DisputeSummary, date: Date = .now) -> Data {
        UIGraphicsPDFRenderer(bounds: page).pdfData { context in
            let width = page.width - margin * 2
            let bottom = page.height - margin - 24
            let note = footer(for: summary)
            var y = beginPage(context, footer: note)

            let title = String(localized: "Dispute summary: \(summary.entityName)")
            y += draw(title, font: .boldSystemFont(ofSize: 20), color: Ink.text, y: y, width: width) + 4
            let day = date.formatted(date: .long, time: .shortened)
            let subtitle = String(localized: "Generated \(day) by Seddly")
            y += draw(subtitle, font: .systemFont(ofSize: 10), color: Ink.muted, y: y, width: width) + 12
            line(at: y)
            y += 16

            for piece in summary.text.components(separatedBy: "\n").flatMap(pieces) {
                let font = UIFont.systemFont(ofSize: 11)
                let height = piece.isEmpty ? 8 : self.height(of: piece, font: font, width: width)
                if y + height > bottom { y = beginPage(context, footer: note) }
                if !piece.isEmpty { draw(piece, font: font, color: Ink.text, y: y, width: width) }
                y += height + 3
            }
        }
    }

    /// Splits text that could be taller than a page.
    private static func pieces(of paragraph: String) -> [String] {
        let limit = 1_500
        guard paragraph.count > limit else { return [paragraph] }
        var pieces: [String] = []
        var current = ""
        for word in paragraph.split(separator: " ", omittingEmptySubsequences: false) {
            if current.count + word.count > limit, !current.isEmpty {
                pieces.append(current)
                current = ""
            }
            current += current.isEmpty ? String(word) : " " + word
        }
        return pieces + [current]
    }

    /// Returns where the text starts.
    private static func beginPage(_ context: UIGraphicsPDFRendererContext, footer: String) -> CGFloat {
        context.beginPage()
        let y = page.height - margin
        line(at: y - 8)
        draw(footer, font: .systemFont(ofSize: 9), color: Ink.muted, y: y, width: page.width - margin * 2)
        return margin
    }

    private static func line(at y: CGFloat) {
        let path = UIBezierPath()
        path.move(to: CGPoint(x: margin, y: y))
        path.addLine(to: CGPoint(x: page.width - margin, y: y))
        Ink.line.setStroke()
        path.stroke()
    }

    private static func height(of text: String, font: UIFont, width: CGFloat) -> CGFloat {
        (text as NSString).boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font], context: nil
        ).height.rounded(.up)
    }

    /// Returns the height of what was drawn.
    @discardableResult
    private static func draw(_ text: String, font: UIFont, color: UIColor, y: CGFloat, width: CGFloat) -> CGFloat {
        let height = height(of: text, font: font, width: width)
        (text as NSString).draw(
            in: CGRect(x: margin, y: y, width: width, height: height),
            withAttributes: [.font: font, .foregroundColor: color]
        )
        return height
    }
}
