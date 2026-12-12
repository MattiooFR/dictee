import Foundation
import CommonCrypto
import CryptoKit

/// Sauvegarde explicite, locale, sans audio. La restauration produit toujours
/// un nouveau répertoire pour ne jamais remplacer un journal en cours d’usage.
public enum Sauvegarde {
    private static let noms = ["historique.jsonl", "config.json", "vocabulaire.txt"]
    private static let entete = Data("DICTEE-1\n".utf8)

    private static func cle(_ phrase: String, sel: Data) throws -> SymmetricKey {
        guard phrase.count >= 12 else { throw CocoaError(.validationMissingMandatoryProperty) }
        var octets = [UInt8](repeating: 0, count: 32)
        let n = octets.count
        let code = phrase.withCString { mot in
            sel.withUnsafeBytes { tampon in
                CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), mot, phrase.utf8.count,
                                     tampon.bindMemory(to: UInt8.self).baseAddress, sel.count,
                                     CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), 600_000, &octets, n)
            }
        }
        guard code == kCCSuccess else { throw CocoaError(.fileWriteUnknown) }
        return SymmetricKey(data: octets)
    }

    static func exporter(dossier: URL, vers cible: URL, phrase: String) throws {
        var fichiers: [String: Data] = [:]
        for nom in noms {
            let u = dossier.appendingPathComponent(nom)
            if FileManager.default.fileExists(atPath: u.path) {
                fichiers[nom] = try Data(contentsOf: u)
            }
        }
        guard !fichiers.isEmpty else { throw CocoaError(.fileNoSuchFile) }
        let sel = Data((0..<16).map { _ in UInt8.random(in: 0...255) })
        let donnees = try JSONEncoder().encode(fichiers)
        let boite = try AES.GCM.seal(donnees, using: cle(phrase, sel: sel), authenticating: entete)
        guard let resultat = boite.combined else { throw CocoaError(.fileWriteUnknown) }
        try (entete + sel + resultat).write(to: cible, options: .withoutOverwriting)
        try Fichiers.proteger(cible)
    }

    static func restaurer(_ sauvegarde: URL, vers cible: URL, phrase: String) throws {
        let fm = FileManager.default
        let contenu = try Data(contentsOf: sauvegarde)
        guard contenu.starts(with: entete), contenu.count > entete.count + 16 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let corps = contenu.dropFirst(entete.count)
        let boite = try AES.GCM.SealedBox(combined: corps.dropFirst(16))
        let clair = try AES.GCM.open(boite, using: cle(phrase, sel: Data(corps.prefix(16))), authenticating: entete)
        let fichiers = try JSONDecoder().decode([String: Data].self, from: clair)
        guard !fichiers.isEmpty, fichiers.keys.allSatisfy(noms.contains) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let temp = cible.deletingLastPathComponent().appendingPathComponent(".restauration-\(UUID())")
        try fm.createDirectory(at: temp, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: temp) }
        for (nom, donnees) in fichiers {
            try Fichiers.remplacer(temp.appendingPathComponent(nom), par: donnees)
        }
        try fm.moveItem(at: temp, to: cible)
    }

    public static func commande(_ arguments: [String]) throws {
        let export = arguments.first == "--sauvegarder"
        guard arguments.count == (export ? 2 : 3), isatty(STDIN_FILENO) == 1,
              let saisie = getpass("Phrase secrète (12 caractères minimum) : ")
        else { throw CocoaError(.fileReadUnknown) }
        let phrase = String(cString: saisie)
        let url = URL(fileURLWithPath: arguments[1])
        if export {
            guard let confirmation = getpass("Confirmation : "), String(cString: confirmation) == phrase else {
                throw CocoaError(.fileWriteUnknown)
            }
            try exporter(dossier: Fichiers.racine, vers: url, phrase: phrase)
        } else {
            try restaurer(url, vers: URL(fileURLWithPath: arguments[2]), phrase: phrase)
        }
    }
}
