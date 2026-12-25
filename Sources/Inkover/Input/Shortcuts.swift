import AppKit
import InkoverCore

/// 키 하나와 보조 키. 한글 입력 중에도 같게 동작하도록 글자가 아니라 키 위치(ANSI)로 적는다.
struct Shortcut: Hashable, Codable {
    var keyCode: UInt16
    var modifiers: UInt

    init(_ keyCode: UInt16, _ flags: NSEvent.ModifierFlags = []) {
        self.keyCode = keyCode
        modifiers = flags.intersection(Self.relevant).rawValue
    }

    init?(event: NSEvent) {
        guard Self.keys[event.keyCode] != nil else { return nil }
        self.init(event.keyCode, event.modifierFlags)
    }

    static let relevant: NSEvent.ModifierFlags = [.command, .option, .control, .shift]
    var flags: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: modifiers) }

    /// `⌘` 나 `⌃` 가 있으면 메뉴 단축키로 넣는다. 나머지는 글자 입력과 겹치므로 캔버스가 받는다.
    var isMenuKey: Bool { !flags.isDisjoint(with: [.command, .control]) }

    /// 메뉴 단축키에 넣을 글자와 화면에 보일 이름
    private static let keys: [UInt16: (equivalent: String, label: String)] = {
        var keys: [UInt16: (String, String)] = [:]
        let letters: [(UInt16, String)] = [(0, "a"), (1, "s"), (2, "d"), (3, "f"), (4, "h"), (5, "g"), (6, "z"), (7, "x"), (8, "c"), (9, "v"),
                                           (11, "b"), (12, "q"), (13, "w"), (14, "e"), (15, "r"), (16, "y"), (17, "t"), (31, "o"), (32, "u"),
                                           (34, "i"), (35, "p"), (37, "l"), (38, "j"), (40, "k"), (45, "n"), (46, "m")]
        for (code, c) in letters { keys[code] = (c, c.uppercased()) }
        let others: [(UInt16, String)] = [(18, "1"), (19, "2"), (20, "3"), (21, "4"), (23, "5"), (22, "6"), (26, "7"), (28, "8"), (25, "9"), (29, "0"),
                                          (24, "="), (27, "-"), (30, "]"), (33, "["), (39, "'"), (41, ";"), (42, "\\"), (43, ","), (44, "/"),
                                          (47, "."), (50, "`")]
        for (code, c) in others { keys[code] = (c, c) }
        keys[36] = ("\r", "↩")
        keys[48] = ("\t", "⇥")
        keys[49] = (" ", "Space")
        keys[51] = ("\u{8}", "⌫")
        keys[123] = (String(Character(UnicodeScalar(NSLeftArrowFunctionKey)!)), "←")
        keys[124] = (String(Character(UnicodeScalar(NSRightArrowFunctionKey)!)), "→")
        keys[125] = (String(Character(UnicodeScalar(NSDownArrowFunctionKey)!)), "↓")
        keys[126] = (String(Character(UnicodeScalar(NSUpArrowFunctionKey)!)), "↑")
        return keys
    }()

    var keyEquivalent: String { Self.keys[keyCode]?.equivalent ?? "" }

    var label: String {
        var s = ""
        if flags.contains(.control) { s += "⌃" }
        if flags.contains(.option) { s += "⌥" }
        if flags.contains(.shift) { s += "⇧" }
        if flags.contains(.command) { s += "⌘" }
        return s + (Self.keys[keyCode]?.label ?? "?")
    }
}

/// 사용자가 단축키를 바꿀 수 있는 명령
enum AppCommand: String, CaseIterable, Identifiable {
    case selectWholeRegion, selectAllAnnotations
    case fitAndCropWhole, fitCropAndCopyWhole
    case rasterize, rotateClockwise, rotateCounterclockwise
    case toggleSnapping, toggleContentSnapping

    var id: String { rawValue }

    var title: String {
        switch self {
        case .selectWholeRegion: return "영역 전체 선택"
        case .selectAllAnnotations: return "주석 전체 선택"
        case .fitAndCropWhole: return "전체에서 맞춰 자르기"
        case .fitCropAndCopyWhole: return "전체에서 맞춰 자르고 복사"
        case .rasterize: return "병합"
        case .rotateClockwise: return "시계 방향으로 회전"
        case .rotateCounterclockwise: return "반시계 방향으로 회전"
        case .toggleSnapping: return "다른 주석에 맞추기"
        case .toggleContentSnapping: return "내용물 경계에 맞추기"
        }
    }

    /// 설정 창에서 이름 아래에 보일 설명
    var detail: String? {
        switch self {
        case .fitAndCropWhole: return "이미지 전체를 영역으로 잡고 안쪽 경계에 맞춘 뒤 자른다"
        case .fitCropAndCopyWhole: return "위 동작 뒤에 결과 이미지를 클립보드에 복사한다"
        case .selectWholeRegion: return "이어서 A 로 맞추고 ↩ 로 자를 수 있다"
        default: return nil
        }
    }

    var isWorkflow: Bool { self == .fitAndCropWhole || self == .fitCropAndCopyWhole }

    var defaultShortcut: Shortcut? {
        switch self {
        case .selectWholeRegion: return Shortcut(0, .command)
        case .selectAllAnnotations: return Shortcut(0, [.command, .option])
        case .fitAndCropWhole, .fitCropAndCopyWhole: return nil
        case .rasterize: return Shortcut(15, [.command, .shift])
        case .rotateClockwise: return Shortcut(15, .command)
        case .rotateCounterclockwise: return Shortcut(37, .command)
        case .toggleSnapping: return Shortcut(41, .command)
        case .toggleContentSnapping: return Shortcut(41, [.command, .shift])
        }
    }

    /// 메뉴 항목이 보낼 메시지. 대상 없이 보내 글자 입력창 → 캔버스 → 앱 순서로 처리한다.
    var action: Selector {
        switch self {
        // 글자를 입력하는 중에는 입력창이 "전체 선택"을 글자 전체 선택으로 받는다.
        case .selectWholeRegion: return #selector(NSText.selectAll(_:))
        case .selectAllAnnotations: return #selector(CanvasView.selectAllAnnotations(_:))
        case .fitAndCropWhole: return #selector(CanvasView.fitAndCropWhole(_:))
        case .fitCropAndCopyWhole: return #selector(CanvasView.fitCropAndCopyWhole(_:))
        case .rasterize: return #selector(CanvasView.rasterize(_:))
        case .rotateClockwise: return #selector(CanvasView.rotateClockwise(_:))
        case .rotateCounterclockwise: return #selector(CanvasView.rotateCounterclockwise(_:))
        case .toggleSnapping: return #selector(AppDelegate.toggleSnapping(_:))
        case .toggleContentSnapping: return #selector(AppDelegate.toggleContentSnapping(_:))
        }
    }
}

/// 사용자가 정한 단축키. 바꾼 것만 저장하고 나머지는 기본값을 쓴다.
@MainActor
final class ShortcutStore: ObservableObject {
    static let shared = ShortcutStore()
    static let changed = Notification.Name("InkoverShortcutsChanged")

    private let defaults: UserDefaults
    private let key = "shortcuts"
    @Published private(set) var custom: [String: Shortcut?] = [:]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: key), let saved = try? JSONDecoder().decode([String: Shortcut?].self, from: data) {
            custom = saved
        }
    }

    func shortcut(for command: AppCommand) -> Shortcut? {
        if let value = custom[command.rawValue] { return value }
        return command.defaultShortcut
    }

    /// 단축키가 이 명령에 걸려 있는지
    func command(for shortcut: Shortcut) -> AppCommand? { AppCommand.allCases.first { self.shortcut(for: $0) == shortcut } }

    enum Conflict: Equatable {
        /// 바꿀 수 없는 키 (복사, 붙여넣기, 전역 단축키, 도구 키 등)
        case reserved(String)
        /// 다른 명령이 쓰고 있다. 배정하면 그쪽은 비워진다.
        case taken(AppCommand)
    }

    func conflict(_ shortcut: Shortcut, for command: AppCommand) -> Conflict? {
        if let name = Self.reserved[shortcut] { return .reserved(name) }
        if !shortcut.isMenuKey, shortcut.flags.isDisjoint(with: [.option]),
           let built = KeyMap.command(for: shortcut.keyCode, KeyContext(shift: shortcut.flags.contains(.shift))) {
            return .reserved("기본 키 (\(Self.describe(built)))")
        }
        if let other = self.command(for: shortcut), other != command { return .taken(other) }
        return nil
    }

    /// 배정한다. 다른 명령이 쓰던 키면 그쪽을 비운다. 바꿀 수 없는 키면 false
    @discardableResult
    func set(_ shortcut: Shortcut?, for command: AppCommand) -> Bool {
        if let shortcut {
            switch conflict(shortcut, for: command) {
            case .reserved: return false
            case .taken(let other): custom[other.rawValue] = .some(nil)
            case nil: break
            }
        }
        custom[command.rawValue] = .some(shortcut)
        save()
        return true
    }

    func resetAll() {
        custom = [:]
        save()
    }

    private func save() {
        defaults.set(try? JSONEncoder().encode(custom), forKey: key)
        NotificationCenter.default.post(name: Self.changed, object: self)
    }

    /// 앱이 고정해 쓰는 키
    static let reserved: [Shortcut: String] = [
        Shortcut(8, .command): "복사", Shortcut(9, .command): "붙여넣기", Shortcut(9, [.command, .option]): "옆에 붙이기",
        Shortcut(7, .command): "오려두기", Shortcut(6, .command): "실행 취소", Shortcut(6, [.command, .shift]): "다시 실행",
        Shortcut(1, .command): "저장", Shortcut(13, .command): "닫기", Shortcut(12, .command): "종료", Shortcut(31, .command): "열기",
        Shortcut(4, .command): "가리기", Shortcut(2, .command): "복제", Shortcut(24, .command): "확대", Shortcut(27, .command): "축소",
        Shortcut(29, .command): "실제 크기", Shortcut(25, .command): "창에 맞추기", Shortcut(0, [.control, .shift, .command]): "클립보드 이미지 열기 (전역)",
        Shortcut(43, .command): "단축키 설정",
    ]

    private static func describe(_ command: KeyCommand) -> String {
        switch command {
        case .choose(let tool): return tool.name
        case .color: return "색"
        case .move: return "옮기기"
        case .resize: return "크기"
        case .delete: return "지우기"
        case .cancel: return "취소"
        case .fit: return "맞춤"
        case .toggleBackdrop: return "배경"
        case .hold: return "자"
        case .copyColor, .copyTextColor: return "색 복사"
        default: return "편집"
        }
    }
}
