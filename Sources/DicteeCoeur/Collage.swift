import AppKit
import ApplicationServices

/// Ne lit jamais le contenu du champ ni celui du presse-papier.
@MainActor
struct Destination {
    let app: NSRunningApplication
    let champ: AXUIElement
    var revision: Int

    static func actuelle() -> Destination? {
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return nil }
        let application = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(application, 0.08)
        func attribut(_ element: AXUIElement, _ nom: String) -> CFTypeRef? {
            var valeur: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, nom as CFString, &valeur) == .success else { return nil }
            return valeur
        }
        guard let cible = attribut(application, kAXFocusedUIElementAttribute),
              CFGetTypeID(cible) == AXUIElementGetTypeID() else { return nil }
        let champ = cible as! AXUIElement
        AXUIElementSetMessagingTimeout(champ, 0.08)
        guard let role = attribut(champ, kAXRoleAttribute) as? String,
              [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole].contains(role),
              attribut(champ, kAXSubroleAttribute) as? String != kAXSecureTextFieldSubrole,
              attribut(champ, kAXEnabledAttribute) as? Bool == true else { return nil }
        var modifiable = DarwinBoolean(false)
        guard AXUIElementIsAttributeSettable(champ, kAXValueAttribute as CFString, &modifiable) == .success,
              modifiable.boolValue else { return nil }
        return Destination(app: app, champ: champ, revision: NSPasteboard.general.changeCount)
    }

    func correspond(_ autre: Destination?) -> Bool {
        guard let autre else { return false }
        return app.processIdentifier == autre.app.processIdentifier && CFEqual(champ, autre.champ)
    }
}

@MainActor
public enum Collage {
    /// Point d’injection pour vérifier les changements de cible sans poster d’événement.
    static func envoyer(revision: Int, cibleValide: () -> Bool, compteur: () -> Int,
                        ecrire: () -> Int?, frapper: () -> Bool) -> Bool {
        guard cibleValide(), compteur() == revision, let apres = ecrire(),
              cibleValide(), compteur() == apres else { return false }
        return frapper()
    }

    @discardableResult
    static func coller(_ texte: String, dans destination: Destination?) -> Bool {
        guard let destination else { return false }
        let presse = NSPasteboard.general
        return envoyer(revision: destination.revision,
                       cibleValide: { destination.correspond(.actuelle()) },
                       compteur: { presse.changeCount },
                       ecrire: {
            let revision = presse.clearContents()
            guard presse.setString(texte, forType: .string) else { return nil }
            return revision
        }, frapper: frapperCommandeV)
    }

    @discardableResult
    public static func coller(_ texte: String) -> Bool { coller(texte, dans: .actuelle()) }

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
