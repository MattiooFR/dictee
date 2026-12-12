import Foundation

/// Audio des dictées réussies, rangé sous l'identifiant de la dictée pour
/// pouvoir le réécouter ou l'envoyer depuis l'historique. Privé, conservé
/// `retention` secondes (7 jours par défaut).
public final class ArchiveAudio: Sendable {
    private let dossier: URL
    private let retention: TimeInterval
    private var fm: FileManager { .default }
    public init(dossier: URL = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(".config/dictee/audios"), retention: TimeInterval = 7 * 86400) {
        self.dossier = dossier.resolvingSymlinksInPath(); self.retention = retention
    }

    /// Déplace (sans copier) le WAV sous le nom `<id>.wav`.
    @discardableResult
    public func ranger(_ wav: URL, id: String) throws -> URL {
        try fm.createDirectory(at: dossier, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dossier.path)
        let cible = url(id)
        guard !fm.fileExists(atPath: cible.path) else { throw CocoaError(.fileWriteFileExists) }
        try fm.moveItem(at: wav, to: cible)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: cible.path)
        // Le déplacement garde la date de l'enregistrement : la rétention part du rangement.
        try fm.setAttributes([.modificationDate: Date()], ofItemAtPath: cible.path)
        return cible
    }

    public func fichier(_ id: String) -> URL? {
        let u = url(id)
        return fm.fileExists(atPath: u.path) ? u : nil
    }

    public func supprimer(_ id: String) throws {
        try supprimerExports(id)
        guard let u = fichier(id) else { return }
        try fm.removeItem(at: u)
    }

    private var exports: URL { dossier.appendingPathComponent("exports") }

    public func exporter(_ d: Dictee, maintenant: Date = Date()) throws -> URL {
        guard let source = fichier(d.id) else { throw CocoaError(.fileNoSuchFile) }
        let destination = exports.appendingPathComponent(url(d.id).deletingPathExtension().lastPathComponent)
        try Fichiers.dossier(exports)
        try Fichiers.dossier(destination)
        let f = DateFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.dateFormat = "d MMM HH'h'mm"
        let copie = destination.appendingPathComponent("Dictée \(f.string(from: d.date)).wav")
        try Fichiers.remplacer(copie, par: Data(contentsOf: source))
        try fm.setAttributes([.modificationDate: maintenant], ofItemAtPath: copie.path)
        return copie
    }

    private func supprimerExports(_ id: String) throws {
        let nom = url(id).deletingPathExtension().lastPathComponent
        guard !nom.isEmpty, nom != "." else { return }
        let dossier = exports.appendingPathComponent(nom)
        if fm.fileExists(atPath: dossier.path) { try fm.removeItem(at: dossier) }
    }

    public func nettoyer(maintenant: Date = Date()) throws {
        var erreur: Error?
        do {
            try Fichiers.nettoyer(Fichiers.lister(dossier).filter { $0.pathExtension == "wav" },
                                  avant: maintenant.addingTimeInterval(-retention))
        } catch { erreur = error }
        for enfant in try Fichiers.lister(exports) {
            do {
                let info = try enfant.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                guard info.isDirectory == true, info.isSymbolicLink != true else { continue }
                try Fichiers.nettoyer(Fichiers.lister(enfant), avant: maintenant.addingTimeInterval(-600))
                if try Fichiers.lister(enfant).isEmpty { try fm.removeItem(at: enfant) }
            } catch { erreur = error }
        }
        if let erreur { throw erreur }
    }

    /// L'identifiant vient de l'historique : on refuse tout ce qui pourrait sortir du dossier.
    private func url(_ id: String) -> URL {
        let sur = id.filter { $0.isLetter || $0.isNumber || $0 == "-" }
        return dossier.appendingPathComponent(sur + ".wav")
    }
}
