import AppKit
import InkoverCore

enum Tool: Hashable, CaseIterable {
    case select
    case draw(Annotation.Kind)
    case crop

    static let allCases: [Tool] = [.select] + Annotation.Kind.allCases.map(Tool.draw) + [.crop]

    /// 한글 입력 상태에서도 동작하도록 글자가 아니라 키 위치(ANSI)로 구분한다.
    var key: (code: UInt16, label: String) {
        switch self {
        case .select: return (9, "V")
        case .crop: return (8, "C")
        case .draw(let kind):
            switch kind {
            case .arrow: return (0, "A")
            case .line: return (37, "L")
            case .rectangle: return (15, "R")
            case .ellipse: return (31, "O")
            case .text: return (17, "T")
            case .highlight: return (4, "H")
            case .number: return (45, "N")
            case .pixelate: return (35, "P")
            case .blur: return (11, "B")
            case .redact: return (7, "X")
            }
        }
    }

    var name: String {
        switch self {
        case .select: return "선택"
        case .crop: return "자르기"
        case .draw(let kind):
            switch kind {
            case .arrow: return "화살표"
            case .line: return "선"
            case .rectangle: return "사각형"
            case .ellipse: return "원"
            case .text: return "텍스트"
            case .highlight: return "형광펜"
            case .number: return "번호"
            case .pixelate: return "픽셀화"
            case .blur: return "블러"
            case .redact: return "단색으로 가리기"
            }
        }
    }

    var symbol: String {
        switch self {
        case .select: return "cursorarrow"
        case .crop: return "crop"
        case .draw(let kind):
            switch kind {
            case .arrow: return "arrow.up.right"
            case .line: return "line.diagonal"
            case .rectangle: return "rectangle"
            case .ellipse: return "circle"
            case .text: return "textformat"
            case .highlight: return "highlighter"
            case .number: return "1.circle"
            case .pixelate: return "squareshape.split.3x3"
            case .blur: return "drop"
            case .redact: return "rectangle.fill"
            }
        }
    }
}

@MainActor
final class EditorModel: ObservableObject {
    let renderer: Renderer
    var scale: CGFloat { renderer.scale }

    @Published private(set) var state = EditState()
    @Published var tool: Tool = .draw(.arrow) {
        didSet { if tool != .crop { pendingCrop = nil } }
    }
    @Published private(set) var color: InkColor = .red
    @Published private(set) var level = 2
    @Published var selection: Set<UUID> = []
    @Published var pendingCrop: CGRect?

    private var undoStack: [EditState] = []
    private var redoStack: [EditState] = []
    private var exported = EditState()

    init(image: LoadedImage) {
        renderer = Renderer(base: image.image, scale: image.scale)
    }

    /// 주석이 넘친 만큼 넓어진 작업 영역
    var visibleRect: CGRect { renderer.canvasRect(for: state) }
    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    /// 복사하거나 저장하지 않은 편집이 있는지
    var hasUnexportedEdits: Bool { state != exported }

    var selectedAll: [Annotation] { state.annotations.filter { selection.contains($0.id) } }

    /// 하나만 선택했을 때의 그 주석
    var selected: Annotation? { selection.count == 1 ? selectedAll.first : nil }

    // MARK: 편집

    /// 실행 취소 기록 없이 바꾼다. 드래그 중에 쓰고, 끝나면 `record(since:)` 를 부른다.
    func updateLive(_ change: (inout EditState) -> Void) { change(&state) }

    func record(since old: EditState) {
        guard old != state else { return }
        undoStack.append(old)
        redoStack.removeAll()
    }

    func edit(_ change: (inout EditState) -> Void) {
        let old = state
        change(&state)
        record(since: old)
    }

    func update(_ id: UUID, _ change: (inout Annotation) -> Void) {
        updateLive { state in
            guard let i = state.annotations.firstIndex(where: { $0.id == id }) else { return }
            change(&state.annotations[i])
        }
    }

    func updateSelected(_ change: (inout Annotation) -> Void) {
        updateLive { state in
            for i in state.annotations.indices where selection.contains(state.annotations[i].id) {
                change(&state.annotations[i])
            }
        }
    }

    func undo() {
        guard let old = undoStack.popLast() else { return }
        redoStack.append(state)
        restore(old)
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(state)
        restore(next)
    }

    private func restore(_ new: EditState) {
        state = new
        pendingCrop = nil
        selection = Set(selectedAll.map(\.id))
    }

    func deleteSelection() {
        guard !selection.isEmpty else { return }
        edit { $0.annotations.removeAll { selection.contains($0.id) } }
        selection = []
    }

    func setColor(_ new: InkColor) {
        color = new
        changeSelected { $0.color = new }
    }

    func setLevel(_ new: Int) {
        level = min(max(new, 0), Annotation.levelCount - 1)
        changeSelected {
            $0.level = self.level
            $0.isClipped = false
        }
    }

    private func changeSelected(_ change: (inout Annotation) -> Void) {
        let old = state
        updateSelected(change)
        record(since: old)
    }

    func select(_ a: Annotation?) {
        selection = a.map { [$0.id] } ?? []
        if let a {
            color = a.color
            level = a.level
        }
    }

    /// 선택 상자에 닿은 주석. 잘려서 안 보이는 것은 뺀다.
    func touching(_ box: CGRect) -> Set<UUID> {
        let visible = box.intersection(visibleRect)
        guard !visible.isNull else { return [] }
        return Set(state.annotations.filter { $0.touches(visible, scale: scale) }.map(\.id))
    }

    func selectAll() {
        tool = .select
        selection = Set(state.annotations.filter { $0.paintBounds(scale: scale).intersects(visibleRect) }.map(\.id))
    }

    func hit(_ p: CGPoint) -> Annotation? {
        // 화면에서 위에 보이는 것부터 찾는다. 픽셀화·블러는 항상 아래에 그려진다.
        let isEffect = { (a: Annotation) in a.kind == .pixelate || a.kind == .blur }
        let ordered = state.annotations.filter(isEffect) + state.annotations.filter { !isEffect($0) }
        guard !ordered.isEmpty else { return nil }
        let visible = visibleRect
        // 잘려서 안 보이는 주석은 잡히지 않게 한다.
        return ordered.last { $0.hitTest(p, scale: scale) && $0.paintBounds(scale: scale).intersects(visible) }
    }

    var nextNumber: Int {
        (state.annotations.filter { $0.kind == .number }.map(\.number).max() ?? 0) + 1
    }

    func applyCrop() {
        guard let rect = pendingCrop else { return }
        edit { state in
            state.crop = rect
            for i in state.annotations.indices {
                state.annotations[i].isClipped = !rect.contains(state.annotations[i].paintBounds(scale: scale))
            }
        }
        pendingCrop = nil
        tool = .select
    }

    func resetCrop() {
        edit { state in
            state.crop = nil
            for i in state.annotations.indices { state.annotations[i].isClipped = false }
        }
    }

    // MARK: 내용에 맞춤

    /// 자르기 영역이나 하나만 선택한 사각형 계열 주석을 맞출 수 있다.
    var canFit: Bool {
        if pendingCrop != nil { return true }
        switch selected?.kind {
        case .rectangle, .highlight, .pixelate, .blur, .redact: return true
        default: return false
        }
    }

    /// 맞출 내용을 찾지 못하면 false
    func fitToContent() -> Bool {
        guard canFit else { return false }
        if let crop = pendingCrop {
            guard let r = renderer.fit(crop, state: state, composite: true, padding: 8 * scale) else { return false }
            pendingCrop = r.integral.intersection(visibleRect)
            return true
        }
        guard let a = selected else { return false }
        // 테두리는 내용에 닿지 않게, 가리기는 글자 가장자리까지 덮이게 여유를 둔다.
        let stroke = a.kind == .rectangle ? a.lineWidth(scale: scale) : 0
        let padding = stroke > 0 ? stroke + 4 * scale : 2 * scale
        guard let r = renderer.fit(a.rect, state: state, composite: false, padding: padding, minimum: stroke)
        else { return false }
        let box = r.insetBy(dx: stroke / 2, dy: stroke / 2)
        edit { state in
            guard let i = state.annotations.firstIndex(where: { $0.id == a.id }) else { return }
            state.annotations[i].start = box.origin
            state.annotations[i].end = CGPoint(x: box.maxX, y: box.maxY)
            state.annotations[i].isClipped = false
        }
        return true
    }

    // MARK: 내보내기

    func exportImage() -> LoadedImage? {
        renderer.export(state).map { LoadedImage(image: $0, scale: scale) }
    }

    func markExported() { exported = state }
}
