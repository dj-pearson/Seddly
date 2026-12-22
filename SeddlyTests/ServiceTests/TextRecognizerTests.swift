import Testing
import UIKit
@testable import Seddly

@Suite("Text recognition")
struct TextRecognizerTests {
    static func image(_ text: String) -> UIImage {
        let bounds = CGRect(x: 0, y: 0, width: 900, height: 200)
        return UIGraphicsImageRenderer(size: bounds.size).image { context in
            UIColor.white.setFill()
            context.fill(bounds)
            (text as NSString).draw(
                in: bounds.insetBy(dx: 20, dy: 60),
                withAttributes: [.font: UIFont.systemFont(ofSize: 36), .foregroundColor: UIColor.black]
            )
        }
    }

    @Test("Reads rendered text")
    func readsText() async throws {
        let text = try await TextRecognizer.text(in: Self.image("We will deliver the project by Friday"))
        #expect(text.lowercased().contains("deliver the project"))
    }

    @Test("A blank image has no text")
    func blank() async throws {
        #expect(try await TextRecognizer.text(in: Self.image("")).isEmpty)
    }

    @Test("Many images at once all finish")
    func parallel() async throws {
        let count = try await withThrowingTaskGroup(of: Bool.self) { group in
            for _ in 0 ..< 8 {
                group.addTask { try await !TextRecognizer.text(in: Self.image("Payment due Friday")).isEmpty }
            }
            return try await group.reduce(0) { $1 ? $0 + 1 : $0 }
        }
        #expect(count == 8)
    }
}
