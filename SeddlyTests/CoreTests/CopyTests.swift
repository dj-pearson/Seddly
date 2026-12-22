import Foundation
import Testing

/// Checks the text of the app itself, so that a claim nobody can back up, or a
/// promise the code doesn't keep, can't come back unnoticed.
@Suite("App text")
struct CopyTests {
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private struct Catalog: Decodable {
        struct Entry: Decodable { var localizations: [String: Localization]? }
        struct Localization: Decodable {
            var variations: Variations?
            var substitutions: [String: Substitution]?
        }
        struct Substitution: Decodable { var variations: Variations }
        struct Variations: Decodable { var plural: [String: Unit] }
        struct Unit: Decodable { var stringUnit: Text }
        struct Text: Decodable { var value: String }

        let sourceLanguage: String
        let strings: [String: Entry]
    }

    private static func catalog() throws -> Catalog {
        let file = root.appendingPathComponent("Seddly/Resources/Localizable.xcstrings")
        return try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: file))
    }

    private static func sources() throws -> [(name: String, text: String)] {
        let folders = ["Seddly/Sources", "SeddlyShareExtension", "SeddlyWatch", "SeddlyWatchComplication", "SeddlyWidget"]
        return try folders.flatMap { folder in
            let files = FileManager.default.enumerator(
                at: root.appendingPathComponent(folder), includingPropertiesForKeys: nil
            )
            return try (files?.compactMap { $0 as? URL } ?? [])
                .filter { $0.pathExtension == "swift" }
                .map { ($0.lastPathComponent, try String(contentsOf: $0, encoding: .utf8)) }
        }
    }

    @Test("No invented praise, users or awards")
    func noInventedClaims() throws {
        let banned = [
            "testimonial", "trusted by", "join thousands", "join millions", "app of the", "award", "rated #",
            "star rating", "happy users", "loved by", "as seen in", "refer a friend", "referral", "limited time",
        ]
        let sources = try Self.sources()
        #expect(sources.count > 50)
        for (name, text) in sources {
            let text = text.lowercased()
            for phrase in banned { #expect(!text.contains(phrase), "“\(phrase)” in \(name)") }
        }
    }

    @Test("No privacy promise that Pro would break")
    func noFalsePrivacyClaims() throws {
        let banned = [
            "nothing leaves", "never leaves your", "data never leaves", "100% private", "completely private",
            "fully encrypted", "zero-knowledge", "we never see",
        ]
        for text in try Self.catalog().strings.keys {
            for phrase in banned { #expect(!text.lowercased().contains(phrase), "“\(phrase)” in “\(text)”") }
        }
    }

    @Test("The text shown before anything is sent names who receives it")
    func disclosure() throws {
        let sources = Dictionary(try Self.sources(), uniquingKeysWith: { first, _ in first })
        for file in ["AITextReviewView.swift", "PrivacyInfoView.swift", "OnboardingView.swift"] {
            let text = try #require(sources[file])
            #expect(text.contains("Supabase"), "\(file)")
            #expect(text.contains("Anthropic"), "\(file)")
        }
    }

    /// Reading it shows a system prompt, so it happens only through the system's
    /// paste button.
    @Test("The clipboard is written, never read")
    func clipboard() throws {
        for (name, text) in try Self.sources() {
            #expect(!text.contains("hasStrings"), "\(name)")
            for match in text.matches(of: /UIPasteboard\.general\.string(?<rest>.{0,3})/) {
                #expect(match.output.rest.hasPrefix(" = "), "\(name)")
            }
        }
    }

    /// Xcode adds missing keys when it builds, but translators only see what is
    /// in the repository.
    @Test("Text in the code is in the catalog")
    func catalogIsComplete() throws {
        let keys = try Self.catalog().strings
        let call = /(?:String\(localized: |\bText\(|\bButton\(|\bLabel\(|\bSection\(|\bToggle\(|\.navigationTitle\()"(?<text>[^"\\]+)"/
        var checked = 0
        for (name, text) in try Self.sources() where name != "PreviewSupport.swift" {
            for match in text.matches(of: call) {
                let key = String(match.output.text)
                #expect(keys[key] != nil, "“\(key)” in \(name)")
                checked += 1
            }
        }
        #expect(checked > 300)
    }

    @Test("Counts have a singular and a plural")
    func plurals() throws {
        let catalog = try Self.catalog()
        #expect(catalog.sourceLanguage == "en")
        var checked = 0
        for (key, entry) in catalog.strings where key.contains(/%lld [a-z ]*(items|commitments|screenshots|days|weeks|months|years|texts)\b/) {
            let english = entry.localizations?["en"]
            let plural = try #require(
                english?.variations?.plural ?? english?.substitutions?.first?.value.variations.plural, "\(key)"
            )
            #expect(plural["one"] != nil && plural["other"] != nil, "\(key)")
            #expect(plural["one"]?.stringUnit.value != plural["other"]?.stringUnit.value, "\(key)")
            checked += 1
        }
        #expect(checked > 15)
    }
}
