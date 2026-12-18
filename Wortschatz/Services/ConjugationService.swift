import Foundation

/// One row of the conjugation overview, e.g. ("du", "holst ab").
struct ConjugationEntry: Codable, Equatable, Hashable {
    var label: String
    var value: String
}

/// Key forms of a verb from the German Wiktionary template "Deutsch Verb Übersicht".
/// Wiktionary content is CC BY-SA, so it may be stored in the app with attribution.
enum ConjugationService {
    enum FetchError: LocalizedError {
        case notFound
        case network

        var errorDescription: String? {
            switch self {
            case .notFound: "Für dieses Verb wurde keine Konjugation gefunden."
            case .network: "Keine Verbindung. Bitte später noch einmal versuchen."
            }
        }
    }

    static let source = "de.wiktionary.org (CC BY-SA 4.0)"

    /// Template parameter -> label shown in the app, in display order.
    static let fields: [(key: String, label: String)] = [
        ("Präsens_ich", "ich (Präsens)"),
        ("Präsens_du", "du (Präsens)"),
        ("Präsens_er, sie, es", "er/sie/es (Präsens)"),
        ("Präteritum_ich", "ich (Präteritum)"),
        ("Konjunktiv II_ich", "ich (Konjunktiv II)"),
        ("Imperativ Singular", "Imperativ (du)"),
        ("Imperativ Plural", "Imperativ (ihr)"),
        ("Partizip II", "Partizip II"),
        ("Hilfsverb", "Hilfsverb"),
    ]

    static func apiURL(for lemma: String) -> URL? {
        var components = URLComponents(string: "https://de.wiktionary.org/w/api.php")
        components?.queryItems = [
            URLQueryItem(name: "action", value: "parse"),
            URLQueryItem(name: "page", value: lemma),
            URLQueryItem(name: "prop", value: "wikitext"),
            URLQueryItem(name: "format", value: "json"),
            URLQueryItem(name: "formatversion", value: "2"),
            URLQueryItem(name: "redirects", value: "1"),
        ]
        return components?.url
    }

    static func fetch(lemma: String, session: URLSession = .shared) async throws -> [ConjugationEntry] {
        guard let url = apiURL(for: lemma) else { throw FetchError.notFound }
        var request = URLRequest(url: url)
        request.setValue("Wortschatz-iOS/1.0 (personal vocabulary app)", forHTTPHeaderField: "User-Agent")
        let data: Data
        do {
            (data, _) = try await session.data(for: request)
        } catch {
            throw FetchError.network
        }
        struct Response: Decodable {
            struct Parse: Decodable { let wikitext: String }
            let parse: Parse?
        }
        guard let wikitext = try? JSONDecoder().decode(Response.self, from: data).parse?.wikitext else {
            throw FetchError.notFound
        }
        let entries = entries(fromWikitext: wikitext)
        guard !entries.isEmpty else { throw FetchError.notFound }
        return entries
    }

    /// Finds the verb overview template and returns its known fields in display order.
    static func entries(fromWikitext text: String) -> [ConjugationEntry] {
        guard let body = templateBody(named: "Deutsch Verb Übersicht", in: text) else { return [] }
        var params: [String: String] = [:]
        for part in splitTopLevel(body) {
            guard let eq = part.firstIndex(of: "=") else { continue }
            let key = part[..<eq].trimmingCharacters(in: .whitespacesAndNewlines)
            let value = cleanMarkup(String(part[part.index(after: eq)...]))
            if !value.isEmpty, params[key] == nil { params[key] = value }
        }
        return fields.compactMap { field in
            params[field.key].map { ConjugationEntry(label: field.label, value: $0) }
        }
    }

    /// Text between "{{Name" and its matching "}}", nested templates included.
    static func templateBody(named name: String, in text: String) -> String? {
        guard let start = text.range(of: "{{" + name) else { return nil }
        var depth = 1
        var index = start.upperBound
        while index < text.endIndex {
            if text[index...].hasPrefix("{{") {
                depth += 1
                index = text.index(index, offsetBy: 2)
            } else if text[index...].hasPrefix("}}") {
                depth -= 1
                if depth == 0 { return String(text[start.upperBound..<index]) }
                index = text.index(index, offsetBy: 2)
            } else {
                index = text.index(after: index)
            }
        }
        return nil
    }

    /// Splits template parameters on "|" outside nested {{ }} and [[ ]].
    static func splitTopLevel(_ body: String) -> [String] {
        var parts: [String] = []
        var current = ""
        var depth = 0
        let chars = Array(body)
        var i = 0
        while i < chars.count {
            let c = chars[i]
            let next: Character? = i + 1 < chars.count ? chars[i + 1] : nil
            if (c == "{" && next == "{") || (c == "[" && next == "[") {
                depth += 1; current.append(c); current.append(next!); i += 2; continue
            }
            if (c == "}" && next == "}") || (c == "]" && next == "]") {
                depth -= 1; current.append(c); current.append(next!); i += 2; continue
            }
            if c == "|" && depth == 0 {
                parts.append(current); current = ""
            } else {
                current.append(c)
            }
            i += 1
        }
        parts.append(current)
        return parts
    }

    /// Removes wiki links, refs, HTML tags and nested templates from a value.
    static func cleanMarkup(_ value: String) -> String {
        var text = value
        text = text.replacingOccurrences(of: "<ref[^>]*/>", with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: "<ref[^>]*>.*?</ref>", with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: "\\{\\{[^{}]*\\}\\}", with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: "\\[\\[(?:[^|\\]]*\\|)?([^\\]]*)\\]\\]", with: "$1", options: .regularExpression)
        text = text.replacingOccurrences(of: "&nbsp;", with: " ")
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
