import Foundation
import SwiftUI

/// Splits German words into syllables by vowel nuclei, to mark the stressed one.
/// Nuclei: a e i o u ä ö ü y; ei ie eu äu au aa ee oo count as one.
enum Syllables {
    private static let vowels = Set("aeiouäöüy")
    private static let digraphs: Set<String> = ["ei", "ie", "eu", "äu", "au", "aa", "ee", "oo"]
    /// Consonant groups that are not broken between syllables.
    private static let clusters = ["sch", "ch", "ck", "ph", "th"]

    /// Pieces that join back into `text`.
    static func split(_ text: String) -> [String] {
        let chars = Array(text)
        guard !chars.isEmpty else { return [] }

        // Nuclei as half-open index ranges.
        var nuclei: [Range<Int>] = []
        var i = 0
        while i < chars.count {
            guard vowels.contains(Character(chars[i].lowercased())) else { i += 1; continue }
            var length = 1
            if i + 1 < chars.count, digraphs.contains(String(chars[i...i + 1]).lowercased()) { length = 2 }
            nuclei.append(i..<i + length)
            i += length
        }
        guard nuclei.count > 1 else { return [text] }

        // One cut between each pair of nuclei.
        var cuts: [Int] = []
        for (current, next) in zip(nuclei, nuclei.dropFirst()) {
            let gap = current.upperBound..<next.lowerBound
            var cut = gap.upperBound
            if gap.count >= 1 {
                cut = gap.upperBound - 1 // the last consonant starts the next syllable
                let tail = String(chars[gap]).lowercased()
                if let cluster = clusters.first(where: { tail.hasSuffix($0) }), gap.count >= cluster.count {
                    cut = gap.upperBound - cluster.count
                }
                if gap.count == 1 { cut = gap.lowerBound }
            }
            cuts.append(cut)
        }

        var pieces: [String] = []
        var start = 0
        for cut in cuts + [chars.count] {
            pieces.append(String(chars[start..<cut]))
            start = cut
        }
        return pieces
    }

    /// The stressed syllable, or nil when the number is missing or doesn't fit.
    static func stressedSyllable(in lemma: String, stress: Int?) -> String? {
        guard let stress, stress >= 1 else { return nil }
        let pieces = split(lemma)
        guard stress <= pieces.count else { return nil }
        return pieces[stress - 1]
    }

    /// `prefix` + lemma, with the stressed syllable bold and underlined (nothing marked if it doesn't fit).
    static func attributed(prefix: String = "", lemma: String, stress: Int?, fontSize: CGFloat = 40) -> AttributedString {
        var result = AttributedString(prefix)
        let pieces = split(lemma)
        let marked = stress.flatMap { $0 >= 1 && $0 <= pieces.count ? $0 - 1 : nil }
        for (index, piece) in pieces.enumerated() {
            var part = AttributedString(piece)
            if index == marked {
                part.underlineStyle = .single
                part.font = .system(size: fontSize, weight: .heavy, design: .rounded)
            }
            result += part
        }
        return result
    }
}
