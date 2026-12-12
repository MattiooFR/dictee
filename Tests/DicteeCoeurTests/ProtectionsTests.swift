import Testing
import Foundation
import AppKit
@testable import DicteeCoeur

private func temporaire() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try Fichiers.dossier(url)
    return url
}

@Test("une interruption à chaque octet préserve les autres dictées après deux relectures")
func interruptionJSONL() throws {
    let dir = try temporaire()
    defer { try? FileManager.default.removeItem(at: dir) }
    let f = dir.appendingPathComponent("test.jsonl")
    let h = Historique(fichier: f)
    try h.ajouter(texte: "avant", secondes: 1)
    let ligne = try Data(contentsOf: f)
    try h.ajouter(texte: "été ☀️", secondes: 1)
    let suite = try Data(contentsOf: f).dropFirst(ligne.count).dropLast()
    for offset in 0...suite.count {
        try (ligne + suite.prefix(offset)).write(to: f)
        let nouveau = Historique(fichier: f)
        try nouveau.ajouter(texte: "après", secondes: 2)
        for _ in 0..<2 {
            nouveau.charger()
            #expect(nouveau.entrees.count == (offset == suite.count ? 3 : 2))
            #expect(nouveau.rechercher("apres").count == 1)
            #expect(nouveau.rechercher("avant").count == 1)
        }
    }
}

@Test("une erreur de réécriture conserve la liste et le fichier")
func echecSuppression() throws {
    let dir = try temporaire()
    defer { try? FileManager.default.removeItem(at: dir) }
    let f = dir.appendingPathComponent("t")
    let h = Historique(fichier: f)
    let d = try h.ajouter(texte: "à garder", secondes: 1)
    let copie = dir.appendingPathComponent("copie")
    try FileManager.default.moveItem(at: f, to: copie)
    try Fichiers.dossier(f)
    #expect(throws: Error.self) { try h.supprimer(id: d.id) }
    #expect(h.entrees == [d])
    let reste = Historique(fichier: copie)
    reste.charger()
    #expect(reste.entrees.map(\.id) == [d.id])
}

@Test("les identifiants complets protègent aussi les anciennes entrées")
func collisionHistorique() throws {
    let dir = try temporaire()
    defer { try? FileManager.default.removeItem(at: dir) }
    let f = dir.appendingPathComponent("t")
    let h = Historique(fichier: f)
    #expect(UUID(uuidString: Historique.nouvelIdentifiant()) != nil)
    try h.ajouter(texte: "avant", secondes: 1, id: "aabbccdd")
    #expect(throws: Error.self) { try h.ajouter(texte: "nouveau", secondes: 2, id: "aabbccdd") }
    let original = try Data(contentsOf: f)
    try (original + original).write(to: f)
    h.charger()
    #expect(Set(h.entrees.map(\.id)).count == 2)
    try h.supprimer(id: "aabbccdd")
    h.charger()
    #expect(h.entrees.count == 1)
    let mode = try FileManager.default.attributesOfItem(atPath: f.path)[.posixPermissions] as? NSNumber
    #expect(mode?.intValue == 0o600)
}

@Test("les copies de partage expirent et sont supprimées avec l’entrée")
func effacementDesExports() throws {
    let dir = try temporaire()
    defer { try? FileManager.default.removeItem(at: dir) }
    let h = Historique(fichier: dir.appendingPathComponent("h"))
    let a = ArchiveAudio(dossier: dir.appendingPathComponent("a"))
    let file = AudioEnAttente(dossier: dir.appendingPathComponent("q"))
    try h.enregistrer("première", secondes: 1, audio: file.ajouter([1]), archive: a)
    let d = try #require(h.entrees.first)
    let copie = try a.exporter(d)
    try a.nettoyer(maintenant: Date().addingTimeInterval(601))
    #expect(!FileManager.default.fileExists(atPath: copie.path))
    #expect(a.fichier(d.id) != nil)
    let autre = try file.ajouter([0])
    #expect(throws: Error.self) { try a.ranger(autre, id: d.id) }
    #expect(FileManager.default.fileExists(atPath: autre.path))
    _ = try a.exporter(d)
    try h.nettoyer(archive: a, avant: Date().addingTimeInterval(1))
    #expect(h.entrees.isEmpty)
    #expect(a.fichier(d.id) == nil)
    #expect(!FileManager.default.fileExists(atPath: copie.path))
}

@Test("après interruption, reprendre uniquement les effacements déjà publiés")
func repriseEffacement() throws {
    let dir = try temporaire()
    defer { try? FileManager.default.removeItem(at: dir) }
    let f = dir.appendingPathComponent("h")
    let h = Historique(fichier: f)
    let a = ArchiveAudio(dossier: dir.appendingPathComponent("a"))
    let file = AudioEnAttente(dossier: dir.appendingPathComponent("q"))
    try h.ajouter(texte: "encore là", secondes: 1, id: "garder")
    for id in ["garder", "retirer"] { try a.ranger(file.ajouter([0]), id: id) }
    let marqueur = f.appendingPathExtension("effacements")
    try JSONEncoder().encode(["garder", "retirer"]).write(to: marqueur)
    try Historique(fichier: f).nettoyer(archive: a)
    #expect(a.fichier("garder") != nil)
    #expect(a.fichier("retirer") == nil)
    #expect(!FileManager.default.fileExists(atPath: marqueur.path))
}

@Test("lecture, recherche et ajouts concurrents préservent toutes les entrées")
func accesConcurrents() async throws {
    let dir = try temporaire()
    defer { try? FileManager.default.removeItem(at: dir) }
    let h = Historique(fichier: dir.appendingPathComponent("h"))
    try await withThrowingTaskGroup(of: Void.self) { groupe in
        for i in 0..<32 {
            groupe.addTask {
                if i % 4 == 0 { h.charger() }
                try h.ajouter(texte: "élément \(i)", secondes: 1)
                _ = h.rechercher("element")
            }
        }
        try await groupe.waitForAll()
    }
    h.charger()
    #expect(h.rechercher("ELEMENT").count == 32)
}

@Test("le collage ne passe que si la cible et le presse-papier restent identiques")
@MainActor func gardeCollage() {
    for scenario in ["ok", "app", "champ", "copieAvant", "copieApres", "refus", "interruption"] {
        var controle = 0, revision = scenario == "copieAvant" ? 3 : 2, envois = 0
        let ok = Collage.envoyer(revision: 2, cibleValide: {
            controle += 1
            return !["app", "champ"].contains(scenario) && !(scenario == "interruption" && controle == 2)
        }, compteur: { revision }, ecrire: {
            revision = scenario == "copieApres" ? 4 : 3
            return scenario == "refus" ? nil : 3
        }, frapper: { envois += 1; return true })
        #expect(ok == (scenario == "ok"))
        #expect(envois == (ok ? 1 : 0))
    }
}

@Test("les raccourcis et arrêts verrouillés ne comptent pas comme des appuis brefs")
@MainActor func raccourcisExclus() {
    var gestes = GestesCommande()
    for i in 0..<3 {
        _ = gestes.recevoir(.appui, repos: true, maintenant: Double(i))
        #expect(gestes.gardeFranchie(a: Double(i) + 0.249) == false)
        #expect(gestes.gardeFranchie(a: Double(i) + 0.250))
        _ = gestes.recevoir(.autreTouche, repos: false)
        #expect(gestes.recevoir(.relachement, repos: true, maintenant: Double(i) + 0.1) == false)
    }
    for i in 0...2 {
        let t = 3 + Double(i) * 0.2
        _ = gestes.recevoir(.appui, repos: true, maintenant: t)
        #expect(gestes.recevoir(.relachement, repos: false, maintenant: t + 0.05) == (i == 2))
    }
}

@Test("les trois réponses vides ou en erreur ne sont pas exploitables")
func comparaisonSansParole() {
    let vides = ModeleLocal.allCases.map {
        ResultatComparaison(modele: $0, reponse: .init(texte: " \n", secondes: 0, memoireMio: nil, demarrageSecondes: nil), erreur: nil)
    }
    #expect(!vides.contains(where: { $0.exploitable }))
    #expect(!ResultatComparaison(modele: .cohere, reponse: nil, erreur: "erreur").exploitable)
}

@Test("bouton accessible, infobulle et survol rétablis après les états terminaux")
@MainActor func pastilleAccessible() async throws {
    _ = NSApplication.shared
    let p = Pastille(visible: false)
    var clic = false
    p.surClic = { clic = true }
    #expect(p.vue.isAccessibilityElement())
    #expect(p.vue.accessibilityRole() == .button)
    #expect(p.vue.accessibilityPerformPress() && clic)
    for etat: EtatPastille in [.succes, .annule, .erreur("échec")] {
        p.afficher(etat)
        try await Task.sleep(for: .milliseconds(etat == .erreur("échec") ? 2700 : 550))
        p.vue.surEntree?()
        #expect(p.vue.toolTip == "Dictée — cliquer pour enregistrer")
        #expect(p.vue.window?.frame.width == 20)
        p.vue.surSortie?()
    }
}

@Test("journal borné et privé")
func rotationJournal() throws {
    let dir = try temporaire()
    defer { try? FileManager.default.removeItem(at: dir) }
    let j = Journal(url: dir.appendingPathComponent("log"), limite: 32)
    for _ in 0..<50 { try j.ecrire("essai") }
    let fichiers = try Fichiers.lister(dir)
    #expect(fichiers.count == 2)
    for u in fichiers {
        #expect(try Data(contentsOf: u).count <= 32)
        let mode = try FileManager.default.attributesOfItem(atPath: u.path)[.posixPermissions] as? NSNumber
        #expect(mode?.intValue == 0o600)
    }
}

@Test("sauvegarde authentifiée sans audio, refus de l’écrasement et des archives altérées")
func sauvegardeLocale() throws {
    let dir = try temporaire()
    defer { try? FileManager.default.removeItem(at: dir) }
    let f = dir.appendingPathComponent("sauvegarde")
    let cible = dir.appendingPathComponent("restauree")
    let mot = "exemple entièrement fictif"
    let h = Historique(fichier: dir.appendingPathComponent("historique.jsonl"))
    try h.ajouter(texte: "réunion de démonstration", secondes: 2)
    try Configuration().enregistrer(dir.appendingPathComponent("config.json"))
    try Data("lexique".utf8).write(to: dir.appendingPathComponent("vocabulaire.txt"))
    try Data([0]).write(to: dir.appendingPathComponent("exclu.wav"))
    try Sauvegarde.exporter(dossier: dir, vers: f, phrase: mot)
    try Sauvegarde.restaurer(f, vers: cible, phrase: mot)
    #expect(try Fichiers.lister(cible).count == 3)
    for nom in ["config.json", "historique.jsonl", "vocabulaire.txt"] {
        #expect(try Data(contentsOf: dir.appendingPathComponent(nom)) == Data(contentsOf: cible.appendingPathComponent(nom)))
    }
    #expect(throws: Error.self) { try Sauvegarde.restaurer(f, vers: cible, phrase: mot) }
    let autre = dir.appendingPathComponent("autre")
    #expect(throws: Error.self) { try Sauvegarde.restaurer(f, vers: autre, phrase: "mauvaise phrase") }
    try Data(contentsOf: f).dropLast().write(to: f)
    #expect(throws: Error.self) { try Sauvegarde.restaurer(f, vers: autre, phrase: mot) }
    #expect(!FileManager.default.fileExists(atPath: autre.path))
}
