import CoreGraphics
import InkoverCore

/// 누르고 있는 동안 마우스 위치에 보여 주고, 클릭하면 남기는 것
enum Probe: Equatable {
    case ruler(RulerAxis)
    case guide(vertical: Bool)
}

enum RulerAxis: CaseIterable {
    case horizontal, vertical, both
    /// 잴 방향. true 면 세로
    var directions: [Bool] { self == .both ? [false, true] : [self == .vertical] }
}

/// 키보드로 내리는 명령
enum KeyCommand: Equatable {
    case cancel, crop, fit, delete
    /// ⇧A: 영역을 맞추기 전으로
    case unfit
    /// 선택한 주석을 포인트 단위로 옮긴다.
    case move(CGFloat, CGFloat)
    case resize(CGFloat)
    case color(InkColor)
    /// 선택한 번호에 숫자 하나를 친다.
    case number(Int)
    /// 스포트라이트 바깥의 어둡기
    case dim(Int)
    /// 얹은 이미지를 반투명하게 하거나 되돌린다.
    case toggleOpacity
    case toggleBackdrop
    case choose(Tool)
    // 영역은 픽셀 단위로 다룬다.
    case moveRegion(CGFloat, CGFloat)
    case resizeRegion(CGFloat, CGFloat)
    case growRegion(CGFloat)
    case copyAverageColor
    case copyColor, copyTextColor
    case hold(Probe)
}

/// 키를 누른 때의 상황
struct KeyContext {
    var shift = false
    var option = false
    var command = false
    var hasRegion = false
    /// 하나라도 선택했는지와, 하나만 선택했을 때의 종류
    var hasSelection = false
    var selected: Annotation.Kind?
}

/// 키를 지금 상황에 맞는 명령으로 바꾼다. 먼저 처리할 수 있는 쪽이 가져간다: 선택한 주석 → 영역 → 공통
/// 글자 입력 중에는 입력창이 키를 받으므로 여기까지 오지 않는다.
enum KeyMap {
    /// 한글 입력 상태에서도 동작하도록 글자가 아니라 키 위치(ANSI)로 구분한다.
    static func command(for code: UInt16, _ c: KeyContext = KeyContext()) -> KeyCommand? {
        if c.command {
            guard c.hasRegion, !c.option, let (dx, dy) = arrow(code) else { return nil }
            return .resizeRegion(dx * c.step, dy * c.step)
        }
        if c.option {
            switch code {
            case 1: return .hold(.guide(vertical: true)) // S
            case 2: return .hold(.guide(vertical: false)) // D
            default: return nil
            }
        }
        return c.selected.flatMap { object($0, code) } ?? (c.hasRegion ? region(code, c) : nil) ?? common(code, c)
    }

    /// 0~9 키의 위치
    private static let digits: [UInt16] = [29, 18, 19, 20, 21, 23, 22, 26, 28, 25]

    private static func arrow(_ code: UInt16) -> (CGFloat, CGFloat)? {
        switch code {
        case 123: return (-1, 0)
        case 124: return (1, 0)
        case 125: return (0, 1)
        case 126: return (0, -1)
        default: return nil
        }
    }

    private static func object(_ kind: Annotation.Kind, _ code: UInt16) -> KeyCommand? {
        guard let digit = digits.firstIndex(of: code) else { return nil }
        switch kind {
        case .number: return .number(digit)
        case .spotlight: return digit > 0 ? .dim(digit) : nil
        case .image: return digit == 5 ? .toggleOpacity : nil
        default: return nil
        }
    }

    private static func region(_ code: UInt16, _ c: KeyContext) -> KeyCommand? {
        if let (dx, dy) = arrow(code) { return .moveRegion(dx * c.step, dy * c.step) }
        switch code {
        case 36, 76: return .crop // ↩
        case 0: return c.shift ? .unfit : .fit // A, ⇧A
        case 8: return .copyAverageColor // C
        case 51, 117: return .choose(.draw(.erase)) // ⌫
        case 33: return .growRegion(-c.step) // [
        case 30: return .growRegion(c.step) // ]
        default: return nil
        }
    }

    private static func common(_ code: UInt16, _ c: KeyContext) -> KeyCommand? {
        if let (dx, dy) = arrow(code) {
            return c.hasSelection ? .move(dx * c.step, dy * c.step) : .hold(.ruler(dy == 0 ? .horizontal : .vertical))
        }
        switch code {
        case 53: return .cancel // esc
        case 51, 117: return .delete
        case 3: return .fit // F
        case 40: return .toggleBackdrop // K
        case 48: return c.shift ? .copyTextColor : .copyColor // tab
        case 33: return .resize(-1) // [
        case 30: return .resize(1) // ]
        default:
            if let digit = digits.firstIndex(of: code) {
                return InkColor.presets.indices.contains(digit - 1) ? .color(InkColor.presets[digit - 1].color) : nil
            }
            return Tool.allCases.first { $0.key.code == code }.map(KeyCommand.choose)
        }
    }
}

private extension KeyContext {
    var step: CGFloat { shift ? 10 : 1 }
}
