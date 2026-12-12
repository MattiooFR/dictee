import AppKit

@MainActor
enum Reactivation {
    static func collerDans(_ cible: NSRunningApplication?, texte: String,
                           fin: @escaping @MainActor (Bool) -> Void) {
        guard let cible else { fin(false); return }
        cible.activate()
        let limite = ProcessInfo.processInfo.systemUptime + 1
        func verifier() {
            if cible.isActive {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                    fin(cible.isActive && Collage.coller(texte))
                }
            } else if ProcessInfo.processInfo.systemUptime < limite {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { verifier() }
            } else { fin(false) }
        }
        verifier()
    }
}
