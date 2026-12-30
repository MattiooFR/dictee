import Foundation
import Testing
@testable import DicteeCoeur

@Test("le choix du moteur survit au redémarrage, les anciennes configs gardent Whisper")
func persistanceModele() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    #expect(Configuration.charger(url).modele == .whisper)
    var config = Configuration()
    for modele in ModeleLocal.allCases {
        config.modele = modele
        try config.enregistrer(url)
        #expect(Configuration.charger(url).modele == modele)
    }
    try Data(#"{"modele":"inconnu"}"#.utf8).write(to: url)
    #expect(Configuration.charger(url).modele == .whisper)
}
