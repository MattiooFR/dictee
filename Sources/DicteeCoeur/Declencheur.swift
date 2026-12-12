@preconcurrency import ApplicationServices
import AppKit
import CoreGraphics

public enum ErreurDeclencheur: Error, Equatable { case surveillanceRefusee }

/// Écoute ⌘ droite sans jamais consommer les événements.
@MainActor
public final class Declencheur {
    public enum Signal: Equatable { case appui, relachement, autreTouche }

    /// Bit positionné par le système quand ⌘ *droite* est physiquement enfoncée.
    private static let bitCommandeDroite: UInt64 = 0x0000_0010

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var enfoncee = false
    private let signaler: (Signal, TimeInterval) -> Void

    public init(signaler: @escaping (Signal) -> Void) { self.signaler = { signal, _ in signaler(signal) } }

    init(horodate: @escaping (Signal, TimeInterval) -> Void) { signaler = horodate }

    /// Surveillance des entrées — nécessaire pour créer le tap.
    public static func autorisationAccordee() -> Bool { CGPreflightListenEventAccess() }
    public static func demanderAutorisation() { _ = CGRequestListenEventAccess() }

    /// Accessibilité — nécessaire pour poster le ⌘V du collage.
    public static func accessibiliteAccordee() -> Bool { AXIsProcessTrusted() }

    /// Affiche la boîte de dialogue système, qui propose d'ouvrir les Réglages.
    public static func demanderAccessibilite() {
        let cle = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([cle: true] as CFDictionary)
    }

    public func demarrer() throws {
        let masque = (1 << CGEventType.flagsChanged.rawValue)
                   | (1 << CGEventType.keyDown.rawValue)

        let rappel: CGEventTapCallBack = { _, type, event, contexte in
            guard let contexte else { return Unmanaged.passUnretained(event) }
            let moi = Unmanaged<Declencheur>.fromOpaque(contexte).takeUnretainedValue()
            MainActor.assumeIsolated { moi.traiter(type: type, event: event) }
            return Unmanaged.passUnretained(event)
        }

        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap,
                                          place: .headInsertEventTap,
                                          options: .listenOnly,
                                          eventsOfInterest: CGEventMask(masque),
                                          callback: rappel,
                                          userInfo: Unmanaged.passUnretained(self).toOpaque())
        else { throw ErreurDeclencheur.surveillanceRefusee }

        self.tap = tap
        source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    private func traiter(type: CGEventType, event: CGEvent) {
        // macOS désactive un tap qui répond trop lentement. Sans ce réarmement,
        // l'outil meurt silencieusement au bout de quelques jours.
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return
        }

        let instant = Double(event.timestamp) / 1_000_000_000
        switch type {
        case .flagsChanged:
            let maintenant = (event.flags.rawValue & Self.bitCommandeDroite) != 0
            guard maintenant != enfoncee else { return }
            enfoncee = maintenant
            let s: Signal = maintenant ? .appui : .relachement
            DispatchQueue.main.async { self.signaler(s, instant) }

        case .keyDown:
            guard enfoncee else { return }
            DispatchQueue.main.async { self.signaler(.autreTouche, instant) }

        default:
            break
        }
    }

    public func arreter() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil; source = nil; enfoncee = false
    }
}

/// L’appui doit commencer au repos et se terminer sans autre touche.
@MainActor
struct GestesCommande {
    private var debut: TimeInterval?
    private var precedent: TimeInterval?
    private var nombre = 0

    func gardeFranchie(a instant: TimeInterval) -> Bool {
        guard let debut else { return false }
        return instant - debut >= Coordinateur.gardeAppui
    }

    mutating func recevoir(_ signal: Declencheur.Signal, repos: Bool,
                           maintenant: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        switch signal {
        case .appui:
            if !repos { self = Self(); return false }
            debut = maintenant
        case .autreTouche:
            self = Self()
        case .relachement:
            guard let debut, maintenant - debut < Coordinateur.gardeAppui else {
                self = Self()
                return false
            }
            self.debut = nil
            if let precedent, maintenant - precedent > Coordinateur.fenetreTripleAppui { nombre = 0 }
            precedent = maintenant
            nombre += 1
            if nombre == Coordinateur.appuisPourHistorique {
                self = Self()
                return true
            }
        }
        return false
    }
}
