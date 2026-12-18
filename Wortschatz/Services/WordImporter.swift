import Foundation
import SwiftData

/// One CSV row. Unknown columns are ignored and missing columns are empty,
/// so the importer keeps working when the word list gains or loses columns.
struct WordRecord: Equatable {
    var lemma: String
    var article: String = ""
    var plural: String = ""
    var pluralNotation: String = ""
    var pluralCheck: String = ""
    var forms: String = ""
    var reflexive: String = ""
    var preposition: String = ""
    var level: String = ""
    var example: String = ""
    var topic: String = ""
    var stressSyllable: Int? = nil
    var ipa: String = ""
    var translationES: String = ""
    var exampleES: String = ""
    var wortart: String = ""

    var key: String { Word.makeKey(lemma: lemma, article: article) }

    init(lemma: String, article: String = "", level: String = "A1") {
        self.lemma = lemma
        self.article = article
        self.level = level
    }

    /// Returns nil for rows without a lemma.
    init?(row: [String: String]) {
        let lemma = row["lemma", default: ""]
        guard !lemma.isEmpty else { return nil }
        self.lemma = lemma
        article = row["article", default: ""].lowercased()
        plural = row["plural", default: ""]
        pluralNotation = row["plural_notation", default: ""]
        pluralCheck = row["plural_check", default: ""]
        forms = row["forms", default: ""]
        reflexive = row["reflexive", default: ""]
        preposition = row["preposition", default: ""]
        level = row["level", default: ""].uppercased()
        example = row["example", default: ""]
        topic = row["topic", default: row["thema", default: ""]]
        // Empty or invalid means "no stress known".
        stressSyllable = Int(row["stress_syllable", default: ""]).flatMap { $0 >= 1 ? $0 : nil }
        // Tolerate slashes in the source: the card adds them.
        ipa = row["ipa", default: ""].trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        translationES = row["translation_es", default: ""]
        exampleES = row["example_es", default: ""]
        wortart = row["wortart", default: ""]
    }
}

struct ImportResult: Equatable {
    var inserted = 0
    var updated = 0
    var hidden = 0
    var skipped = false
}

enum WordImporter {
    /// First file found in the app bundle wins. Put the final list in the app's Resources folder as words_clean.csv.
    static let bundledFiles = ["words_clean", "words_sample"]
    static let fingerprintKey = "importedCSVFingerprint"

    static func bundledCSV(in bundle: Bundle = .main) -> String? {
        for name in bundledFiles {
            if let url = bundle.url(forResource: name, withExtension: "csv"),
               let text = try? String(contentsOf: url, encoding: .utf8) {
                return text
            }
        }
        return nil
    }

    /// Imports the bundled CSV when it changed since the last import.
    @discardableResult
    static func importIfNeeded(into context: ModelContext, defaults: UserDefaults = .standard) throws -> ImportResult {
        guard let text = bundledCSV() else { return ImportResult(skipped: true) }
        let stamp = fingerprint(text)
        if defaults.string(forKey: fingerprintKey) == stamp {
            return ImportResult(skipped: true)
        }
        let result = try importCSV(text, into: context)
        defaults.set(stamp, forKey: fingerprintKey)
        return result
    }

    static func importCSV(_ text: String, into context: ModelContext) throws -> ImportResult {
        let records = CSVParser.records(text).compactMap { WordRecord(row: $0) }
        return try importRecords(records, into: context)
    }

    /// Upserts by lemma + article. Progress is never reset; words missing from the CSV are hidden, not deleted.
    static func importRecords(_ records: [WordRecord], into context: ModelContext) throws -> ImportResult {
        var result = ImportResult()
        let existing = try context.fetch(FetchDescriptor<Word>())
        var byKey = Dictionary(existing.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        var seen = Set<String>()

        for (index, record) in records.enumerated() {
            let key = record.key
            guard seen.insert(key).inserted else { continue } // first occurrence wins
            if let word = byKey[key] {
                word.update(from: record, sortIndex: index)
                result.updated += 1
            } else {
                let word = Word(record: record, sortIndex: index)
                context.insert(word)
                byKey[key] = word
                result.inserted += 1
            }
        }
        for word in existing where !seen.contains(word.key) && word.inCurrentList {
            word.inCurrentList = false
            result.hidden += 1
        }
        try context.save()
        return result
    }

    /// FNV-1a hash, stable across launches (unlike String.hashValue).
    static func fingerprint(_ text: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01B3
        }
        return String(hash, radix: 16)
    }
}
