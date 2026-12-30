import Foundation
import Testing
@testable import DicteeCoeur

private let ici = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
private let depot = ici.deletingLastPathComponent().deletingLastPathComponent()

private func avecSecours(_ mode: String, delai: TimeInterval = 30, apres: TimeInterval = 0.1,
                         _ secours: @escaping @Sendable (URL) throws -> String = { "secours " + $0.lastPathComponent })
    -> Transcripteur {
    Transcripteur(executable: URL(fileURLWithPath: "/usr/bin/python3"),
                  arguments: [ici.appendingPathComponent("Fixtures/faux-worker.py").path, mode],
                  delai: delai, delaiSecours: apres, secours: secours)
}

private func demander(_ t: Transcripteur, _ nom: String, secours: Bool = true)
    async -> Result<Transcripteur.Reponse, ErreurTranscription> {
    await withCheckedContinuation { c in
        t.transcrire(URL(fileURLWithPath: "/tmp/\(nom)"), secours: secours) { c.resume(returning: $0) }
    }
}

@Test("un modèle long à charger laisse le secours répondre, puis reprend la main")
func secoursPendantLeChargement() async throws {
    let t = avecSecours("demarrage_lent"); defer { t.arreter() }
    #expect(try await demander(t, "a.wav").get().texte == "secours a.wav")
    let pid = t.identifiantProcessus
    #expect(pid != nil) // le chargement continue, il n'est pas repris de zéro
    while !t.pret { try await Task.sleep(for: .milliseconds(20)) }
    #expect(t.identifiantProcessus == pid)
    let suite = avecSecours("ok", apres: 5); defer { suite.arreter() }
    #expect(try await demander(suite, "b.wav").get().texte == "bonjour b.wav")
}

@Test("le modèle choisi garde la main quand il répond à temps")
func secoursInutile() async throws {
    let t = avecSecours("ok", apres: 5) { _ in Issue.record("secours appelé"); return "secours" }
    defer { t.arreter() }
    #expect(try await demander(t, "a.wav").get().texte == "bonjour a.wav")
}

@Test("une réponse trop lente est remplacée, et sa version tardive est ignorée")
func secoursPendantLaTranscription() async throws {
    let t = avecSecours("reponse_lente"); try t.demarrer(); defer { t.arreter() }
    while !t.pret { try await Task.sleep(for: .milliseconds(20)) }
    #expect(try await demander(t, "lent.wav").get().texte == "secours lent.wav")
    let pid = t.identifiantProcessus
    #expect(try await demander(t, "rapide.wav", secours: false).get().texte == "bonjour rapide.wav")
    #expect(t.identifiantProcessus == pid)
}

@Test("une panne du modèle choisi passe par le secours", arguments: ["meurt", "erreur", "lent"])
func secoursApresPanne(mode: String) async throws {
    let t = avecSecours(mode, delai: 0.3, apres: 20); defer { t.arreter() }
    #expect(try await demander(t, "a.wav").get().texte == "secours a.wav")
}

@Test("si le secours échoue aussi, l'erreur du modèle choisi est rendue", arguments: [0.0, 20.0])
func secoursVain(apres: TimeInterval) async throws {
    let t = avecSecours("erreur", apres: apres) { _ in throw CocoaError(.fileNoSuchFile) }
    defer { t.arreter() }
    guard case .failure(let e) = await demander(t, "a.wav") else { Issue.record("échec attendu"); return }
    #expect(e == .worker("micro cassé"))
}

@Test("la comparaison des modèles n'utilise jamais le secours")
func comparaisonSansSecours() async throws {
    let t = avecSecours("erreur", apres: 0); defer { t.arreter() }
    guard case .failure(let e) = await demander(t, "a.wav", secours: false) else { Issue.record("échec attendu"); return }
    #expect(e == .worker("micro cassé"))
}

@Test("un Mac est chargé au-delà d'une fois et demie ses cœurs")
func seuilDeCharge() {
    #expect(Transcripteur.macCharge(93, coeurs: 18))
    #expect(!Transcripteur.macCharge(12, coeurs: 18))
}

@Test("le secours et le worker contrôlent la même bibliothèque")
func memeEmpreinte() throws {
    let python = try String(contentsOf: depot.appendingPathComponent("worker/moteur_tinyasr.py"), encoding: .utf8)
    #expect(python.contains("EMPREINTE = '\(SecoursTinyASR.empreinte)'"))
}

@Test("un fichier .gz se relit, un fichier abîmé est refusé")
func decompression() throws {
    // « bonjour » compressé par gzip, avec un nom de fichier dans l'en-tête.
    let gz = Data(base64Encoded: "H4sICAAAAAAC/2EudHh0AEvKz8vKLy0CAMjwtqUHAAAA")!
    #expect(try SecoursTinyASR.decompresser(gz) == Data("bonjour".utf8))
    #expect(throws: (any Error).self) { try SecoursTinyASR.decompresser(gz.dropLast(4)) }
    #expect(throws: (any Error).self) { try SecoursTinyASR.decompresser(Data("texte".utf8)) }
}

@Test("sans TinyASR installé, il n'y a pas de secours")
func secoursAbsent() { #expect(SecoursTinyASR(racine: ici) == nil) }
