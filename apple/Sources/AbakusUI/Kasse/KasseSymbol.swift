/// The symbol of an expense, as the web's `AbakusWeb.Kasse.CategoryIcon` picks its plush: categories are named
/// freely, so German keywords in the name find it; the first match wins, "tag" stands for the rest.
public enum KasseSymbol {
    public static let reimbursement = "banknote"
    public static let balance = "scalemass"
    public static let activity = "waveform.path.ecg"

    private static let keywords: [(symbol: String, words: [String])] = [
        ("cart", ["lebensmittel", "einkauf", "supermarkt", "drogerie"]),
        ("fork.knife", ["restaurant", "essen", "café", "cafe", "gastro", "lieferdienst"]),
        ("key", ["miete", "wohnung"]),
        ("bolt", ["nebenkosten", "strom", "wasser", "heizung", "energie"]),
        ("house", ["haushalt", "möbel", "garten", "reparatur"]),
        ("car", ["transport", "auto", "bahn", "tank", "taxi", "parken", "fahrt", "öpnv"]),
        ("airplane", ["reise", "urlaub", "hotel", "flug"]),
        ("ticket", ["freizeit", "kino", "konzert", "sport", "ausflug", "hobby", "unterhaltung"]),
        ("heart", ["gesundheit", "apotheke", "arzt", "medizin"]),
        ("gift", ["geschenk", "spende"]),
        ("tshirt", ["kleidung", "mode", "schuhe"]),
        ("stroller", ["kind", "baby", "kita"]),
        ("pawprint", ["haustier", "tier"]),
        ("graduationcap", ["bildung", "schule", "kurs", "buch", "bücher"]),
        ("iphone", ["handy", "internet", "telefon", "abo", "streaming"]),
        ("shield", ["versicherung"]),
        ("receipt", ["sonstig", "allgemein"]),
    ]

    public static func of(category name: String?) -> String {
        guard let name = name?.lowercased() else { return "tag" }
        return keywords.first { $0.words.contains(where: name.contains) }?.symbol ?? "tag"
    }
}
