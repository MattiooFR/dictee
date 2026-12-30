import Foundation

public struct ResultatComparaison: Sendable {
    var exploitable: Bool { !texte.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    public let modele: ModeleLocal
    public let reponse: Transcripteur.Reponse?
    public let erreur: String?
    public var texte: String { reponse?.texte ?? "" }
}

/// Réutilise le protocole testé du transcripteur, ses délais et son mode hors ligne.
/// Les modèles sont chargés successivement ; le réglage persistant reste intact.
@MainActor
public final class Comparateur {
    private let transcripteur: Transcripteur
    public init(transcripteur: Transcripteur) { self.transcripteur = transcripteur }

    public func comparer(_ wav: URL, restaurer: ModeleLocal,
                         progression: @escaping (ModeleLocal) -> Void,
                         termine: @escaping ([ResultatComparaison]) -> Void) {
        transcripteur.finCapture()
        Task {
            var resultats: [ResultatComparaison] = []
            for modele in ModeleLocal.allCases {
                progression(modele)
                do {
                    try await transcripteur.basculer(modele)
                    let reponse = try await withCheckedThrowingContinuation { suite in
                        transcripteur.transcrire(wav, secours: false) { suite.resume(with: $0) }
                    }
                    resultats.append(.init(modele: modele, reponse: reponse, erreur: nil))
                } catch {
                    resultats.append(.init(modele: modele, reponse: nil, erreur: String(describing: error)))
                }
            }
            do { try await transcripteur.basculer(restaurer) }
            catch { transcripteur.surJournal?("Restauration du modèle impossible") }
            termine(resultats)
        }
    }
}
