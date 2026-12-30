import CryptoKit
import Darwin
import Foundation

/// Transcription de secours, dans l'application elle-même : ni Python, ni carte graphique,
/// ni gros fichier à relire. Sert quand le modèle choisi tarde sur un Mac saturé.
public final class SecoursTinyASR: @unchecked Sendable {
    enum Erreur: Error, Equatable { case fichierModifie(String), bibliotheque(String), modele(String), audio }

    /// Même bibliothèque que worker/moteur_tinyasr.py ; un test compare les deux empreintes.
    static let empreinte = "6b8fd4721fe9a7795af982f84a21a35f45e567e2abb8b2006daf59eef5eff448"
    private static let version: UInt32 = 10
    private static let faisceau: UInt32 = 4
    private static let tailleErreur = 512

    private typealias Version = @convention(c) () -> UInt32
    private typealias Charger = @convention(c) (UnsafePointer<UInt8>?, Int, UnsafePointer<UInt8>?, Int,
                                                UnsafeMutablePointer<CChar>?, Int) -> OpaquePointer?
    private typealias Fils = @convention(c) (OpaquePointer?, UInt32) -> Void
    private typealias Ouvrir = @convention(c) (OpaquePointer?, UnsafePointer<CChar>?, UInt32,
                                               UnsafeMutablePointer<CChar>?, Int) -> OpaquePointer?
    private typealias Pousser = @convention(c) (OpaquePointer?, UnsafePointer<Float>?, Int) -> Void
    private typealias Agir = @convention(c) (OpaquePointer?) -> Void
    private typealias Suivant = @convention(c) (OpaquePointer?) -> UnsafePointer<CChar>?

    private struct Moteur {
        let modeles: OpaquePointer
        let ouvrir: Ouvrir, pousser: Pousser, finir: Agir, suivant: Suivant, fermer: Agir
    }
    private struct Mot: Decodable { let text: String; let join: Bool? }

    private let bibliotheque: URL
    private let modele: URL
    private let empreintes: [String: String]
    private let verrou = NSLock()
    private var moteur: Moteur?

    /// `nil` si TinyASR n'est pas installé dans cette version : aucun secours, rien d'autre ne change.
    public convenience init?(racine: URL, environnement: [String: String] = ProcessInfo.processInfo.environment) {
        let worker = racine.appendingPathComponent("worker")
        guard let data = try? Data(contentsOf: worker.appendingPathComponent("modeles.json")),
              let tous = try? JSONSerialization.jsonObject(with: data) as? [String: [String: Any]],
              let m = tous["tinyasr"], let repo = m["repo"] as? String, let revision = m["revision"] as? String,
              let empreintes = m["sha256"] as? [String: String] else { return nil }
        let maison = FileManager.default.homeDirectoryForCurrentUser
        let cache = environnement["HF_HUB_CACHE"].map { URL(fileURLWithPath: $0) }
            ?? environnement["HF_HOME"].map { URL(fileURLWithPath: $0).appendingPathComponent("hub") }
            ?? maison.appendingPathComponent(".cache/huggingface/hub")
        let dossier = "models--" + repo.replacingOccurrences(of: "/", with: "--")
        self.init(bibliotheque: worker.appendingPathComponent("lib/libtinyasr.dylib"),
                  modele: cache.appendingPathComponent("\(dossier)/snapshots/\(revision)/models"),
                  empreintes: empreintes)
    }

    init(bibliotheque: URL, modele: URL, empreintes: [String: String]) {
        self.bibliotheque = bibliotheque; self.modele = modele; self.empreintes = empreintes
    }

    /// Charge le modèle s'il ne l'est pas. Il reste ensuite en mémoire pour l'appel suivant.
    public func preparer() throws { try verrou.withLock { _ = try charger() } }

    public func transcrire(_ wav: URL) throws -> String {
        try verrou.withLock {
            let m = try charger()
            let audio = try Self.echantillons(wav)
            var erreur = [CChar](repeating: 0, count: Self.tailleErreur)
            guard let fichier = m.ouvrir(m.modeles, "fr", Self.faisceau, &erreur, erreur.count) else {
                throw Erreur.modele(Self.texte(erreur))
            }
            defer { m.fermer(fichier) }
            audio.withUnsafeBufferPointer { m.pousser(fichier, $0.baseAddress, $0.count) }
            m.finir(fichier)
            var texte = ""
            while let morceau = m.suivant(fichier) {
                for mot in try JSONDecoder().decode([Mot].self, from: Data(String(cString: morceau).utf8)) {
                    texte += mot.join == true || texte.isEmpty ? mot.text : " " + mot.text
                }
            }
            return texte.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    private func charger() throws -> Moteur {
        if let moteur { return moteur }
        _ = try verifie(bibliotheque, Self.empreinte)
        let asr = try Self.decompresser(verifie(modele.appendingPathComponent("fr-de.tzf.gz"), empreintes["fr-de.tzf.gz"]))
        let vad = try Self.decompresser(verifie(modele.appendingPathComponent("silero_vad.onnx.gz"), empreintes["silero_vad.onnx.gz"]))
        guard let lib = dlopen(bibliotheque.path, RTLD_NOW | RTLD_LOCAL) else {
            throw Erreur.bibliotheque(dlerror().map { String(cString: $0) } ?? "chargement refusé")
        }
        func f<T>(_ nom: String, _: T.Type) throws -> T {
            guard let s = dlsym(lib, nom) else { throw Erreur.bibliotheque(nom) }
            return unsafeBitCast(s, to: T.self)
        }
        guard try f("tinyasr_version", Version.self)() == Self.version else { throw Erreur.bibliotheque("version") }
        let ouvrir = try f("tinyasr_file_new", Ouvrir.self), pousser = try f("tinyasr_file_push", Pousser.self)
        let finir = try f("tinyasr_file_finish", Agir.self), suivant = try f("tinyasr_file_next", Suivant.self)
        let fermer = try f("tinyasr_file_free", Agir.self), fils = try f("tinyasr_set_threads", Fils.self)
        let charger = try f("tinyasr_load", Charger.self)
        var erreur = [CChar](repeating: 0, count: Self.tailleErreur)
        let modeles = asr.withUnsafeBytes { a in vad.withUnsafeBytes { v in
            charger(a.bindMemory(to: UInt8.self).baseAddress, a.count,
                    v.bindMemory(to: UInt8.self).baseAddress, v.count, &erreur, erreur.count)
        } }
        guard let modeles else { throw Erreur.modele(Self.texte(erreur)) }
        fils(modeles, Self.coeursRapides())
        let m = Moteur(modeles: modeles, ouvrir: ouvrir, pousser: pousser, finir: finir, suivant: suivant, fermer: fermer)
        moteur = m
        return m
    }

    private func verifie(_ url: URL, _ attendue: String?) throws -> Data {
        let data = try Data(contentsOf: url)
        guard SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == attendue else {
            throw Erreur.fichierModifie(url.lastPathComponent)
        }
        return data
    }

    private static func texte(_ erreur: [CChar]) -> String {
        String(decoding: erreur.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    private static func coeursRapides() -> UInt32 {
        var n: Int32 = 0, taille = MemoryLayout<Int32>.size
        guard sysctlbyname("hw.perflevel0.physicalcpu", &n, &taille, nil, 0) == 0 else { return 1 }
        return UInt32(max(1, min(4, n)))
    }

    /// Foundation sait lire le contenu compressé, mais pas l'en-tête d'un fichier .gz.
    static func decompresser(_ gz: Data) throws -> Data {
        let o = [UInt8](gz.prefix(4096))
        guard gz.count > 18, o[0] == 0x1f, o[1] == 0x8b, o[2] == 8 else { throw Erreur.modele("fichier .gz") }
        var i = 10
        if o[3] & 4 != 0 { i += 2 + Int(o[10]) + Int(o[11]) << 8 }
        for drapeau in [UInt8(8), 16] where o[3] & drapeau != 0 {
            while i < o.count, o[i] != 0 { i += 1 }
            i += 1
        }
        if o[3] & 2 != 0 { i += 2 }
        guard i < min(o.count, gz.count - 8) else { throw Erreur.modele("fichier .gz") }
        let clair = try (gz.subdata(in: i..<(gz.count - 8)) as NSData).decompressed(using: .zlib) as Data
        let taille = gz.suffix(4).enumerated().reduce(0) { $0 | Int($1.element) << (8 * $1.offset) }
        guard clair.count & 0xffff_ffff == taille else { throw Erreur.modele("fichier .gz tronqué") }
        return clair
    }

    /// Le format est connu : c'est `AudioWAV.wav(_:)` qui l'écrit.
    static func echantillons(_ wav: URL) throws -> [Float] {
        let data = try Data(contentsOf: wav)
        guard data.count > 44, data.prefix(4) == Data("RIFF".utf8) else { throw Erreur.audio }
        return data.dropFirst(44).withUnsafeBytes { brut in
            (0..<brut.count / 2).map {
                Float(Int16(littleEndian: brut.loadUnaligned(fromByteOffset: $0 * 2, as: Int16.self))) / 32768
            }
        }
    }
}
