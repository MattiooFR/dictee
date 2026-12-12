import Foundation

public enum EtatPastille: Equatable, Sendable {
    case repos, ecoute, preparation, transcription, succes, annule
    case erreur(String)
}

public enum Evenement: Equatable, Sendable {
    case appui, gardeEcoulee, relachement, autreTouche, dureeMax
    case clicPastille, tripleAppui, reessayer
    case captureAnalysee(secondesParlees: Double)
    case comparaisonTerminee
    case texteRecu(String)
    case echec(String)
}

public enum Action: Equatable, Sendable {
    case preparerModele
    case demarrerCapture, armerGarde, armerDureeMax, desarmerMinuteries
    case abandonnerCapture, cloturerCapture, envoyerAuWorker
    case coller(String)
    case ouvrirHistorique
    case pastille(EtatPastille)
}

/// Décide quoi faire, ne fait rien. Aucun accès au clavier, au micro ni à
/// l'écran : c'est ce qui la rend testable en totalité.
public struct MachineEtats: Sendable {
    public enum Etat: Equatable, Sendable {
        case repos, capture(gardeFranchie: Bool), captureVerrouillee, transcription
    }

    public private(set) var etat: Etat = .repos
    public static let secondesParoleMinimum: Double = 0.4

    /// Après une interruption, un mot bref mérite aussi le passage au VAD.
    /// Le silence numérique reste exclu avant toute écriture.
    private var interrompue = false

    func doitTranscrire(_ secondes: Double) -> Bool {
        interrompue ? secondes > 0 : secondes >= Self.secondesParoleMinimum
    }

    public init() {}

    public mutating func recevoir(_ e: Evenement) -> [Action] {
        switch (etat, e) {
        case (.repos, .appui):
            interrompue = false
            // La capture démarre avant la garde : attendre ferait perdre le premier mot.
            etat = .capture(gardeFranchie: false)
            return [.demarrerCapture, .armerGarde, .armerDureeMax]

        case (.capture(gardeFranchie: false), .gardeEcoulee):
            etat = .capture(gardeFranchie: true)
            return [.preparerModele, .pastille(.ecoute)]

        case (.capture(gardeFranchie: false), .relachement):
            etat = .repos
            return [.desarmerMinuteries, .abandonnerCapture, .pastille(.annule)]

        case (.capture(gardeFranchie: false), .autreTouche):
            // C'était un raccourci ⌘ droite + touche : aucun retour visuel.
            etat = .repos
            return [.desarmerMinuteries, .abandonnerCapture, .pastille(.repos)]

        // Une fois la garde franchie, la phrase appartient à l’utilisateur.
        // Le raccourci passe aussi à macOS via le tap passif.
        case (.capture(gardeFranchie: true), .autreTouche),
             (.capture(gardeFranchie: true), .relachement),
             (.capture(gardeFranchie: _), .dureeMax):
            interrompue = e == .autreTouche
            etat = .transcription
            // Le rotor est posé AVANT la clôture : celle-ci produit l'événement
            // suivant, dont l'état d'affichage doit pouvoir recouvrir le rotor
            // et non l'inverse.
            return [.desarmerMinuteries, .pastille(.transcription), .cloturerCapture]

        // ── mode verrouillé : déclenché au clic, pas de touche à tenir ──
        case (.repos, .clicPastille):
            interrompue = false
            etat = .captureVerrouillee
            return [.demarrerCapture, .preparerModele, .armerDureeMax, .pastille(.ecoute)]

        case (.repos, .reessayer):
            etat = .transcription
            return [.pastille(.preparation), .envoyerAuWorker]

        case (.capture, .echec(let m)), (.captureVerrouillee, .echec(let m)):
            etat = .repos
            return [.desarmerMinuteries, .abandonnerCapture, .pastille(.erreur(m))]

        case (.repos, .tripleAppui):
            return [.ouvrirHistorique]

        // S'arrête sur l'APPUI de ⌘ droite, pas sur son relâchement : sinon
        // relâcher la touche qu'on vient d'enfoncer couperait aussitôt.
        case (.captureVerrouillee, .clicPastille),
             (.captureVerrouillee, .appui),
             (.captureVerrouillee, .dureeMax):
            etat = .transcription
            return [.desarmerMinuteries, .pastille(.transcription), .cloturerCapture]

        case (.transcription, .captureAnalysee(let sec)):
            // Whisper hallucine sur le silence : ne pas l'appeler est la seule parade.
            if !doitTranscrire(sec) { etat = .repos; return [.pastille(.annule)] }
            return [.envoyerAuWorker]

        case (.transcription, .comparaisonTerminee):
            etat = .repos
            return [.pastille(.succes)]

        case (.transcription, .texteRecu(let t)):
            etat = .repos
            let propre = t.trimmingCharacters(in: .whitespacesAndNewlines)
            return propre.isEmpty ? [.pastille(.annule)] : [.coller(propre), .pastille(.succes)]

        case (.transcription, .echec(let m)):
            etat = .repos
            return [.pastille(.erreur(m))]

        default:
            return []
        }
    }
}
