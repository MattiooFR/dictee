import Darwin
import Foundation

/// Un seul consommateur du raccourci et du micro, même avec plusieurs bundles.
public final class Instance {
    private let descripteur: Int32

    public init?(dossier: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".config/dictee")) throws {
        try Fichiers.dossier(dossier)
        let chemin = dossier.appendingPathComponent(".instance")
        let fd = open(chemin.path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            let erreur = errno
            close(fd)
            if erreur == EWOULDBLOCK { return nil }
            throw POSIXError(.init(rawValue: erreur) ?? .EIO)
        }
        descripteur = fd
    }

    deinit {
        flock(descripteur, LOCK_UN)
        close(descripteur)
    }
}
