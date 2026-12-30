import Foundation
import Darwin

public enum ErreurTranscription: Error, Equatable {
    case workerMort, delaiDepasse, reponseIllisible, occupe
    case worker(String)
}

/// Toute la vie du processus et des demandes est confinée sur `file`.
/// Les générations isolent les anciens pipes/processus après un redémarrage.
public final class Transcripteur: @unchecked Sendable {
    public struct Reponse: Equatable, Sendable {
        public let texte: String
        public let secondes: Double
        public let memoireMio: Double?
        public let demarrageSecondes: Double?
    }
    private struct Demande {
        let id: String
        let wav: URL
        let debut: TimeInterval
        let secours: Bool
        let fini: @MainActor @Sendable (Result<Reponse, ErreurTranscription>) -> Void
    }
    private let executable: URL
    private let arguments: [String]
    private let delai: TimeInterval
    private let delaiPreparation: TimeInterval
    private var inactivite: TimeInterval
    private let purgeApres: TimeInterval
    private let cacheMo: Int
    private var modele: ModeleLocal
    private let file = DispatchQueue(label: "dictee.transcripteur")
    private var process: Process?
    private var sortie: FileHandle?
    private var entree: FileHandle?
    private var tampon = Data()
    private var generation = UUID()
    private var generationRepos = UUID()
    private var disponible = false
    private var demarrageSecondes: Double?
    private var capture = false
    private var purge: String?
    private var chauffe: String?
    private var demande: Demande?
    private var envoyee = false
    private var minuteur: DispatchWorkItem?
    /// Transcription légère prise quand le modèle choisi tarde ou tombe en erreur.
    private let secours: (@Sendable (URL) throws -> String)?
    private let preparerSecours: (@Sendable () -> Void)?
    private let delaiSecours: TimeInterval?
    private var secoursLance = false
    private var secoursVain = false
    /// Erreur du modèle choisi, rendue seulement si le secours échoue aussi.
    private var erreurEnAttente: ErreurTranscription?
    /// Demande déjà servie par le secours, dont le modèle choisi rendra encore la réponse.
    private var abandonnee: String?
    private var dernierUsage = ProcessInfo.processInfo.systemUptime

    var identifiantProcessus: Int32? { file.sync { process?.processIdentifier } }
    public var pret: Bool { file.sync { disponible && chauffe == nil } }
    @MainActor public var surJournal: ((String) -> Void)?
    /// `true` = modèle en préparation, `false` = transcription réellement envoyée.
    @MainActor public var surPreparation: ((Bool) -> Void)?

    public init(executable: URL, arguments: [String], delai: TimeInterval = 30,
                delaiPreparation: TimeInterval = 120, inactivite: TimeInterval = 900,
                purgeApres: TimeInterval = 60, cacheMo: Int = 512, modele: ModeleLocal = .whisper,
                delaiSecours: TimeInterval? = nil, preparerSecours: (@Sendable () -> Void)? = nil,
                secours: (@Sendable (URL) throws -> String)? = nil) {
        self.secours = secours; self.preparerSecours = preparerSecours; self.delaiSecours = delaiSecours
        self.executable = executable; self.arguments = arguments; self.delai = delai
        self.delaiPreparation = delaiPreparation; self.inactivite = inactivite
        self.modele = modele
        self.purgeApres = purgeApres; self.cacheMo = cacheMo
    }

    public func demarrer() throws { try file.sync { try lancer() } }

    private func journal(_ message: String) {
        DispatchQueue.main.async { [weak self] in self?.surJournal?(message) }
    }

    private func preparation(_ active: Bool) {
        DispatchQueue.main.async { [weak self] in self?.surPreparation?(active) }
    }

    private func lancer() throws {
        guard process == nil else { return }
        let p = Process(), input = Pipe(), output = Pipe()
        let g = UUID(); generation = g
        p.executableURL = executable; p.arguments = arguments
        let autorisees = ["HOME", "TMPDIR", "LANG", "LC_ALL", "CFFIXED_USER_HOME", "HF_HOME", "HF_HUB_CACHE"]
        var env = ProcessInfo.processInfo.environment.filter { autorisees.contains($0.key) }
        env["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin"
        env["PYTHONNOUSERSITE"] = "1"
        env["HF_HUB_DISABLE_TELEMETRY"] = "1"
        env["HF_HUB_OFFLINE"] = "1"
        env["DICTEE_PROTOCOLE"] = "2"
        env["DICTEE_MODEL"] = modele.rawValue
        env["DICTEE_CACHE_MB"] = String(cacheMo)
        p.environment = env
        p.qualityOfService = .userInitiated // une dictée attend : ne pas passer après les tâches de fond
        p.standardInput = input; p.standardOutput = output
        p.standardError = ProcessInfo.processInfo.environment["DICTEE_JOURNAL"] == "1" ? FileHandle.nullDevice : FileHandle.standardError
        output.fileHandleForReading.readabilityHandler = { [weak self] h in
            let data = h.availableData
            guard !data.isEmpty else { h.readabilityHandler = nil; return }
            self?.file.async { [weak self] in
                guard let self, generation == g else { return }
                avaler(data)
            }
        }
        p.terminationHandler = { [weak self] _ in
            self?.file.async { [weak self] in
                guard let self, generation == g else { return }
                echouer(.workerMort)
            }
        }
        do { try p.run() }
        catch { output.fileHandleForReading.readabilityHandler = nil; throw error }
        process = p; entree = input.fileHandleForWriting; sortie = output.fileHandleForReading
        disponible = false
        armer(delaiPreparation)
        journal("moteur : démarrage local")
    }

    /// Appelé après la garde d'appui ou immédiatement au clic verrouillé.
    public func preparer() {
        file.async { [self] in
            capture = true; generationRepos = UUID()
            guard demande == nil, chauffe == nil else { return }
            journal(String(format: "réveil : %.1f s depuis le dernier usage",
                           ProcessInfo.processInfo.systemUptime - dernierUsage))
            if !disponible || Self.macCharge(), let preparerSecours {
                DispatchQueue.global(qos: .userInitiated).async(execute: preparerSecours)
            }
            do {
                if process == nil { try lancer() }
                else if disponible {
                    chauffe = UUID().uuidString
                    armer(delaiPreparation)
                    try envoyer(["id": chauffe!, "cmd": "warmup"])
                }
            } catch { echouer(.worker(error.localizedDescription)) }
        }
    }

    public func configurerVeille(_ secondes: TimeInterval) {
        file.async { [self] in
            inactivite = secondes
            if secondes == 0 && process == nil {
                do { try lancer() } catch { echouer(.worker(error.localizedDescription)) }
            }
            repos()
        }
    }

    /// Réservé au repos. Attend la fin de l'ancien processus avant tout chargement.
    /// La sauvegarde fait partie de la transaction : un échec conserve l'ancien moteur.
    public func changerModele(_ nouveau: ModeleLocal, enregistrer: () throws -> Void = {}) throws {
        try file.sync {
            guard !capture, demande == nil else { throw ErreurTranscription.occupe }
            try enregistrer()
            let ancien = process
            terminerProcessus(force: true)
            ancien?.waitUntilExit()
            modele = nouveau
            journal("modèle sélectionné : \(nouveau.titre)")
            if inactivite == 0 {
                do { try lancer() } catch { echouer(.worker(error.localizedDescription)) }
            }
        }
    }

    /// Ne jamais bloquer AppKit pendant l’arrêt de l’ancien processus.
    func basculer(_ nouveau: ModeleLocal, enregistrer: @escaping @Sendable () throws -> Void = {}) async throws {
        try await Task.detached(priority: .userInitiated) { [self] in
            try changerModele(nouveau, enregistrer: enregistrer)
        }.value
    }

    public func finCapture() {
        file.async { [self] in capture = false; repos() }
    }

    /// `secours: false` pour comparer les modèles : chacun doit répondre lui-même.
    public func transcrire(_ wav: URL, secours permis: Bool = true,
                           _ fini: @escaping @MainActor @Sendable (Result<Reponse, ErreurTranscription>) -> Void) {
        file.async { [self] in
            guard demande == nil else {
                DispatchQueue.main.async { fini(.failure(.occupe)) }; return
            }
            generationRepos = UUID()
            demande = Demande(id: UUID().uuidString, wav: wav,
                              debut: ProcessInfo.processInfo.systemUptime,
                              secours: permis && secours != nil, fini: fini)
            envoyee = false; secoursLance = false; secoursVain = false; erreurEnAttente = nil
            armerSecours()
            preparation(!disponible || chauffe != nil)
            do { try lancer(); try envoyerSiPret() }
            catch { echouer(.worker(error.localizedDescription)) }
        }
    }

    /// Plus de tâches en attente que les cœurs ne peuvent en servir, en moyenne sur une minute.
    static func macCharge(_ charge: Double? = nil, coeurs: Int = ProcessInfo.processInfo.activeProcessorCount) -> Bool {
        var moyennes = [Double](repeating: 0, count: 1)
        if charge == nil, getloadavg(&moyennes, 1) != 1 { return false }
        return (charge ?? moyennes[0]) > 1.5 * Double(coeurs)
    }

    private func armerSecours() {
        guard let d = demande, d.secours else { return }
        let delaiSecours = delaiSecours ?? (Self.macCharge() ? 1 : 4)
        // Un long audio prend plus de temps, même quand tout va bien.
        file.asyncAfter(deadline: .now() + delaiSecours + AudioWAV.duree(d.wav) * 0.1) { [weak self] in
            guard let self, demande?.id == d.id else { return }
            lancerSecours()
        }
    }

    private func lancerSecours() {
        guard let d = demande, d.secours, !secoursLance, let secours else { return }
        secoursLance = true
        let debut = ProcessInfo.processInfo.systemUptime
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let texte = (try? secours(d.wav)) ?? ""
            self?.file.async { [weak self] in
                guard let self, demande?.id == d.id else { return } // le modèle choisi a répondu avant
                let secondes = ProcessInfo.processInfo.systemUptime - debut
                guard !texte.isEmpty else {
                    journal("secours TinyASR sans résultat")
                    secoursVain = true
                    if let erreurEnAttente { conclure(.failure(erreurEnAttente)) }
                    return
                }
                journal(String(format: "secours TinyASR : %.3f s", secondes))
                // Le modèle choisi continue de se charger, ou finit sa réponse, pour la dictée suivante.
                if envoyee { abandonnee = d.id }
                demande = nil; envoyee = false; erreurEnAttente = nil
                let reponse = Reponse(texte: texte, secondes: secondes, memoireMio: nil, demarrageSecondes: nil)
                DispatchQueue.main.async { d.fini(.success(reponse)) }
                repos()
            }
        }
    }

    /// Un long audio prend plus longtemps : 105 s de parole dépassaient 30 s fixes.
    static func delai(base: TimeInterval, audio: TimeInterval) -> TimeInterval {
        base + audio * 0.5
    }

    private func envoyerSiPret() throws {
        guard disponible, chauffe == nil, let d = demande, !envoyee else { return }
        envoyee = true
        preparation(false)
        journal(String(format: "demande %@ : attente moteur %.3f s", d.id,
                       ProcessInfo.processInfo.systemUptime - d.debut))
        armer(Transcripteur.delai(base: delai, audio: AudioWAV.duree(d.wav)))
        try envoyer(["id": d.id, "cmd": "transcribe", "path": d.wav.path])
    }

    private func envoyer(_ obj: [String: Any]) throws {
        guard let entree else { throw ErreurTranscription.workerMort }
        var data = try JSONSerialization.data(withJSONObject: obj)
        data.append(0x0A)
        try entree.write(contentsOf: data)
    }

    private func avaler(_ data: Data) {
        tampon.append(data)
        guard tampon.count < 2_000_000 else { echouer(.reponseIllisible); return }
        while let i = tampon.firstIndex(of: 0x0A) {
            let ligne = Data(tampon[..<i])
            tampon.removeSubrange(...i)
            traiter(ligne)
        }
    }

    private func traiter(_ ligne: Data) {
        guard let o = try? JSONSerialization.jsonObject(with: ligne) as? [String: Any] else {
            echouer(.reponseIllisible); return
        }
        if let fatal = o["fatal"] as? String { echouer(.worker(fatal)); return }
        if let metrics = o["metrics"] as? [String: Any] {
            let nombres = metrics.compactMapValues { $0 as? NSNumber }
            if let d = try? JSONSerialization.data(withJSONObject: nombres, options: .sortedKeys),
               let texte = String(data: d, encoding: .utf8) {
                journal("moteur \(modele.rawValue) métriques : \(texte)")
            }
        }
        if o["ready"] as? Bool == true {
            demarrageSecondes = (o["metrics"] as? [String: Any])?["startup_sec"] as? Double
            disponible = true; minuteur?.cancel(); minuteur = nil
            journal("worker prêt")
            do { try envoyerSiPret() } catch { echouer(.workerMort) }
            repos(); return
        }
        guard let id = o["id"] as? String else { echouer(.reponseIllisible); return }
        if id == purge {
            purge = nil
            journal(o["done"] as? String == "purge" && o["error"] == nil
                ? "cache MLX purgé au repos" : "purge du cache non confirmée")
            return
        }
        if id == chauffe {
            if let erreur = o["error"] as? String { echouer(.worker(erreur)); return }
            guard o["done"] as? String == "warmup" else { echouer(.reponseIllisible); return }
            chauffe = nil; minuteur?.cancel(); minuteur = nil
            do { try envoyerSiPret() } catch { echouer(.workerMort) }
            repos(); return
        }
        if id == abandonnee {
            abandonnee = nil
            if demande == nil { minuteur?.cancel(); minuteur = nil; repos() }
            return
        }
        guard let d = demande, d.id == id else { return } // réponse périmée / purge
        if let erreur = o["error"] as? String { refuser(.worker(erreur)); return }
        guard let texte = o["text"] as? String else { echouer(.reponseIllisible); return }
        journal(String(format: "demande %@ : total worker %.3f s", id,
                       ProcessInfo.processInfo.systemUptime - d.debut))
        conclure(.success(Reponse(texte: texte, secondes: o["sec"] as? Double ?? 0,
                                 memoireMio: (o["metrics"] as? [String: Any])?["peak_mib"] as? Double,
                                 demarrageSecondes: demarrageSecondes)))
    }

    private func armer(_ secondes: TimeInterval) {
        minuteur?.cancel()
        let g = generation
        let t = DispatchWorkItem { [weak self] in
            guard let self, generation == g else { return }
            echouer(.delaiDepasse)
        }
        minuteur = t
        file.asyncAfter(deadline: .now() + secondes, execute: t)
    }

    private func conclure(_ resultat: Result<Reponse, ErreurTranscription>) {
        minuteur?.cancel(); minuteur = nil
        let d = demande; demande = nil; envoyee = false
        if let d { DispatchQueue.main.async { d.fini(resultat) } }
        repos()
    }

    private func echouer(_ erreur: ErreurTranscription) {
        journal("Le moteur a signalé une erreur")
        terminerProcessus(force: true)
        refuser(erreur)
    }

    /// Un échec du modèle choisi n'est rendu que si le secours ne peut rien.
    private func refuser(_ erreur: ErreurTranscription) {
        guard let d = demande, d.secours, !secoursVain else { conclure(.failure(erreur)); return }
        minuteur?.cancel(); minuteur = nil; envoyee = false
        erreurEnAttente = erreur
        lancerSecours()
    }

    private func repos() {
        guard !capture, demande == nil, chauffe == nil, disponible else { return }
        dernierUsage = ProcessInfo.processInfo.systemUptime
        let g = UUID(); generationRepos = g
        file.asyncAfter(deadline: .now() + purgeApres) { [weak self] in
            guard let self, generationRepos == g, disponible else { return }
            let id = UUID().uuidString
            purge = id
            do { try envoyer(["id": id, "cmd": "purge"]) }
            catch { echouer(.workerMort) }
        }
        guard inactivite > 0 else { return } // Toujours prêt
        file.asyncAfter(deadline: .now() + inactivite) { [weak self] in
            guard let self, generationRepos == g else { return }
            terminerProcessus()
            journal("moteur arrêté après inactivité ; réveil au prochain appui")
        }
    }

    private func terminerProcessus(force: Bool = false) {
        generation = UUID(); generationRepos = UUID()
        minuteur?.cancel(); minuteur = nil
        sortie?.readabilityHandler = nil
        try? sortie?.close(); try? entree?.close()
        sortie = nil; entree = nil
        if let p = process, p.isRunning {
            p.terminationHandler = nil
            // Au repos, EOF laisse Python fermer proprement ses ressources.
            // Un worker bloqué reçoit SIGTERM puis SIGKILL si nécessaire.
            if force { p.terminate() }
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + (force ? 1 : 3)) {
                if p.isRunning { kill(p.processIdentifier, SIGKILL) }
            }
        }
        process = nil; disponible = false; chauffe = nil; purge = nil; abandonnee = nil; tampon.removeAll()
    }

    public func arreter() {
        file.sync { terminerProcessus(); conclure(.failure(.workerMort)) }
    }
}
