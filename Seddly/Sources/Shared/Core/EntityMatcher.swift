import Foundation

/// Name comparison for people and companies.
enum EntityMatcher {
    static let suggestionThreshold = 0.6

    /// Two names with the same key are the same entity: used whenever a
    /// commitment is attached to an entity. Anything looser is only suggested
    /// to the user, never merged automatically.
    static func key(_ name: String) -> String {
        name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }

    /// Token overlap plus a small containment and edit-distance bonus, 0...1.
    static func similarity(_ a: String, _ b: String) -> Double {
        let tokensA = tokens(a)
        let tokensB = tokens(b)
        guard !tokensA.isEmpty, !tokensB.isEmpty else { return 0 }

        let shared = tokensA.intersection(tokensB).count
        let tokenScore = Double(shared) / Double(min(tokensA.count, tokensB.count))

        let keyA = key(a)
        let keyB = key(b)
        let containsScore = keyA.contains(keyB) || keyB.contains(keyA) ? 0.3 : 0
        var editScore = 0.0
        if keyA.count < 20, keyB.count < 20 {
            let longest = max(keyA.count, keyB.count)
            editScore = max(0, 1 - Double(editDistance(keyA, keyB)) / Double(longest)) * 0.3
        }
        return min(1, tokenScore * 0.7 + containsScore + editScore)
    }

    struct Group: Equatable, Sendable {
        var primary: Int
        var duplicates: [Int]
        var confidence: Double
    }

    /// Indices of names that probably refer to the same entity.
    static func groups(names: [String]) -> [Group] {
        var used: Set<Int> = []
        var result: [Group] = []
        for i in names.indices where !used.contains(i) {
            var matches: [(Int, Double)] = []
            for j in names.indices.dropFirst(i + 1) where !used.contains(j) {
                let score = similarity(names[i], names[j])
                if score >= suggestionThreshold { matches.append((j, score)) }
            }
            guard !matches.isEmpty else { continue }
            used.insert(i)
            used.formUnion(matches.map(\.0))
            result.append(Group(
                primary: i,
                duplicates: matches.map(\.0),
                confidence: matches.map(\.1).min() ?? suggestionThreshold
            ))
        }
        return result
    }

    private static func tokens(_ name: String) -> Set<String> {
        let ignored: Set<String> = ["from", "at", "the", "of", "and", "inc", "llc", "co", "corp"]
        let parts = key(name).split { !$0.isLetter && !$0.isNumber }.map(String.init)
        return Set(parts.filter { !ignored.contains($0) })
    }

    static func editDistance(_ a: String, _ b: String) -> Int {
        let left = Array(a)
        let right = Array(b)
        guard !left.isEmpty else { return right.count }
        guard !right.isEmpty else { return left.count }
        var previous = Array(0...right.count)
        for i in left.indices {
            var current = [i + 1]
            for j in right.indices {
                let substitution = previous[j] + (left[i] == right[j] ? 0 : 1)
                current.append(min(substitution, previous[j + 1] + 1, current[j] + 1))
            }
            previous = current
        }
        return previous[right.count]
    }
}
