import CoreGraphics
import InkoverCore

/// 키보드로 내리는 명령
enum KeyCommand: Equatable {
    case cancel, crop, fit, delete
    /// 포인트 단위 이동
    case move(CGFloat, CGFloat)
    case resize(CGFloat)
    case color(InkColor)
    case choose(Tool)
}

/// 키를 지금 상황에 맞는 명령으로 바꾼다. 먼저 처리할 수 있는 쪽이 가져간다.
/// 글자 입력 중에는 입력창이 키를 받으므로 여기까지 오지 않는다.
enum KeyMap {
    /// 한글 입력 상태에서도 동작하도록 글자가 아니라 키 위치(ANSI)로 구분한다.
    static func command(for code: UInt16, shift: Bool, hasRegion: Bool) -> KeyCommand? {
        (hasRegion ? region(code) : nil) ?? common(code, shift)
    }

    private static func region(_ code: UInt16) -> KeyCommand? {
        switch code {
        case 36, 76: return .crop // ↩
        case 0: return .fit // A
        default: return nil
        }
    }

    private static func common(_ code: UInt16, _ shift: Bool) -> KeyCommand? {
        let step: CGFloat = shift ? 10 : 1
        switch code {
        case 53: return .cancel // esc
        case 51, 117: return .delete
        case 3: return .fit // F
        case 123: return .move(-step, 0)
        case 124: return .move(step, 0)
        case 125: return .move(0, step)
        case 126: return .move(0, -step)
        case 33: return .resize(-1) // [
        case 30: return .resize(1) // ]
        default:
            let digits: [UInt16] = [18, 19, 20, 21, 23, 22, 26]
            if let i = digits.firstIndex(of: code) { return .color(InkColor.presets[i].color) }
            return Tool.allCases.first { $0.key.code == code }.map(KeyCommand.choose)
        }
    }
}
