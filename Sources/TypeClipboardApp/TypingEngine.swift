import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Foundation

enum TypingEngineError: LocalizedError {
    case emptyBuffer
    case accessibilityDenied
    case eventCreationFailed

    var errorDescription: String? {
        switch self {
        case .emptyBuffer:
            return "There is nothing to type. Capture the clipboard or paste text into the buffer."
        case .accessibilityDenied:
            return "PasteKeyboard needs accessibility access to simulate keystrokes. Enable it in System Settings ▸ Privacy & Security ▸ Accessibility."
        case .eventCreationFailed:
            return "macOS refused to create keyboard events. Try again or restart the app."
        }
    }
}

/// How characters are turned into keyboard events.
enum TypingMode: String, CaseIterable, Identifiable, Sendable {
    /// Each character is attached to the key event as a Unicode string (virtual key 0).
    /// Works for any character in native macOS apps, but many remote-desktop / VNC clients
    /// ignore the Unicode payload and only see the (meaningless) key code.
    case unicode
    /// Each character is converted to the physical key (virtual key code / scancode) plus
    /// Shift/Option, using the current keyboard layout, exactly like a real key press.
    /// Best for VNC, RDP, VMs and consoles. Characters that have no key on the layout
    /// (emoji, some accents) are skipped and reported.
    case scancode

    var id: String { rawValue }

    var title: String {
        switch self {
        case .unicode: return "Unicode"
        case .scancode: return "Scancode (key codes)"
        }
    }

    var explanation: String {
        switch self {
        case .unicode:
            return "Sends each character as Unicode text. Supports any character; best for normal Mac apps."
        case .scancode:
            return "Presses the real keys (plus Shift/Option) for each character on your current keyboard layout. Best for VNC, RDP, VMs and consoles."
        }
    }
}

struct TypingReport: Equatable, Sendable {
    /// Characters that have no key on the current layout and were skipped (scancode mode only).
    var skippedCharacters: [Character] = []
}

/// A physical key press: virtual key code plus the modifiers that must be held.
struct KeyStroke: Equatable, Sendable {
    var keyCode: CGKeyCode
    var shift: Bool = false
    var option: Bool = false
}

@MainActor
final class TypingEngine {
    private let keyPressDuration: UInt64 = 15_000_000 // 15 ms between key down and key up
    private let modifierSettleDuration: UInt64 = 15_000_000 // 15 ms after pressing/releasing a modifier
    // Tab is held like a human key press: some browser consoles (e.g. vCenter) drop very short Tab taps.
    private let slowKeyHoldDuration: UInt64 = 100_000_000 // 100 ms
    private let slowKeySettleDuration: UInt64 = 60_000_000 // 60 ms pause before and after

    // Device-dependent "left modifier is down" bits (NX_DEVICELSHIFTKEYMASK / NX_DEVICELALTKEYMASK).
    // Browsers such as the vCenter web console use these to decide whether a modifier
    // event is a press or a release; without them Shift is treated as never pressed.
    private static let deviceLeftShift = CGEventFlags(rawValue: 0x0000_0002)
    private static let deviceLeftOption = CGEventFlags(rawValue: 0x0000_0020)

    @discardableResult
    func type(text: String, characterDelay: Double, appendReturn: Bool, mode: TypingMode) async throws -> TypingReport {
        guard !text.isEmpty else { throw TypingEngineError.emptyBuffer }
        guard EventPostingPermission.isGranted() else { throw TypingEngineError.accessibilityDenied }

        let sanitizedDelay = max(characterDelay, 0)
        let eventSource = CGEventSource(stateID: .hidSystemState)
        var report = TypingReport()

        switch mode {
        case .unicode:
            for character in text {
                try await sendUnicode(character: character, using: eventSource)
                try await Task.sleep(nanoseconds: nanoseconds(for: sanitizedDelay))
            }
        case .scancode:
            let keyMap = KeyboardLayoutMap.current()
            for character in text {
                guard let stroke = keyMap.stroke(for: character) else {
                    // No physical key types this character. Sending it as Unicode would
                    // arrive in remote consoles as key code 0 (the letter "a"), so skip it.
                    report.skippedCharacters.append(character)
                    continue
                }
                if stroke.keyCode == CGKeyCode(kVK_Tab) {
                    try await Task.sleep(nanoseconds: slowKeySettleDuration)
                    try await sendKeyStroke(stroke, using: eventSource, holdFor: slowKeyHoldDuration)
                    try await Task.sleep(nanoseconds: slowKeySettleDuration)
                } else {
                    try await sendKeyStroke(stroke, using: eventSource)
                }
                try await Task.sleep(nanoseconds: nanoseconds(for: sanitizedDelay))
            }
        }

        if appendReturn {
            try await sendKeyStroke(KeyStroke(keyCode: CGKeyCode(kVK_Return)), using: eventSource)
            try await Task.sleep(nanoseconds: nanoseconds(for: sanitizedDelay))
        }

        return report
    }

    // MARK: - Unicode mode

    private func sendUnicode(character: Character, using source: CGEventSource?) async throws {
        var utf16Units = Array(String(character).utf16)

        guard let keyDown = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false) else {
            throw TypingEngineError.eventCreationFailed
        }

        keyDown.keyboardSetUnicodeString(stringLength: utf16Units.count, unicodeString: &utf16Units)
        keyUp.keyboardSetUnicodeString(stringLength: utf16Units.count, unicodeString: &utf16Units)

        keyDown.post(tap: .cghidEventTap)
        try await Task.sleep(nanoseconds: keyPressDuration)
        keyUp.post(tap: .cghidEventTap)
    }

    // MARK: - Scancode mode

    /// Presses a real key, holding Shift/Option with genuine modifier key events so that
    /// remote-desktop clients (which track modifier state themselves) see them too.
    private func sendKeyStroke(_ stroke: KeyStroke, using source: CGEventSource?, holdFor holdDuration: UInt64? = nil) async throws {
        var flags: CGEventFlags = []
        var heldModifiers: [(keyCode: CGKeyCode, flag: CGEventFlags)] = []
        if stroke.shift { heldModifiers.append((CGKeyCode(kVK_Shift), [.maskShift, Self.deviceLeftShift])) }
        if stroke.option { heldModifiers.append((CGKeyCode(kVK_Option), [.maskAlternate, Self.deviceLeftOption])) }

        // Press modifiers (sent as "flags changed" events, exactly like a real keyboard).
        for modifier in heldModifiers {
            flags.insert(modifier.flag)
            try postModifier(modifier.keyCode, flags: flags, source: source)
            try await Task.sleep(nanoseconds: modifierSettleDuration)
        }

        // Press and release the key itself.
        try postKey(stroke.keyCode, down: true, flags: flags, source: source)
        try await Task.sleep(nanoseconds: holdDuration ?? keyPressDuration)
        try postKey(stroke.keyCode, down: false, flags: flags, source: source)

        // Release modifiers in reverse order.
        for modifier in heldModifiers.reversed() {
            try await Task.sleep(nanoseconds: modifierSettleDuration)
            flags.remove(modifier.flag)
            try postModifier(modifier.keyCode, flags: flags, source: source)
        }
    }

    /// Posts a modifier key change. The flags say whether the modifier is now down (bit set) or up (bit clear).
    private func postModifier(_ keyCode: CGKeyCode, flags: CGEventFlags, source: CGEventSource?) throws {
        guard let event = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: !flags.isEmpty) else {
            throw TypingEngineError.eventCreationFailed
        }
        event.type = .flagsChanged
        event.flags = flags.union(.maskNonCoalesced)
        event.post(tap: .cghidEventTap)
    }

    private func postKey(_ keyCode: CGKeyCode, down: Bool, flags: CGEventFlags, source: CGEventSource?) throws {
        guard let event = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: down) else {
            throw TypingEngineError.eventCreationFailed
        }
        event.flags = flags.union(.maskNonCoalesced)
        event.post(tap: .cghidEventTap)
    }

    private func nanoseconds(for delay: Double) -> UInt64 {
        guard delay > 0 else { return 0 }
        return UInt64(delay * 1_000_000_000)
    }
}

/// Reverse map from characters to the physical keys that produce them on a keyboard layout.
struct KeyboardLayoutMap: Sendable {
    private(set) var strokes: [Character: KeyStroke]

    init(strokes: [Character: KeyStroke]) {
        self.strokes = strokes
    }

    func stroke(for character: Character) -> KeyStroke? {
        switch character {
        case "\n", "\r", "\r\n":
            return KeyStroke(keyCode: CGKeyCode(kVK_Return))
        case "\t":
            return KeyStroke(keyCode: CGKeyCode(kVK_Tab))
        case " ":
            return KeyStroke(keyCode: CGKeyCode(kVK_Space))
        default:
            return strokes[character]
        }
    }

    /// Key codes for keys that type printable characters (main typing area, not the keypad).
    private static let printableKeyCodes: [UInt16] = {
        var codes = Array(UInt16(0)...UInt16(50)).filter {
            $0 != UInt16(kVK_Return) && $0 != UInt16(kVK_Tab) && $0 != UInt16(kVK_Space)
        }
        codes.append(UInt16(kVK_JIS_Yen))
        codes.append(UInt16(kVK_JIS_Underscore))
        return codes
    }()

    /// Builds the map for the keyboard layout currently selected in macOS.
    /// Falls back to the ASCII-capable layout (e.g. when an input method like Pinyin is active),
    /// and finally to a built-in US layout.
    @MainActor
    static func current() -> KeyboardLayoutMap {
        if let map = fromInputSource(TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue()), !map.strokes.isEmpty {
            return map
        }
        if let map = fromInputSource(TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue()), !map.strokes.isEmpty {
            return map
        }
        return usANSI
    }

    private static func fromInputSource(_ source: TISInputSource?) -> KeyboardLayoutMap? {
        guard let source,
              let rawData = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else {
            return nil
        }
        let layoutData = Unmanaged<CFData>.fromOpaque(rawData).takeUnretainedValue() as Data

        // Modifier combinations in order of preference (fewest modifiers first).
        // UCKeyTranslate expects Carbon modifier bits shifted right by 8.
        let combos: [(shift: Bool, option: Bool, state: UInt32)] = [
            (false, false, 0),
            (true, false, UInt32(shiftKey >> 8) & 0xFF),
            (false, true, UInt32(optionKey >> 8) & 0xFF),
            (true, true, UInt32((shiftKey | optionKey) >> 8) & 0xFF),
        ]
        let keyboardType = UInt32(LMGetKbdType())

        var strokes: [Character: KeyStroke] = [:]
        layoutData.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress else { return }
            let layout = base.assumingMemoryBound(to: UCKeyboardLayout.self)

            for combo in combos {
                for keyCode in printableKeyCodes {
                    var deadKeyState: UInt32 = 0
                    var length = 0
                    var chars = [UniChar](repeating: 0, count: 4)
                    let status = UCKeyTranslate(
                        layout,
                        keyCode,
                        UInt16(kUCKeyActionDown),
                        combo.state,
                        keyboardType,
                        0,
                        &deadKeyState,
                        chars.count,
                        &length,
                        &chars
                    )
                    // Skip failures and dead keys (accents that wait for the next key).
                    guard status == noErr, deadKeyState == 0, length > 0 else { continue }
                    let string = String(utf16CodeUnits: chars, count: length)
                    guard string.count == 1, let character = string.first else { continue }
                    guard let scalar = character.unicodeScalars.first,
                          !CharacterSet.controlCharacters.contains(scalar) else { continue }
                    if strokes[character] == nil {
                        strokes[character] = KeyStroke(keyCode: CGKeyCode(keyCode), shift: combo.shift, option: combo.option)
                    }
                }
            }
        }
        return KeyboardLayoutMap(strokes: strokes)
    }

    /// Built-in US ANSI layout, used only if the system layout cannot be read.
    static let usANSI: KeyboardLayoutMap = {
        let plain: [(String, Int)] = [
            ("a", kVK_ANSI_A), ("b", kVK_ANSI_B), ("c", kVK_ANSI_C), ("d", kVK_ANSI_D), ("e", kVK_ANSI_E),
            ("f", kVK_ANSI_F), ("g", kVK_ANSI_G), ("h", kVK_ANSI_H), ("i", kVK_ANSI_I), ("j", kVK_ANSI_J),
            ("k", kVK_ANSI_K), ("l", kVK_ANSI_L), ("m", kVK_ANSI_M), ("n", kVK_ANSI_N), ("o", kVK_ANSI_O),
            ("p", kVK_ANSI_P), ("q", kVK_ANSI_Q), ("r", kVK_ANSI_R), ("s", kVK_ANSI_S), ("t", kVK_ANSI_T),
            ("u", kVK_ANSI_U), ("v", kVK_ANSI_V), ("w", kVK_ANSI_W), ("x", kVK_ANSI_X), ("y", kVK_ANSI_Y),
            ("z", kVK_ANSI_Z),
            ("1", kVK_ANSI_1), ("2", kVK_ANSI_2), ("3", kVK_ANSI_3), ("4", kVK_ANSI_4), ("5", kVK_ANSI_5),
            ("6", kVK_ANSI_6), ("7", kVK_ANSI_7), ("8", kVK_ANSI_8), ("9", kVK_ANSI_9), ("0", kVK_ANSI_0),
            ("-", kVK_ANSI_Minus), ("=", kVK_ANSI_Equal), ("[", kVK_ANSI_LeftBracket), ("]", kVK_ANSI_RightBracket),
            ("\\", kVK_ANSI_Backslash), (";", kVK_ANSI_Semicolon), ("'", kVK_ANSI_Quote), (",", kVK_ANSI_Comma),
            (".", kVK_ANSI_Period), ("/", kVK_ANSI_Slash), ("`", kVK_ANSI_Grave),
        ]
        let shifted: [(String, Int)] = [
            ("!", kVK_ANSI_1), ("@", kVK_ANSI_2), ("#", kVK_ANSI_3), ("$", kVK_ANSI_4), ("%", kVK_ANSI_5),
            ("^", kVK_ANSI_6), ("&", kVK_ANSI_7), ("*", kVK_ANSI_8), ("(", kVK_ANSI_9), (")", kVK_ANSI_0),
            ("_", kVK_ANSI_Minus), ("+", kVK_ANSI_Equal), ("{", kVK_ANSI_LeftBracket), ("}", kVK_ANSI_RightBracket),
            ("|", kVK_ANSI_Backslash), (":", kVK_ANSI_Semicolon), ("\"", kVK_ANSI_Quote), ("<", kVK_ANSI_Comma),
            (">", kVK_ANSI_Period), ("?", kVK_ANSI_Slash), ("~", kVK_ANSI_Grave),
        ]
        var strokes: [Character: KeyStroke] = [:]
        for (char, code) in plain {
            strokes[Character(char)] = KeyStroke(keyCode: CGKeyCode(code))
            if let upper = char.uppercased().first, upper != Character(char) {
                strokes[upper] = KeyStroke(keyCode: CGKeyCode(code), shift: true)
            }
        }
        for (char, code) in shifted {
            strokes[Character(char)] = KeyStroke(keyCode: CGKeyCode(code), shift: true)
        }
        return KeyboardLayoutMap(strokes: strokes)
    }()
}
