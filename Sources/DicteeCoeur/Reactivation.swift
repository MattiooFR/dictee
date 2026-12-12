import AppKit

@MainActor
enum Reactivation {
    static func collerDans(_ cible: Destination?, texte: String,
                           fin: @escaping @MainActor (Bool) -> Void) {
        guard let cible else { fin(false); return }
        cible.app.activate()
        let limite = ProcessInfo.processInfo.systemUptime + 1
        func verifier() {
            if cible.app.isActive {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                    fin(Collage.coller(texte, dans: cible))
                }
            } else if ProcessInfo.processInfo.systemUptime < limite {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { verifier() }
            } else { fin(false) }
        }
        verifier()
    }
}
