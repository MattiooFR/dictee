import Foundation

public enum ModeleLocal: String, CaseIterable, Sendable {
    case whisper, parakeet, cohere
    case cohereNano = "cohere-nano"
    case tinyasr

    public var titre: String {
        switch self {
        case .whisper: return "Whisper Large V3 Turbo"
        case .parakeet: return "Parakeet TDT 0.6B v3"
        case .cohere: return "Cohere Transcribe 2 · 8 bits"
        case .cohereNano: return "Cohere Transcribe 2 Nano · 8 bits"
        case .tinyasr: return "TinyASR · 34 Mo"
        }
    }

    public static var titreComparaison: String { "Mode comparaison (\(allCases.count) modèles)" }
}

public struct Configuration: Sendable {
    public var retentionTexteJours: Int?
    public var modele: ModeleLocal = .whisper
    public var toujoursPret = false
    public var inactiviteSecondes: Double = 900
    public var purgeSecondes: Double = 60
    public var cacheMo = 512
    public static var chemin: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/dictee/config.json")
    }

    public static func charger(_ url: URL = chemin) -> Configuration {
        var c = Configuration()
        guard let data = try? Data(contentsOf: url),
              let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return c }
        if let jours = o["retentionTexteJours"] as? Int, (1...36500).contains(jours) { c.retentionTexteJours = jours }
        c.modele = (o["modele"] as? String).flatMap(ModeleLocal.init(rawValue:)) ?? .whisper
        c.toujoursPret = o["toujoursPret"] as? Bool ?? false
        if let n = o["inactiviteSecondes"] as? Double, n.isFinite, n >= 180, n / 60 < Double(Int.max) { c.inactiviteSecondes = n }
        if let n = o["purgeSecondes"] as? Double, n.isFinite, n >= 1 { c.purgeSecondes = n }
        if let n = o["cacheMo"] as? Int, (64...2048).contains(n) { c.cacheMo = n }
        return c
    }

    public func enregistrer(_ url: URL = chemin) throws {
        var o: [String: Any] = ["modele": modele.rawValue, "toujoursPret": toujoursPret, "inactiviteSecondes": inactiviteSecondes,
                                "purgeSecondes": purgeSecondes, "cacheMo": cacheMo]
        o["retentionTexteJours"] = retentionTexteJours
        try Fichiers.remplacer(url, par: JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted, .sortedKeys]))
    }
}
