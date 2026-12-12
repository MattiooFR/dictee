import Foundation

enum Fichiers {
    static let racine = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/dictee")
    static func dossier(_ url: URL) throws {
        let fm = FileManager.default
        let existe = fm.fileExists(atPath: url.path)
        try fm.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        // Une URL injectée par un test peut viser un dossier partagé (p. ex. TMPDIR).
        if !existe || url.standardizedFileURL.path == racine.standardizedFileURL.path {
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        }
    }

    static func proteger(_ fichier: URL) throws {
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fichier.path)
    }

    /// Écrit un fichier privé dans le même répertoire, puis le publie d’un seul coup.
    static func remplacer(_ fichier: URL, par contenu: Data) throws {
        let parent = fichier.deletingLastPathComponent()
        try dossier(parent)
        let temp = parent.appendingPathComponent(".dictee-\(UUID()).tmp")
        let fd = open(temp.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let h = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? h.close(); try? FileManager.default.removeItem(at: temp) }
        try h.write(contentsOf: contenu)
        try h.synchronize()
        guard rename(temp.path, fichier.path) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    static func lister(_ dossier: URL) throws -> [URL] {
        do {
            return try FileManager.default.contentsOfDirectory(at: dossier, includingPropertiesForKeys:
                [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey])
        } catch CocoaError.fileReadNoSuchFile { return [] }
    }

    static func nettoyer(_ urls: [URL], avant date: Date, sauf active: URL? = nil) throws {
        var erreur: Error?
        let cle = active?.resolvingSymlinksInPath().path
        for u in urls {
            if let cle, cle == u.resolvingSymlinksInPath().path { continue }
            do {
                let info = try u.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey])
                guard info.isRegularFile == true, info.isSymbolicLink != true,
                      let modification = info.contentModificationDate, modification <= date else { continue }
                try FileManager.default.removeItem(at: u)
            } catch CocoaError.fileNoSuchFile { continue }
            catch { erreur = error }
        }
        if let erreur { throw erreur }
    }
}
