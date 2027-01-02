import AppKit
import Carbon.HIToolbox

enum Shortcut: UInt32, CaseIterable, Codable {
    // Raw values are saved in preferences and used as Carbon hot key IDs.
    case capture = 1, full = 5, scroll = 6, record = 7
    case pinClipboard = 2, togglePins = 3, pickColor = 4

    var title: String {
        switch self {
        case .capture: "区域截图"
        case .full: "全屏截图"
        case .scroll: "长截图"
        case .record: "录屏"
        case .pinClipboard: "剪贴板贴图"
        case .togglePins: "显示或隐藏全部贴图"
        case .pickColor: "拾色器"
        }
    }
}

struct KeyCombo: Hashable, Codable {
    let code: UInt32
    let mask: UInt32

    private typealias Modifier = (bit: Int, flag: NSEvent.ModifierFlags, symbol: String)
    private static let modifierMap: [Modifier] = [
        (controlKey, .control, "⌃"), (optionKey, .option, "⌥"),
        (shiftKey, .shift, "⇧"), (cmdKey, .command, "⌘")
    ]
    private static let functionKeys: [Int] = [
        kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
        kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20
    ]
    // Fallback names for the ANSI key codes. Display labels are translated
    // through the active keyboard layout so Dvorak/AZERTY users see the
    // character their physical key actually produces.
    private static let names: [UInt32: String] = {
        var names = [UInt32: String]()
        for (i, key) in functionKeys.enumerated() { names[UInt32(key)] = "F" + String(i + 1) }
        let ansi = ["A","S","D","F","H","G","Z","X","C","V","§","B","Q","W","E","R","Y","T",
                    "1","2","3","4","6","5","=","9","7","-","8","0","]","O","U","[","I","P","↩",
                    "L","J","'","K",";","\\",",","/","N","M",".","⇥","空格","`"]
        for (i, key) in ansi.enumerated() { names[UInt32(i)] = key }
        names[UInt32(kVK_LeftArrow)] = "←"
        names[UInt32(kVK_RightArrow)] = "→"
        names[UInt32(kVK_UpArrow)] = "↑"
        names[UInt32(kVK_DownArrow)] = "↓"
        return names
    }()

    private static let specialNames: [UInt32: String] = [
        UInt32(kVK_Return): "↩", UInt32(kVK_Tab): "⇥", UInt32(kVK_Space): "空格",
        UInt32(kVK_LeftArrow): "←", UInt32(kVK_RightArrow): "→",
        UInt32(kVK_UpArrow): "↑", UInt32(kVK_DownArrow): "↓"
    ]

    final class LayoutCache: @unchecked Sendable {
        private let lock = NSLock()
        private var sourceID = ""
        private var values: [KeyCombo: String] = [:]

        func name(for combo: KeyCombo, in sources: [TISInputSource]) -> String? {
            lock.lock()
            defer { lock.unlock() }
            for source in sources {
                guard let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { continue }
                let id = TISGetInputSourceProperty(source, kTISPropertyInputSourceID).map {
                    Unmanaged<CFString>.fromOpaque($0).takeUnretainedValue() as String
                } ?? ""
                if id != sourceID {
                    sourceID = id
                    values.removeAll(keepingCapacity: true)
                }
                if let cached = values[combo] { return cached }
                let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data
                guard let translated = Self.translate(data, combo: combo) else { continue }
                values[combo] = translated
                return translated
            }
            return nil
        }

        private static func translate(_ data: Data, combo: KeyCombo) -> String? {
            guard let code = UInt16(exactly: combo.code) else { return nil }
            // Russian and Dvorak-QWERTY Command switch layouts while Command
            // is held. Keep Shift and Option separate from the base menu key.
            let command = (combo.mask & UInt32(cmdKey)) >> 8
            let text: String? = data.withUnsafeBytes { raw in
                guard let layout = raw.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return nil }
                var deadKeyState: UInt32 = 0
                var characters = [UniChar](repeating: 0, count: 8)
                var length = 0
                let status = UCKeyTranslate(layout, code, UInt16(kUCKeyActionDisplay), command,
                                            UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask),
                                            &deadKeyState, characters.count, &length, &characters)
                guard status == noErr, length > 0 else { return nil }
                return String(utf16CodeUnits: characters, count: length)
            }
            guard let text, !text.isEmpty,
                  text.unicodeScalars.allSatisfy({ $0.value >= 32 && $0.value != 127 }) else { return nil }
            return text
        }
    }

    private static let layoutCache = LayoutCache()

    private var layoutName: String? {
        Self.layoutCache.name(for: self, in: [
            TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
            TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue()
        ].compactMap { $0 })
    }

    init(code: UInt32, mask: UInt32) {
        self.code = code
        self.mask = mask
    }

    init?(_ event: NSEvent) {
        let code = UInt32(event.keyCode)
        guard Self.names[code] != nil else { return nil }
        var mask = 0
        for modifier in Self.modifierMap where event.modifierFlags.contains(modifier.flag) {
            mask |= modifier.bit
        }
        guard mask & ~shiftKey != 0 || Self.functionKeys.contains(Int(code)) else { return nil }
        self.init(code: code, mask: UInt32(mask))
    }

    private var modifiers: [Modifier] {
        Self.modifierMap.filter { mask & UInt32($0.bit) != 0 }
    }

    var label: String {
        let name = Self.specialNames[code] ?? layoutName?.uppercased() ?? Self.names[code] ?? "?"
        return modifiers.map(\.symbol).joined() + name
    }

    var menuModifiers: NSEvent.ModifierFlags {
        NSEvent.ModifierFlags(modifiers.map(\.flag))
    }

    // AppKit draws the shortcut column from key characters, not the display labels.
    var menuKeyEquivalent: String {
        switch Int(code) {
        case kVK_Return: return "\r"
        case kVK_Tab: return "\t"
        case kVK_Space: return " "
        case kVK_LeftArrow: return String(NSEvent.SpecialKey.leftArrow.unicodeScalar)
        case kVK_RightArrow: return String(NSEvent.SpecialKey.rightArrow.unicodeScalar)
        case kVK_UpArrow: return String(NSEvent.SpecialKey.upArrow.unicodeScalar)
        case kVK_DownArrow: return String(NSEvent.SpecialKey.downArrow.unicodeScalar)
        default:
            if let index = Self.functionKeys.firstIndex(of: Int(code)) {
                return String(UnicodeScalar(NSF1FunctionKey + index)!)
            }
            return layoutName?.lowercased() ?? Self.names[code]?.lowercased() ?? ""
        }
    }

    var reserved: Bool {
        guard mask == cmdKey || mask == cmdKey | shiftKey else { return false }
        return isReserved(commandKey: layoutName ?? Self.names[code] ?? "")
    }

    func isReserved(commandKey: String) -> Bool {
        switch Int(mask) {
        case cmdKey:
            if code == kVK_Tab || code == kVK_Space { return true }
            return ["q", "w", "s", "c", "x", "v", "a", "z", "o", "p", "h", "k", "m",
                    ",", "1", "0", "-", "="].contains(commandKey.lowercased())
        case cmdKey | shiftKey:
            // On AZERTY the physical screenshot keys produce punctuation without Shift.
            return [kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5].contains(Int(code))
                || ["z", "3", "4", "5"].contains(commandKey.lowercased())
        default: return false
        }
    }
}

struct ShortcutSettings: Codable, Equatable {
    // Older builds use this marker to leave an unassigned picker shortcut alone.
    private var schemaVersion = 2
    var values: [Shortcut: KeyCombo]
    var enabled = true
    var disabled: Set<Shortcut> = []

    static let standard = ShortcutSettings(values: [
        .capture: kVK_ANSI_2,
        .pinClipboard: kVK_ANSI_3
    ].mapValues { KeyCombo(code: UInt32($0), mask: UInt32(controlKey | cmdKey)) })

    init(values: [Shortcut: KeyCombo]) {
        self.values = values
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        values = try container.decode([Shortcut: KeyCombo].self, forKey: .values)
        // Earlier versions stored just the assigned keys, including custom and cleared bindings.
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        disabled = try container.decodeIfPresent(Set<Shortcut>.self, forKey: .disabled) ?? []
    }

    func activeCombo(for action: Shortcut) -> KeyCombo? {
        enabled && !disabled.contains(action) ? values[action] : nil
    }

    static func load(_ store: UserDefaults = .standard) -> Self {
        if let data = store.data(forKey: "globalShortcuts"),
           let saved = try? JSONDecoder().decode(Self.self, from: data) { return saved }
        // Import any previous choice as individual bindings, without keeping a preset picker.
        let mask: Int
        switch store.integer(forKey: "hotKeys") {
        case 1: mask = controlKey | shiftKey
        case 2: mask = optionKey | shiftKey
        case 3: return Self(values: [:])
        default: return .standard
        }
        return Self(values: standard.values.mapValues { KeyCombo(code: $0.code, mask: UInt32(mask)) })
    }

    func save(_ store: UserDefaults = .standard) {
        store.set(try? JSONEncoder().encode(self), forKey: "globalShortcuts")
    }

    func conflict(_ key: KeyCombo, for action: Shortcut) -> String? {
        if key.reserved { return "与常用命令冲突，请换一组快捷键" }
        if let other = values.first(where: { $0.key != action && !disabled.contains($0.key) && $0.value == key }) {
            return "已用于「\(other.key.title)」"
        }
        return nil
    }
}

final class HotKeys {
    private var refs = [EventHotKeyRef]()
    private var handler: EventHandlerRef?
    private let signature: OSType = 0x4F72656F
    var trigger: ((Shortcut) -> Void)?
    private var escapeRef: EventHotKeyRef?
    private var escapeDown = false
    var onEscape: (() -> Void)?

    init() {
        var types = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        InstallEventHandler(GetApplicationEventTarget(), { _, event, data in
            guard let data, let event else { return OSStatus(eventNotHandledErr) }
            let keys = Unmanaged<HotKeys>.fromOpaque(data).takeUnretainedValue()
            var id = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                           nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard status == noErr, id.signature == keys.signature else { return OSStatus(eventNotHandledErr) }
            let pressed = GetEventKind(event) == UInt32(kEventHotKeyPressed)
            if id.id == 0 {
                // Don't cascade through stacked pins if the user holds Escape down.
                let wasDown = keys.escapeDown
                keys.escapeDown = pressed
                if !pressed && wasDown && keys.escapeRef != nil { keys.onEscape?() }
            } else if pressed, let action = Shortcut(rawValue: id.id) {
                keys.trigger?(action)
            }
            return noErr
        }, types.count, &types, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    // Temporary global Escape for a hovered pin or live scrolling. The
    // underlying app can have focus without a global keyboard monitor.
    func enableEscape(_ enabled: Bool) {
        guard enabled != (escapeRef != nil) else { return }
        escapeDown = false
        if let escapeRef {
            UnregisterEventHotKey(escapeRef)
            self.escapeRef = nil
        } else if handler != nil {
            let id = EventHotKeyID(signature: signature, id: 0)
            var ref: EventHotKeyRef?
            if RegisterEventHotKey(UInt32(kVK_Escape), 0, id, GetApplicationEventTarget(),
                                   UInt32(kEventHotKeyExclusive), &ref) == noErr {
                escapeRef = ref
            }
        }
    }

    func bind(_ settings: ShortcutSettings) -> [Shortcut] {
        refs.forEach { UnregisterEventHotKey($0) }
        refs.removeAll()
        var unavailable = [Shortcut]()
        for action in Shortcut.allCases {
            guard let key = settings.activeCombo(for: action) else { continue }
            // Existing preferences can predate the current keyboard layout.
            guard !key.reserved else { unavailable.append(action); continue }
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: signature, id: action.rawValue)
            if handler != nil, RegisterEventHotKey(key.code, key.mask, id, GetApplicationEventTarget(), UInt32(kEventHotKeyExclusive), &ref) == noErr,
               let ref { refs.append(ref) }
            else { unavailable.append(action) }
        }
        return unavailable
    }

    deinit {
        if let escapeRef { UnregisterEventHotKey(escapeRef) }
        refs.forEach { UnregisterEventHotKey($0) }
        if let handler { RemoveEventHandler(handler) }
    }
}
