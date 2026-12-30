import Carbon.HIToolbox
import Foundation

/// Les raccourcis globaux de macOS, derrière un protocole pour les tests. Un seul raccourci à la fois.
@MainActor
public protocol GlobalHotKeys: AnyObject {
    /// Enregistre le raccourci à la place du précédent ; faux si macOS le refuse. `action` est appelée à chaque appui, quelle
    /// que soit l'app au premier plan.
    func register(_ shortcut: KeyShortcut, action: @escaping @MainActor () -> Void) -> Bool
    func unregister()
    /// Les raccourcis du système. `register` ne les refuse pas : c'est à l'app de les éviter (constaté, macOS 27.2).
    func systemShortcuts() -> [SystemShortcut]
    /// Le caractère d'une touche dans la disposition du clavier en cours.
    func character(for keyCode: Int) -> String?
}

/// Implémentation réelle : `RegisterEventHotKey` (Carbon), la seule voie qui ne demande pas l'autorisation
/// « Accessibilité ». Vit autant que l'app : le gestionnaire garde un pointeur non retenu vers l'instance.
@MainActor
public final class CarbonHotKeys: GlobalHotKeys {
    private static let signature: OSType = 0x5054_5A42 // « PTZB »

    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var action: (@MainActor () -> Void)?

    public init() {}

    public func register(_ shortcut: KeyShortcut, action: @escaping @MainActor () -> Void) -> Bool {
        unregister()
        guard installHandler() else { return false }
        var reference: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(shortcut.keyCode), UInt32(shortcut.modifiers.rawValue),
                                         EventHotKeyID(signature: Self.signature, id: 1), GetEventDispatcherTarget(), 0, &reference)
        guard status == noErr, let reference else { return false }
        hotKey = reference
        self.action = action
        return true
    }

    public func unregister() {
        if let hotKey {
            UnregisterEventHotKey(hotKey)
        }
        hotKey = nil
        action = nil
    }

    private func installHandler() -> Bool {
        guard handler == nil else { return true }
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(GetEventDispatcherTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                           nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            // Le fil principal : la file des événements de l'app. Un autre raccourci que le nôtre passe son chemin.
            return MainActor.assumeIsolated {
                guard status == noErr, id.signature == CarbonHotKeys.signature else { return OSStatus(eventNotHandledErr) }
                Unmanaged<CarbonHotKeys>.fromOpaque(context).takeUnretainedValue().action?()
                return noErr
            }
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
        return status == noErr
    }

    public func systemShortcuts() -> [SystemShortcut] {
        var list: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&list) == noErr, let entries = list?.takeRetainedValue() as? [[String: Any]] else { return [] }
        return entries.compactMap { entry in
            guard let keyCode = entry[kHISymbolicHotKeyCode as String] as? Int,
                  let modifiers = entry[kHISymbolicHotKeyModifiers as String] as? Int else { return nil }
            return SystemShortcut(keyCode: keyCode, modifiers: modifiers,
                                  isEnabled: entry[kHISymbolicHotKeyEnabled as String] as? Bool ?? false)
        }
    }

    public func character(for keyCode: Int) -> String? {
        // Une méthode de saisie (japonais…) n'a pas de disposition : celle de son clavier latin.
        for source in [TISCopyCurrentKeyboardLayoutInputSource(), TISCopyCurrentASCIICapableKeyboardLayoutInputSource()] {
            guard let source = source?.takeRetainedValue(),
                  let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { continue }
            let layout = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data
            var deadKeys: UInt32 = 0
            var length = 0
            var characters = [UniChar](repeating: 0, count: 4)
            let status = layout.withUnsafeBytes { bytes in
                UCKeyTranslate(bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress, UInt16(keyCode), UInt16(kUCKeyActionDisplay), 0,
                               UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask), &deadKeys, characters.count, &length,
                               &characters)
            }
            if status == noErr, length > 0 {
                return String(utf16CodeUnits: characters, count: length)
            }
        }
        return nil
    }
}
