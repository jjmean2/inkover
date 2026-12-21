import InkoverCore

enum Tool: Hashable, CaseIterable {
    case select
    case draw(Annotation.Kind)

    static let allCases: [Tool] = [.select] + Annotation.Kind.allCases.filter(\.isTool).map(Tool.draw)

    /// 한글 입력 상태에서도 동작하도록 글자가 아니라 키 위치(ANSI)로 구분한다.
    var key: (code: UInt16, label: String) {
        switch self {
        case .select: return (9, "V")
        case .draw(let kind):
            switch kind {
            case .arrow: return (0, "A")
            case .line: return (37, "L")
            case .rectangle: return (15, "R")
            case .ellipse: return (31, "O")
            case .text: return (17, "T")
            case .freehand: return (2, "D")
            case .highlight: return (4, "H")
            case .spotlight: return (1, "S")
            case .magnifier: return (46, "M")
            case .image: return (UInt16.max, "")
            case .number: return (8, "C")
            case .pixelate: return (35, "P")
            case .blur: return (11, "B")
            case .erase: return (14, "E")
            case .ruler: return (34, "I")
            case .redact: return (7, "X")
            }
        }
    }

    var name: String {
        switch self {
        case .select: return "선택·자르기"
        case .draw(let kind):
            switch kind {
            case .arrow: return "화살표"
            case .line: return "선"
            case .rectangle: return "사각형"
            case .ellipse: return "원"
            case .text: return "텍스트"
            case .freehand: return "자유 그리기"
            case .highlight: return "형광펜"
            case .spotlight: return "스포트라이트"
            case .magnifier: return "돋보기"
            case .image: return "이미지"
            case .number: return "번호"
            case .pixelate: return "픽셀화"
            case .blur: return "블러"
            case .erase: return "지우기"
            case .ruler: return "자"
            case .redact: return "단색으로 가리기"
            }
        }
    }

    var symbol: String {
        switch self {
        case .select: return "cursorarrow"
        case .draw(let kind):
            switch kind {
            case .arrow: return "arrow.up.right"
            case .line: return "line.diagonal"
            case .rectangle: return "rectangle"
            case .ellipse: return "circle"
            case .text: return "textformat"
            case .freehand: return "scribble"
            case .highlight: return "highlighter"
            case .spotlight: return "rays"
            case .magnifier: return "magnifyingglass.circle"
            case .image: return "photo"
            case .number: return "1.circle"
            case .pixelate: return "squareshape.split.3x3"
            case .blur: return "drop"
            case .erase: return "eraser"
            case .ruler: return "ruler"
            case .redact: return "rectangle.fill"
            }
        }
    }
}
