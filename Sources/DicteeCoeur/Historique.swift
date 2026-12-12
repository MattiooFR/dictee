import Foundation

public struct Dictee: Equatable, Codable, Identifiable, Sendable {
    public let id: String
    public let date: Date
    public let texte: String
    public let secondes: Double

    public init(id: String, date: Date, texte: String, secondes: Double) {
        self.id = id; self.date = date; self.texte = texte; self.secondes = secondes
    }
}

/// L’état et les opérations sur le JSONL sont confinés à une seule file.
/// Les appels synchrones restent disponibles pour les tests et la maintenance.
public final class Historique: @unchecked Sendable {
    private let fichier: URL
    private let file = DispatchQueue(label: "dictee.historique", qos: .userInitiated)
    private var lignes: [Dictee] = []
    private var index: [String] = []
    private var ids = Set<String>()
    private var charge = false
    private var journal: ((String) -> Void)?
    public var surJournal: ((String) -> Void)? {
        get { file.sync { journal } }
        set { file.sync { journal = newValue } }
    }
    public var entrees: [Dictee] { file.sync { lignes } }
    public init(fichier: URL) { self.fichier = fichier }

    public static func nouvelIdentifiant() -> String { UUID().uuidString.lowercased() }

    private static func encoder(_ d: Dictee) throws -> Data {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        var ligne = try e.encode(d)
        ligne.append(10)
        return ligne
    }

    private func publier(_ nouvelles: [Dictee]) {
        lignes = nouvelles
        index = lignes.map { Self.normaliser($0.texte) }
        ids = Set(lignes.map(\.id))
        charge = true
    }

    private func lire() throws {
        let contenu: Data
        do { contenu = try Data(contentsOf: fichier) }
        catch CocoaError.fileReadNoSuchFile { publier([]); return }
        try Fichiers.proteger(fichier)
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        var vues = Set<String>()
        var valides: [Dictee] = []
        var perdues = 0
        var doublons = false
        for ligne in contenu.split(separator: 10) {
            guard let d = try? dec.decode(Dictee.self, from: Data(ligne)) else {
                perdues += 1
                continue
            }
            if !vues.insert(d.id).inserted {
                // Le WAV d’un ancien doublon appartient au dernier enregistrement.
                if let i = valides.lastIndex(where: { $0.id == d.id }) {
                    let ancien = valides[i]
                    valides[i] = Dictee(id: Self.nouvelIdentifiant(), date: ancien.date, texte: ancien.texte, secondes: ancien.secondes)
                }
                doublons = true
            }
            valides.append(d)
        }
        if perdues > 0 { journal?("\(perdues) ligne(s) illisible(s) ignorée(s)") }
        // Séparer la fin interrompue de la prochaine écriture et conserver les octets
        // abîmés à part, sans dupliquer les textes valides.
        if let dernier = contenu.last, dernier != 10 {
            let fragment = contenu.suffix(from: contenu.lastIndex(of: 10).map { $0 + 1 } ?? 0)
            if (try? dec.decode(Dictee.self, from: Data(fragment))) == nil {
                try Fichiers.remplacer(fichier.appendingPathExtension("fragment"), par: Data(fragment))
            }
        }
        valides.reverse()
        valides.sort { $0.date > $1.date }
        if doublons || (contenu.last != nil && contenu.last != 10) { try reecrire(valides) }
        publier(valides)
    }

    public func charger() {
        file.sync {
            do { try lire() }
            catch { charge = false; journal?("lecture de l’historique impossible") }
        }
    }

    private func assurerLecture() throws {
        if !charge { try lire() }
    }

    @discardableResult
    public func ajouter(texte: String, secondes: Double, date: Date = Date(),
                        id: String = Historique.nouvelIdentifiant()) throws -> Dictee {
        try file.sync { try ajouterSurFile(texte, secondes, date, id) }
    }

    private func ajouterSurFile(_ texte: String, _ secondes: Double, _ date: Date, _ id: String) throws -> Dictee {
        try assurerLecture()
        guard !ids.contains(id) else { throw CocoaError(.fileWriteFileExists) }
        let d = Dictee(id: id, date: date, texte: texte, secondes: secondes)
        let ligne = try Self.encoder(d)
        try Fichiers.dossier(fichier.deletingLastPathComponent())
        let fd = open(fichier.path, O_WRONLY | O_APPEND | O_CREAT | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let h = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? h.close() }
        do { try h.write(contentsOf: ligne); try h.synchronize() }
        catch { charge = false; throw error }
        lignes.insert(d, at: 0)
        index.insert(Self.normaliser(texte), at: 0)
        ids.insert(id)
        return d
    }

    func enregistrer(_ texte: String, secondes: Double, audio: URL, archive: ArchiveAudio) throws {
        try file.sync {
            try assurerLecture()
            var id = Self.nouvelIdentifiant()
            while ids.contains(id) || archive.fichier(id) != nil { id = Self.nouvelIdentifiant() }
            _ = try ajouterSurFile(texte, secondes, Date(), id)
            try archive.ranger(audio, id: id)
        }
    }

    private func reecrire(_ nouvelles: [Dictee]) throws {
        var data = Data()
        for d in nouvelles.reversed() { data.append(try Self.encoder(d)) }
        try Fichiers.remplacer(fichier, par: data)
    }

    public func supprimer(id: String) throws {
        try file.sync {
            try assurerLecture()
            guard ids.contains(id) else { return }
            let restantes = lignes.filter { $0.id != id }
            try reecrire(restantes)
            publier(restantes)
        }
    }

    private func filtrer(_ requete: String) -> [Dictee] {
        let q = Self.normaliser(requete.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !q.isEmpty else { return lignes }
        var resultat: [Dictee] = []
        for i in index.indices where index[i].contains(q) { resultat.append(lignes[i]) }
        return resultat
    }

    public func rechercher(_ requete: String) -> [Dictee] { file.sync { filtrer(requete) } }

    func rechercher(_ requete: String, fin: @escaping @MainActor @Sendable (Result<[Dictee], Error>) -> Void) {
        file.async { [self] in
            let resultat = Result { try assurerLecture(); return filtrer(requete) }
            DispatchQueue.main.async { fin(resultat) }
        }
    }

    static func normaliser(_ s: String) -> String {
        s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "fr_FR"))
    }

    /// La liste d’identifiants permet de reprendre une suppression de WAV interrompue.
    /// Si le JSONL contient toujours l’entrée, aucune suppression audio n’est autorisée.
    private var effacements: URL { fichier.appendingPathExtension("effacements") }
    private func reprendre(_ archive: ArchiveAudio) throws {
        guard FileManager.default.fileExists(atPath: effacements.path) else { return }
        let lot = try JSONDecoder().decode([String].self, from: Data(contentsOf: effacements))
        for id in lot where !ids.contains(id) { try archive.supprimer(id) }
        try FileManager.default.removeItem(at: effacements)
    }

    func nettoyer(archive: ArchiveAudio, avant: Date? = nil, id: String? = nil, tout: Bool = false) throws {
        try file.sync {
            try assurerLecture()
            try reprendre(archive)
            let fragment = fichier.appendingPathExtension("fragment")
            if tout || id == nil {
                try Fichiers.nettoyer([fragment].filter { FileManager.default.fileExists(atPath: $0.path) },
                                      avant: tout ? .distantFuture : Date().addingTimeInterval(-86400))
            }
            guard tout || avant != nil || id != nil else { return }
            let lot = lignes.filter { d in tout || d.id == id || (avant.map { d.date < $0 } ?? false) }
            guard !lot.isEmpty else { return }
            let retraits = Set(lot.map(\.id))
            let restantes = lignes.filter { !retraits.contains($0.id) }
            try Fichiers.remplacer(effacements, par: JSONEncoder().encode(retraits))
            try reecrire(restantes)
            publier(restantes)
            try reprendre(archive)
        }
    }
}
