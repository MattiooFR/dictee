import AppKit
import CoreGraphics

@MainActor
public enum Collage {
    /// Comme un collage manuel, le raccourci va à l’application au premier plan.
    @discardableResult
    public static func coller(_ texte: String) -> Bool {
        coller(texte, presse: .general, frapper: frapperCommandeV)
    }

    static func coller(_ texte: String, presse: NSPasteboard, frapper: () -> Bool) -> Bool {
        presse.clearContents()
        guard presse.setString(texte, forType: .string) else { return false }
        return frapper()
    }

    private static func frapperCommandeV() -> Bool {
        guard let source = CGEventSource(stateID: .privateState),
              let bas = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: true),
              let haut = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: false)
        else { return false }
        bas.flags = .maskCommand
        haut.flags = .maskCommand
        bas.post(tap: .cghidEventTap)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) { haut.post(tap: .cghidEventTap) }
        return true
    }
}
