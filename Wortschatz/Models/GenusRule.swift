import Foundation

/// A gender rule based on a word ending (from `genus_rules.json`).
struct GenusRule: Codable, Identifiable, Hashable {
    struct Source: Codable, Hashable {
        let name: String
        let url: String
    }

    let id: String
    let titel: String
    let typ: String
    let muster: String
    let genus: String
    let verlaesslichkeit: String
    let erklaerung: String
    let beispiele: [String]
    let ausnahmen: [String]
    let nWorter: Int
    let nAusnahmen: Int
    let falsosPositivos: [String]
    let pluralRequerido: String
    let ausschliessenEndungen: [String]
    let quellen: [Source]
    let pruefstatus: String
    /// Only for topic rules (`typ == "thema"`): the lemmas the rule covers.
    let woerter: [String]?

    enum CodingKeys: String, CodingKey {
        case id, titel, typ, muster, genus, verlaesslichkeit, erklaerung, beispiele, ausnahmen, quellen, pruefstatus, woerter
        case nWorter = "n_palabras"
        case nAusnahmen = "n_ausnahmen"
        case falsosPositivos = "falsos_positivos"
        case pluralRequerido = "plural_requerido"
        case ausschliessenEndungen = "ausschliessen_endungen"
    }

    var isTopic: Bool { typ == "thema" }

    var gender: Genus? { Genus(rawValue: genus) }
}
