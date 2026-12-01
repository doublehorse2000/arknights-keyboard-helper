import AppKit
import Carbon
import Foundation

enum Scope: String, CaseIterable, Codable, Identifiable {
    case anywhere = "所有画面"
    case menu = "菜单"
    case battle = "战斗"
    case selected = "选中干员"
    var id: Self { self }
}

enum Builtin: String, CaseIterable, Codable, Identifiable {
    case back = "返回 / 暂停"
    case speed = "切换倍速"
    case retreat = "撤退干员"
    case skill = "释放技能"

    var id: Self { self }

    var description: String {
        switch self {
        case .back: return "菜单返回，战斗暂停或继续，结算确认。"
        case .speed: return "在战斗中切换 1× 与 2×。"
        case .retreat: return "撤退当前选中的已部署干员。"
        case .skill: return "释放当前选中干员的已就绪技能。"
        }
    }

    var defaultKey: Shortcut {
        switch self {
        case .back: return Shortcut(code: 53, modifiers: 0, label: "Esc")
        case .speed: return Shortcut(code: 49, modifiers: 0, label: "空格")
        case .retreat: return Shortcut(code: 12, modifiers: 0, label: "Q")
        case .skill: return Shortcut(code: 14, modifiers: 0, label: "E")
        }
    }
}

struct Shortcut: Codable, Equatable {
    let code: UInt32
    let modifiers: UInt32
    let label: String

    var identity: UInt64 { UInt64(modifiers) << 32 | UInt64(code) }

    init(code: UInt32, modifiers: UInt32, label: String) {
        self.code = code
        self.modifiers = modifiers
        self.label = label
    }

    init(event: NSEvent) {
        var modifiers: UInt32 = 0
        var prefix = ""
        for (flag, carbon, glyph) in [(NSEvent.ModifierFlags.control, controlKey, "⌃"),
                                      (.option, optionKey, "⌥"), (.shift, shiftKey, "⇧"),
                                      (.command, cmdKey, "⌘")] where event.modifierFlags.contains(flag) {
            modifiers |= UInt32(carbon)
            prefix += glyph
        }
        let names: [UInt16: String] = [36: "Return", 48: "Tab", 49: "空格", 51: "Delete",
                                       53: "Esc", 76: "Enter", 123: "←", 124: "→", 125: "↓", 126: "↑"]
        let functionKeys: [UInt16] = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111]
        let characters = event.charactersIgnoringModifiers?.uppercased() ?? ""
        let display = names[event.keyCode] ?? functionKeys.firstIndex(of: event.keyCode).map { "F\($0 + 1)" }
            ?? (characters.first?.isLetter == true || characters.first?.isNumber == true
                ? characters : "按键 \(event.keyCode)")
        self.init(code: UInt32(event.keyCode), modifiers: modifiers, label: prefix + display)
    }
}

struct SmartBinding: Codable, Identifiable {
    var action: Builtin
    var key: Shortcut?
    var id: Builtin { action }
}

struct ClickBinding: Codable, Identifiable {
    var id = UUID()
    var name = ""
    var key: Shortcut?
    var scope: Scope = .battle
    var x: Double?
    var y: Double?

    var point: CGPoint? {
        guard let x, let y, (0...1).contains(x), (0...1).contains(y) else { return nil }
        return CGPoint(x: x, y: y)
    }
}

struct Configuration: Codable {
    var enabled = true
    var smart = Builtin.allCases.map { SmartBinding(action: $0, key: $0.defaultKey) }
    var custom: [ClickBinding] = []

    var shortcuts: [Shortcut] {
        smart.compactMap(\.key) + custom.filter { $0.point != nil }.compactMap(\.key)
    }
}
