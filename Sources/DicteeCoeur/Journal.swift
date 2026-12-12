import Foundation

struct Journal: Sendable {
    let url: URL
    let limite: Int

    func ecrire(_ message: String) throws {
        let ligne = Data((String(message.prefix(2048)) + "\n").utf8)
        let fm = FileManager.default
        if fm.fileExists(atPath: url.path) {
            let taille = try fm.attributesOfItem(atPath: url.path)[.size] as? Int ?? 0
            if taille + ligne.count > limite {
                let ancien = url.appendingPathExtension("1")
                guard rename(url.path, ancien.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
            }
        }
        if !fm.fileExists(atPath: url.path) {
            try Fichiers.remplacer(url, par: ligne)
        } else {
            try Fichiers.proteger(url)
            let h = try FileHandle(forWritingTo: url)
            defer { try? h.close() }
            try h.seekToEnd()
            try h.write(contentsOf: ligne)
        }
    }
}

private let fileJournal = DispatchQueue(label: "dictee.journal", qos: .utility)
func journaliser(_ message: String) {
    fileJournal.async {
        let h = DateFormatter()
        h.dateFormat = "HH:mm:ss"
        let ligne = "\(h.string(from: Date())) \(message)"
        if ProcessInfo.processInfo.environment["DICTEE_JOURNAL"] == "1" {
            let journal = Journal(url: Fichiers.racine.appendingPathComponent("dictee.log"), limite: 2_097_152)
            try? journal.ecrire(ligne)
        } else {
            print(ligne)
        }
    }
}
