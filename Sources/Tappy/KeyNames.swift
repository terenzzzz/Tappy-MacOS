import Carbon.HIToolbox
import CoreGraphics

enum KeyNames {
    static func name(for keyCode: Int) -> String {
        if let mapped = map[keyCode] {
            return mapped
        }
        return "Key\(keyCode)"
    }

    /// Modifier-only key codes (L/R Cmd/Shift/Opt/Ctrl, Fn, Caps).
    static let modifierKeyCodes: Set<Int> = [54, 55, 56, 57, 58, 59, 60, 61, 62, 63]

    static func isModifier(_ keyCode: Int) -> Bool {
        modifierKeyCodes.contains(keyCode)
    }

    /// Build a stable id + display name for a shortcut chord.
    /// Modifier order follows macOS: ⌃⌥⇧⌘
    static func combo(flags: CGEventFlags, keyCode: Int) -> (id: String, name: String)? {
        guard !isModifier(keyCode) else { return nil }

        var mask = 0
        var parts: [String] = []
        if flags.contains(.maskControl) {
            mask |= 1
            parts.append("⌃")
        }
        if flags.contains(.maskAlternate) {
            mask |= 2
            parts.append("⌥")
        }
        if flags.contains(.maskShift) {
            mask |= 4
            parts.append("⇧")
        }
        if flags.contains(.maskCommand) {
            mask |= 8
            parts.append("⌘")
        }

        // Require Cmd / Ctrl / Opt — Shift alone is normal typing.
        let primary = mask & (1 | 2 | 8)
        guard primary != 0 else { return nil }

        let id = "\(mask)-\(keyCode)"
        let name = parts.joined() + name(for: keyCode)
        return (id, name)
    }

    private static let map: [Int: String] = [
        kVK_ANSI_A: "A",
        kVK_ANSI_B: "B",
        kVK_ANSI_C: "C",
        kVK_ANSI_D: "D",
        kVK_ANSI_E: "E",
        kVK_ANSI_F: "F",
        kVK_ANSI_G: "G",
        kVK_ANSI_H: "H",
        kVK_ANSI_I: "I",
        kVK_ANSI_J: "J",
        kVK_ANSI_K: "K",
        kVK_ANSI_L: "L",
        kVK_ANSI_M: "M",
        kVK_ANSI_N: "N",
        kVK_ANSI_O: "O",
        kVK_ANSI_P: "P",
        kVK_ANSI_Q: "Q",
        kVK_ANSI_R: "R",
        kVK_ANSI_S: "S",
        kVK_ANSI_T: "T",
        kVK_ANSI_U: "U",
        kVK_ANSI_V: "V",
        kVK_ANSI_W: "W",
        kVK_ANSI_X: "X",
        kVK_ANSI_Y: "Y",
        kVK_ANSI_Z: "Z",
        kVK_ANSI_0: "0",
        kVK_ANSI_1: "1",
        kVK_ANSI_2: "2",
        kVK_ANSI_3: "3",
        kVK_ANSI_4: "4",
        kVK_ANSI_5: "5",
        kVK_ANSI_6: "6",
        kVK_ANSI_7: "7",
        kVK_ANSI_8: "8",
        kVK_ANSI_9: "9",
        kVK_ANSI_Equal: "=",
        kVK_ANSI_Minus: "-",
        kVK_ANSI_RightBracket: "]",
        kVK_ANSI_LeftBracket: "[",
        kVK_ANSI_Quote: "'",
        kVK_ANSI_Semicolon: ";",
        kVK_ANSI_Backslash: "\\",
        kVK_ANSI_Comma: ",",
        kVK_ANSI_Slash: "/",
        kVK_ANSI_Period: ".",
        kVK_ANSI_Grave: "`",
        kVK_Space: "Space",
        kVK_Return: "Return",
        kVK_Tab: "Tab",
        kVK_Delete: "Delete",
        kVK_Escape: "Escape",
        kVK_Command: "⌘",
        kVK_Shift: "⇧",
        kVK_CapsLock: "Caps",
        kVK_Option: "⌥",
        kVK_Control: "⌃",
        kVK_RightCommand: "⌘R",
        kVK_RightShift: "⇧R",
        kVK_RightOption: "⌥R",
        kVK_RightControl: "⌃R",
        kVK_Function: "Fn",
        kVK_F1: "F1",
        kVK_F2: "F2",
        kVK_F3: "F3",
        kVK_F4: "F4",
        kVK_F5: "F5",
        kVK_F6: "F6",
        kVK_F7: "F7",
        kVK_F8: "F8",
        kVK_F9: "F9",
        kVK_F10: "F10",
        kVK_F11: "F11",
        kVK_F12: "F12",
        kVK_F13: "F13",
        kVK_F14: "F14",
        kVK_F15: "F15",
        kVK_F16: "F16",
        kVK_F17: "F17",
        kVK_F18: "F18",
        kVK_F19: "F19",
        kVK_F20: "F20",
        kVK_VolumeUp: "Vol+",
        kVK_VolumeDown: "Vol-",
        kVK_Mute: "Mute",
        kVK_Help: "Help",
        kVK_Home: "Home",
        kVK_PageUp: "PgUp",
        kVK_ForwardDelete: "FwdDel",
        kVK_End: "End",
        kVK_PageDown: "PgDn",
        kVK_LeftArrow: "←",
        kVK_RightArrow: "→",
        kVK_DownArrow: "↓",
        kVK_UpArrow: "↑",
        kVK_ANSI_KeypadDecimal: "Num.",
        kVK_ANSI_KeypadMultiply: "Num*",
        kVK_ANSI_KeypadPlus: "Num+",
        kVK_ANSI_KeypadClear: "NumClear",
        kVK_ANSI_KeypadDivide: "Num/",
        kVK_ANSI_KeypadEnter: "NumEnter",
        kVK_ANSI_KeypadMinus: "Num-",
        kVK_ANSI_KeypadEquals: "Num=",
        kVK_ANSI_Keypad0: "Num0",
        kVK_ANSI_Keypad1: "Num1",
        kVK_ANSI_Keypad2: "Num2",
        kVK_ANSI_Keypad3: "Num3",
        kVK_ANSI_Keypad4: "Num4",
        kVK_ANSI_Keypad5: "Num5",
        kVK_ANSI_Keypad6: "Num6",
        kVK_ANSI_Keypad7: "Num7",
        kVK_ANSI_Keypad8: "Num8",
        kVK_ANSI_Keypad9: "Num9"
    ]
}
