import AppKit
import InkoverCore

/// 마우스 모양. 무엇을 할 수 있는지를 보여 준다.
enum CursorShape: Equatable {
    case arrow, crosshair, text
    /// 잡아서 옮길 수 있음, 옮기는 중
    case grab, grabbing
    case copy
    /// 변이나 모서리를 끌어 크기를 바꿈. 값은 중심에서 본 방향(-1, 0, 1)
    case resize(x: Int, y: Int)

    /// 누르면 일어날 일에 맞는 모양
    init(_ target: PressTarget, tool: Tool, center: (Annotation.ID) -> CGPoint?) {
        switch target {
        case .handle(let id, let handle):
            switch handle.role {
            case .box:
                // 그린 방향에 따라 start 가 오른쪽일 수 있으므로 손잡이가 중심의 어느 쪽인지로 정한다.
                guard let c = center(id) else { self = .crosshair; return }
                func side(_ v: CGFloat, _ c: CGFloat) -> Int { abs(v - c) < 0.5 ? 0 : v < c ? -1 : 1 }
                self = .resize(x: side(handle.position.x, c.x), y: side(handle.position.y, c.y))
            case .start, .end, .bend, .tail, .lens:
                self = .crosshair
            }
        case .region(.inside), .move:
            self = .grab
        case .region(.edge(let x, let y)):
            func side(_ e: Annotation.Handle.Edge?) -> Int { e == nil ? 0 : e == .start ? -1 : 1 }
            self = .resize(x: side(x), y: side(y))
        case .duplicate:
            self = .copy
        case .editText:
            self = .text
        case .toggle, .newRegion:
            self = .arrow
        case .marquee:
            self = .crosshair
        case .draw(let kind):
            self = kind == .text ? .text : .crosshair
        }
    }

    var nsCursor: NSCursor {
        switch self {
        case .arrow: return .arrow
        case .crosshair: return .crosshair
        case .text: return .iBeam
        case .grab: return .openHand
        case .grabbing: return .closedHand
        case .copy: return .dragCopy
        case .resize(let x, let y):
            // macOS 15 SDK(Xcode 16, Swift 6 컴파일러)보다 오래된 도구로 빌드해도 컴파일되게 한다.
            #if compiler(>=6.0)
            if #available(macOS 15, *) {
                let position: NSCursor.FrameResizePosition
                switch (x, y) {
                case (-1, -1): position = .topLeft
                case (1, -1): position = .topRight
                case (-1, 1): position = .bottomLeft
                case (1, 1): position = .bottomRight
                case (_, -1): position = .top
                case (_, 1): position = .bottom
                case (-1, _): position = .left
                default: position = .right
                }
                return .frameResize(position: position, directions: .all)
            }
            #endif
            // macOS 14 까지는 대각선 모양이 없다.
            return y == 0 ? .resizeLeftRight : x == 0 ? .resizeUpDown : .crosshair
        }
    }
}
