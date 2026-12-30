import AppKit
import Foundation

/// Seul endroit qui traduit une `Action` en effet réel.
/// La machine à états décide, le coordinateur exécute.
@MainActor
public final class Coordinateur: NSObject, NSMenuDelegate {
    public static let gardeAppui: TimeInterval = 0.25
    public static let dureeMaximale: TimeInterval = 180
    public static let delaiWorker: TimeInterval = 30
    public static let fenetreTripleAppui: TimeInterval = 0.9
    public static let appuisPourHistorique = 3

    private var aCopier: String?
    private var expirationCopie: DispatchWorkItem?
    private var collageDiffere = false
    private var demarrage: String?
    private var nouvelleTentative: DispatchWorkItem?
    private var changement = false
    private var prive = false
    private let temporaires: AudioEnAttente
    private let racine: URL
    private var modeComparaison = false
    private let fenetreComparaison = FenetreComparaison()
    private lazy var comparateur = Comparateur(transcripteur: transcripteur)
    private var machine = MachineEtats()
    private let micro = Micro()
    private let pastille: Pastille
    private let transcripteur: Transcripteur
    private var declencheur: Declencheur?

    private var gardeEnCours: DispatchWorkItem?
    private var dureeMaxEnCours: DispatchWorkItem?
    private var wavCourant: URL?
    private var configuration: Configuration
    private let audios: AudioEnAttente
    private let archive: ArchiveAudio
    private let fileAudio = DispatchQueue(label: "dictee.audio.fichiers", qos: .userInitiated)
    private var barre: NSStatusItem?
    private var nettoyage: Timer?
    private var relachementDepuis: TimeInterval?


    private let historique: Historique
    private lazy var fenetreHistorique: FenetreHistorique = {
        let f = FenetreHistorique(historique: historique, archive: archive)
        f.surSuppression = { [weak self] in self?.aCopier = nil }
        f.surRecoller = { [weak self] texte, app in
            Reactivation.collerDans(app, texte: texte) { [weak self] ok in
                if !ok { self?.proposerCopie(texte) }
            }
        }
        return f
    }()

    public convenience init(racine: URL) {
        self.init(racine: racine, donnees: Fichiers.racine, afficherPastille: true)
    }

    init(racine: URL, donnees: URL, afficherPastille: Bool) {
        audios = AudioEnAttente(dossier: donnees.appendingPathComponent("a-reessayer"))
        archive = ArchiveAudio(dossier: donnees.appendingPathComponent("audios"))
        temporaires = AudioEnAttente(dossier: donnees.appendingPathComponent("session"), retention: 900)
        pastille = Pastille(visible: afficherPastille)
        self.racine = racine
        let config = Configuration.charger(donnees.appendingPathComponent("config.json"))
        configuration = config
        let tiny = SecoursTinyASR(racine: racine)
        var preparerSecours: (@Sendable () -> Void)?
        var secours: (@Sendable (URL) throws -> String)?
        if let tiny {
            preparerSecours = { do { try tiny.preparer() } catch { NSLog("Secours TinyASR indisponible") } }
            secours = { try tiny.transcrire($0) }
        }
        transcripteur = Transcripteur(
            executable: racine.appendingPathComponent(".venv/bin/python"),
            arguments: [racine.appendingPathComponent("worker/transcribe.py").path],
            delai: Coordinateur.delaiWorker,
            // Le secours a déjà rendu le texte : laisser le modèle finir de se charger plutôt
            // que de l'arrêter presque prêt et de tout reprendre à la dictée suivante.
            delaiPreparation: secours == nil ? 120 : 300,
            inactivite: config.toujoursPret ? 0 : config.inactiviteSecondes,
            purgeApres: config.purgeSecondes, cacheMo: config.cacheMo, modele: config.modele,
            preparerSecours: preparerSecours, secours: secours)
        historique = Historique(fichier: donnees.appendingPathComponent("historique.jsonl"))
        super.init()
    }

    /// Ne sort jamais sur une autorisation manquante : la pastille reste rouge
    /// et l'app démarre d'elle-même dès que l'utilisateur accorde. Sortir
    /// mettrait le LaunchAgent en boucle de relance.
    public func demarrer() {
        guard barre == nil else { return }
        installerMenu()
        historique.surJournal = { journaliser($0) }
        do {
            try Fichiers.dossier(Fichiers.racine)
            for nom in ["config.json", "vocabulaire.txt", "historique.jsonl"] {
                let fichier = Fichiers.racine.appendingPathComponent(nom)
                if FileManager.default.fileExists(atPath: fichier.path) { try Fichiers.proteger(fichier) }
            }
        } catch { journaliser("Protection des données locales incomplète") }
        fileAudio.async { [temporaires] in
            try? temporaires.nettoyer(maintenant: .distantFuture)
        }
        nettoyerAudio()
        nettoyage = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.nettoyerAudio() }
        }
        attendreLesAutorisations()
    }

    private var autorisationsDemandees = false

    private func autorisationManquante() -> String? {
        if !Declencheur.autorisationAccordee() { return "surveillance des entrées" }
        if !Declencheur.accessibiliteAccordee() { return "accessibilité" }
        // Le micro est attendu au démarrage, pas au milieu d'une dictée : une
        // boîte de dialogue pendant un push-to-talk ferait perdre la phrase.
        if !Micro.autorisationAccordee() { return "micro" }
        return nil
    }

    @objc private func attendreLesAutorisations() {
        nouvelleTentative?.cancel()
        guard declencheur == nil else { return }
        guard let quoi = autorisationManquante() else {
            if !FileManager.default.isExecutableFile(atPath: racine.appendingPathComponent(".venv/bin/python").path) {
                demarrage = "Python introuvable · vérifiez l’installation"
            } else {
                do { try demarrerVraiment(); demarrage = nil }
                catch is ErreurDeclencheur { demarrage = "Écoute clavier indisponible · vérifiez les autorisations" }
                catch { demarrage = "Démarrage impossible · vérifiez l’installation" }
            }
            if let demarrage { pastille.afficher(.erreur(demarrage), persistant: true) }
            return
        }

        if !autorisationsDemandees {
            autorisationsDemandees = true
            Declencheur.demanderAutorisation()
            Declencheur.demanderAccessibilite()
            Micro.demanderAutorisation()
            journaliser("⚠️ autorisation manquante : \(quoi)")
            journaliser("   Réglages → Confidentialité et sécurité → ajouter Dictee.app")
            journaliser("   j'attends ; la dictée démarrera toute seule dès que ce sera accordé")
        }
        demarrage = "Réglages → Confidentialité et sécurité → " + quoi
        pastille.afficher(.erreur(quoi), persistant: true)
        nouvelleTentative = planifier(2) { [weak self] in
            self?.attendreLesAutorisations()
        }
    }

    private func demarrerVraiment() throws {
        pastille.afficher(.repos)
        micro.preparer()
        micro.surNiveau = { [weak self] db in self?.pastille.niveau(db) }
        transcripteur.surJournal = { journaliser($0) }
        transcripteur.surPreparation = { [weak self] preparation in
            guard let self, machine.etat == .transcription else { return }
            pastille.afficher(preparation ? .preparation : .transcription)
        }
        if configuration.toujoursPret { try transcripteur.demarrer() }

        let d = Declencheur { [weak self] signal, instant in
            guard let self else { return }
            guard !changement else { return }
            // Un démarrage audio lent peut retarder le minuteur. L’horodatage
            // physique évite de jeter une phrase si la frappe est déjà en file.
            if machine.etat == .capture(gardeFranchie: false), gestes.gardeFranchie(a: instant) {
                appliquer(machine.recevoir(.gardeEcoulee))
            }
            let ouvrir = gestes.recevoir(signal, repos: machine.etat == .repos, maintenant: instant)
            switch signal {
            case .appui: appliquer(machine.recevoir(.appui))
            case .relachement: appliquer(machine.recevoir(.relachement))
            case .autreTouche: appliquer(machine.recevoir(.autreTouche))
            }
            if ouvrir { injecter(.tripleAppui) }
        }
        try d.demarrer()
        declencheur = d

        pastille.surClic = { [weak self] in
            guard let self else { return }
            basculerCapture()
        }
        journaliser("Dictée \(Version.courante) — maintiens ⌘ droite pour dicter")
    }

    private func appliquer(_ actions: [Action]) {
        for a in actions { executer(a) }
    }

    // ── comptage des appuis brefs ─────────────────────────────────────────

    private var gestes = GestesCommande()

    /// Réinjecte un événement produit par une action, **après** la fin du lot
    /// en cours. Le faire en direct traiterait le nouvel état au milieu du
    /// précédent : les actions restantes l'écraseraient (le rotor de
    /// transcription recouvrait l'annulation, et ne partait plus jamais).
    private func injecter(_ e: Evenement) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            appliquer(machine.recevoir(e))
        }
    }

    private func executer(_ action: Action) {
        switch action {
        case .preparerModele:
            if !modeComparaison { transcripteur.preparer() }

        case .demarrerCapture:
            collageDiffere = false
            pastille.repositionner()
            do {
                try micro.demarrer()
                journaliser("capture micro démarrée")
            }
            catch {
                journaliser("micro indisponible : \(error)")
                injecter(.echec("micro indisponible"))
            }

        case .armerGarde:
            gardeEnCours = planifier(Coordinateur.gardeAppui) { [weak self] in
                guard let self else { return }
                appliquer(machine.recevoir(.gardeEcoulee))
            }

        case .armerDureeMax:
            dureeMaxEnCours = planifier(Coordinateur.dureeMaximale) { [weak self] in
                guard let self else { return }
                journaliser("coupure de sécurité à \(Int(Coordinateur.dureeMaximale)) s")
                appliquer(machine.recevoir(.dureeMax))
            }

        case .desarmerMinuteries:
            gardeEnCours?.cancel(); gardeEnCours = nil
            dureeMaxEnCours?.cancel(); dureeMaxEnCours = nil

        case .abandonnerCapture:
            let abandonnes = micro.arreter()
            journaliser("capture abandonnée : \(abandonnes.count) échantillons")
            transcripteur.finCapture()

        case .cloturerCapture:
            relachementDepuis = ProcessInfo.processInfo.systemUptime
            let echantillons = micro.arreter()
            let audios = prive ? temporaires : self.audios
            // Analyse et sérialisation hors de la file UI. La machine reste en
            // transcription et refuse une seconde capture pendant cette étape.
            fileAudio.async { [weak self] in
                let parlees = AudioWAV.secondesParlees(echantillons)
                let pic = echantillons.reduce(Float(0)) { max($0, abs($1)) }
                let db = pic > 0 ? 20 * log10(pic) : -120
                journaliser(String(format: "capture terminée : %d échantillons, %.3f s, pic %.1f dBFS, %.3f s au-dessus du seuil",
                                   echantillons.count, Double(echantillons.count) / 16000, db, parlees))
                do {
                    let wav = parlees >= MachineEtats.secondesParoleMinimum
                        ? try audios.ajouter(echantillons) : nil
                    DispatchQueue.main.async { [weak self] in
                        guard let self else { return }
                        wavCourant = wav
                        if wav == nil { transcripteur.finCapture() }
                        injecter(.captureAnalysee(secondesParlees: parlees))
                    }
                } catch {
                    DispatchQueue.main.async { [weak self] in
                        guard let self else { return }
                        transcripteur.finCapture()
                        journaliser("écriture WAV impossible : \(error)")
                        injecter(.echec("écriture WAV impossible"))
                    }
                }
            }

        case .envoyerAuWorker:
            guard let wav = wavCourant else {
                injecter(.echec("aucun audio à transcrire")); return
            }
            if modeComparaison { comparerAudio(wav); return }
            transcripteur.transcrire(wav) { [weak self] resultat in
                guard let self else { return }
                wavCourant = nil
                switch resultat {
                case .success(let r):
                    let texte = r.texte.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !texte.isEmpty else {
                        conserverOuEffacer(wav, motif: "Aucun texte reconnu")
                        return
                    }
                    if prive { effacerTemporaire(wav) }
                    else { enregistrer(texte, secondes: r.secondes, audio: wav) }
                    appliquer(machine.recevoir(.texteRecu(texte)))
                case .failure(let e):
                    conserverOuEffacer(wav, motif: message(e))
                }
            }
            transcripteur.finCapture()

        case .ouvrirHistorique:
            fenetreHistorique.ouvrir()

        case .coller(let texte):
            if Collage.coller(texte) {
                aCopier = nil
                if let debut = relachementDepuis {
                    journaliser(String(format: "latence relâchement → collage envoyé : %.3f s",
                                       ProcessInfo.processInfo.systemUptime - debut))
                }
            } else { proposerCopie(texte) }
            relachementDepuis = nil

        case .pastille(let etat):
            if etat == .succes && collageDiffere { return }
            pastille.afficher(etat)
        }
    }

    private func enregistrer(_ texte: String, secondes: Double, audio: URL) {
        fileAudio.async { [historique, archive, weak self] in
            do {
                try historique.enregistrer(texte, secondes: secondes, audio: audio, archive: archive)
                DispatchQueue.main.async { self?.fenetreHistorique.rafraichir() }
            } catch {
                journaliser("Historique incomplet. Vérifiez la file de reprise.")
                DispatchQueue.main.async {
                    self?.pastille.afficher(.erreur("Historique incomplet · vérifiez la file de reprise"))
                }
            }
        }
    }

    private func conserverOuEffacer(_ wav: URL, motif: String) {
        if prive { effacerTemporaire(wav) }
        journaliser(prive ? "Transcription privée sans résultat" : "Transcription sans résultat · audio à réessayer")
        relachementDepuis = nil
        let suite = prive ? " · session privée" : " · menu micro pour réessayer"
        appliquer(machine.recevoir(.echec(motif + suite)))
    }

    private func effacerTemporaire(_ wav: URL) {
        do { try temporaires.supprimer(wav) }
        catch { journaliser("Suppression du WAV temporaire à reprendre") }
    }

    private func proposerCopie(_ texte: String) {
        collageDiffere = true
        aCopier = texte
        expirationCopie?.cancel()
        expirationCopie = planifier(300) { [weak self] in self?.aCopier = nil }
        pastille.afficher(.erreur("Collage suspendu · menu micro → Copier la dernière dictée"))
    }

    @objc private func copierDerniere() {
        guard let aCopier else { return }
        NSPasteboard.general.clearContents()
        if NSPasteboard.general.setString(aCopier, forType: .string) {
            self.aCopier = nil
            pastille.afficher(.succes)
        }
    }

    @objc private func basculerCapture() {
        guard !changement, declencheur != nil else { return }
        appliquer(machine.recevoir(.clicPastille))
    }

    @objc private func sessionPrivee() {
        guard machine.etat == .repos else { return }
        prive.toggle()
        aCopier = nil
        if prive {
            modeComparaison = false
            fenetreHistorique.fermer()
        }
    }

    @objc private func effacerHistorique() {
        guard machine.etat == .repos else { return }
        let alerte = NSAlert()
        alerte.messageText = "Effacer toutes les dictées de l’historique et leurs audios ?"
        alerte.informativeText = "Les enregistrements à réessayer restent disponibles. Cette action est irréversible."
        alerte.addButton(withTitle: "Annuler")
        alerte.addButton(withTitle: "Effacer")
        guard alerte.runModal() == .alertSecondButtonReturn, machine.etat == .repos else { return }
        aCopier = nil
        fenetreHistorique.fermer()
        fileAudio.async { [historique, archive, weak self] in
            do { try historique.nettoyer(archive: archive, tout: true) }
            catch {
                DispatchQueue.main.async { self?.pastille.afficher(.erreur("Effacement incomplet · réessayez")) }
            }
        }
    }

    private func installerMenu() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = NSImage(systemSymbolName: "mic", accessibilityDescription: "Dictée")
        item.button?.toolTip = "Dictée — réglages et dictées à réessayer"
        let menu = NSMenu(); menu.delegate = self; menu.autoenablesItems = false
        item.menu = menu; barre = item
    }

    public func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        @discardableResult func ajouter(_ titre: String, _ action: Selector? = nil) -> NSMenuItem {
            let item = NSMenuItem(title: titre, action: action, keyEquivalent: "")
            item.target = self; menu.addItem(item); return item
        }
        if let demarrage {
            ajouter(demarrage).isEnabled = false
            ajouter("Réessayer le démarrage", #selector(attendreLesAutorisations))
            menu.addItem(.separator())
        }
        if aCopier != nil { ajouter("Copier la dernière dictée (5 min)", #selector(copierDerniere)) }
        let verrou = machine.etat == .captureVerrouillee
        ajouter(verrou ? "Arrêter et transcrire" : "Démarrer une dictée", #selector(basculerCapture))
            .isEnabled = declencheur != nil && !changement && (verrou || machine.etat == .repos)
        let session = ajouter("Session privée · sans historique ni reprise", #selector(sessionPrivee))
        session.state = prive ? .on : .off
        session.isEnabled = machine.etat == .repos && !changement
        if changement { ajouter("Changement de modèle en cours…").isEnabled = false; return }
        let statut = machine.etat == .transcription ? "Transcription en cours"
            : (transcripteur.pret ? "Modèle prêt" : "Modèle en veille ou en préparation")
        ajouter(statut).isEnabled = false
        let modeles = ajouter("Modèle local : \(configuration.modele.titre)")
        let choix = NSMenu(); choix.autoenablesItems = false
        for modele in ModeleLocal.allCases {
            let entree = NSMenuItem(title: modele.titre, action: #selector(changerModele(_:)), keyEquivalent: "")
            entree.target = self; entree.representedObject = modele.rawValue
            entree.state = configuration.modele == modele ? .on : .off
            entree.isEnabled = machine.etat == .repos
            choix.addItem(entree)
        }
        modeles.submenu = choix
        modeles.isEnabled = machine.etat == .repos
        if configuration.modele != .whisper {
            ajouter("Vocabulaire personnalisé : disponible avec Whisper").isEnabled = false
        }
        menu.addItem(.separator())
        let comparaison = ajouter(ModeleLocal.titreComparaison, #selector(changerComparaison))
        comparaison.state = modeComparaison ? .on : .off
        comparaison.isEnabled = machine.etat == .repos && !prive
        if modeComparaison {
            ajouter("Comparaison sans collage automatique").isEnabled = false
            ajouter("Revenir à la dictée", #selector(changerComparaison)).isEnabled = machine.etat == .repos
        }
        let derniers = ajouter("Voir la dernière comparaison", #selector(ouvrirComparaison))
        derniers.isEnabled = fenetreComparaison.disponible
        menu.addItem(.separator())
        let mode = ajouter("Toujours garder le modèle prêt", #selector(changerMode))
        mode.state = configuration.toujoursPret ? .on : .off
        mode.isEnabled = machine.etat == .repos
        ajouter("Mode équilibré : veille après \(Int(configuration.inactiviteSecondes / 60)) min").isEnabled = false
        menu.addItem(.separator())
        let fichiers = audios.fichiers
        let action = modeComparaison ? "Réessayer en comparaison, sans collage" : "Réessayer une dictée"
        let titre = fichiers.isEmpty ? "Aucune dictée à réessayer" : "\(action) (\(fichiers.count))"
        let parent = ajouter(titre)
        parent.isEnabled = !prive && !fichiers.isEmpty && machine.etat == .repos
        if !fichiers.isEmpty {
            let sousMenu = NSMenu(); sousMenu.autoenablesItems = false
            for wav in fichiers {
                let date = audios.date(wav).formatted(date: .abbreviated, time: .standard)
                let entree = NSMenuItem(title: date, action: #selector(reessayerAudio(_:)), keyEquivalent: "")
                entree.target = self; entree.representedObject = wav
                entree.isEnabled = machine.etat == .repos
                sousMenu.addItem(entree)
            }
            parent.submenu = sousMenu
        }
        ajouter("Les audios en échec expirent après 24 h").isEnabled = false
        ajouter("Les audios de l’historique sont gardés 7 jours").isEnabled = false
        ajouter("Ouvrir l’historique", #selector(ouvrirHistoriqueMenu))
        ajouter("Effacer l’historique…", #selector(effacerHistorique)).isEnabled = machine.etat == .repos
        ajouter("Ouvrir le vocabulaire", #selector(ouvrirVocabulaire))
        ajouter("Ouvrir les réglages avancés", #selector(ouvrirConfiguration))
    }

    @objc private func changerComparaison() {
        guard machine.etat == .repos else { return }
        guard !prive else { return }
        modeComparaison.toggle()
        journaliser("mode comparaison : \(modeComparaison ? "activé" : "désactivé")")
    }

    @objc private func ouvrirComparaison() { fenetreComparaison.ouvrir() }

    private func comparerAudio(_ wav: URL) {
        fenetreComparaison.commencer()
        comparateur.comparer(wav, restaurer: configuration.modele, progression: { [weak self] modele in
            self?.fenetreComparaison.progression(modele)
        }) { [weak self] resultats in
            guard let self else { return }
            wavCourant = nil
            relachementDepuis = nil
            fenetreComparaison.afficher(resultats)
            if resultats.contains(where: { $0.exploitable }) {
                do { try audios.supprimer(wav) }
                catch { journaliser("nettoyage audio impossible : \(error)") }
                appliquer(machine.recevoir(.comparaisonTerminee))
            } else {
                appliquer(machine.recevoir(.echec("comparaison impossible — audio conservé pour réessayer")))
            }
        }
    }

    @objc private func changerModele(_ item: NSMenuItem) {
        guard machine.etat == .repos, let valeur = item.representedObject as? String,
              let modele = ModeleLocal(rawValue: valeur), modele != configuration.modele else { return }
        var config = configuration; config.modele = modele
        changement = true
        let choix = config
        Task {
            defer { changement = false }
            do {
                try await transcripteur.basculer(modele) { try choix.enregistrer() }
                configuration = choix
            } catch {
                pastille.afficher(.erreur("Changement de modèle impossible"))
            }
        }
    }

    @objc private func changerMode() {
        var config = configuration; config.toujoursPret.toggle()
        do {
            try config.enregistrer()
            configuration = config
            transcripteur.configurerVeille(config.toujoursPret ? 0 : config.inactiviteSecondes)
            journaliser("mode : \(config.toujoursPret ? "toujours prêt" : "équilibré")")
        } catch { journaliser("réglages non enregistrés : \(error)") }
    }

    @objc private func reessayerAudio(_ item: NSMenuItem) {
        guard machine.etat == .repos, let wav = item.representedObject as? URL,
              FileManager.default.fileExists(atPath: wav.path) else { return }
        guard !prive, !changement else { return }
        collageDiffere = false
        wavCourant = wav
        relachementDepuis = ProcessInfo.processInfo.systemUptime
        appliquer(machine.recevoir(.reessayer))
    }

    @objc private func ouvrirHistoriqueMenu() { fenetreHistorique.ouvrir() }
    @objc private func ouvrirVocabulaire() {
        NSWorkspace.shared.open(FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/dictee/vocabulaire.txt"))
    }
    @objc private func ouvrirConfiguration() {
        if !FileManager.default.fileExists(atPath: Configuration.chemin.path) {
            try? configuration.enregistrer()
        }
        NSWorkspace.shared.open(Configuration.chemin)
    }
    private func nettoyerAudio() {
        let actif = wavCourant
        let limite = configuration.retentionTexteJours.map { Date().addingTimeInterval(-86400 * Double($0)) }
        fileAudio.async { [audios, archive, historique, temporaires] in
            do { try audios.nettoyer(sauf: actif) }
            catch { journaliser("Expiration des reprises incomplète") }
            do { try temporaires.nettoyer(sauf: actif) }
            catch { journaliser("Nettoyage de session incomplet") }
            do { try archive.nettoyer() }
            catch { journaliser("Expiration des archives incomplète") }
            do { try historique.nettoyer(archive: archive, avant: limite) }
            catch { journaliser("Entretien de l’historique incomplet") }
        }
    }

    private func planifier(_ delai: TimeInterval, _ bloc: @escaping () -> Void) -> DispatchWorkItem {
        let t = DispatchWorkItem(block: bloc)
        DispatchQueue.main.asyncAfter(deadline: .now() + delai, execute: t)
        return t
    }

    private func message(_ e: ErreurTranscription) -> String {
        switch e {
        case .occupe:           return "transcription déjà en cours"
        case .workerMort:       return "transcripteur arrêté"
        case .delaiDepasse:     return "transcription trop longue"
        case .reponseIllisible: return "réponse illisible"
        case .worker(let m):    return m
        }
    }
}
