import AppKit
import Combine
import InkoverCore

/// 이미지와 주석을 보여 주고 마우스·키보드 편집을 처리한다. 뷰 좌표 1 은 이미지의 1 포인트다.
final class CanvasView: NSView, NSTextViewDelegate {
    let model: EditorModel
    var pasteboard = NSPasteboard.general
    var onCopy: (() -> Void)?
    var onOpenPasteboard: ((NSPasteboard) -> Void)?

    private enum Drag {
        case create(UUID, from: CGPoint, old: EditState)
        case move(UUID, last: CGPoint, old: EditState)
        case handle(UUID, Int, old: EditState)
        case crop(from: CGPoint)
    }
    private var drag: Drag?
    private var textEditor: InlineTextView?
    private var editingID: UUID?
    private var textEditOld = EditState()
    private var subscription: AnyCancellable?

    init(model: EditorModel) {
        self.model = model
        super.init(frame: .zero)
        registerForDraggedTypes([.fileURL, .png, .tiff])
        syncSize()
        subscription = model.objectWillChange.sink { [weak self] in
            // objectWillChange 는 값이 바뀌기 전에 오므로 다음 차례에 반영한다.
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.modelChanged() } }
        }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func modelChanged() {
        syncSize()
        styleTextEditor()
        window?.invalidateCursorRects(for: self)
        needsDisplay = true
    }

    private func syncSize() {
        let r = model.visibleRect
        let size = NSSize(width: r.width / model.scale, height: r.height / model.scale)
        if frame.size != size { setFrameSize(size) }
    }

    // MARK: 좌표

    private func imagePoint(_ event: NSEvent) -> CGPoint {
        let p = convert(event.locationInWindow, from: nil)
        return CGPoint(x: p.x * model.scale + model.visibleRect.minX, y: p.y * model.scale + model.visibleRect.minY)
    }

    private func clamp(_ p: CGPoint) -> CGPoint {
        let r = model.visibleRect
        return CGPoint(x: min(max(p.x, r.minX), r.maxX), y: min(max(p.y, r.minY), r.maxY))
    }

    /// 확대 배율과 관계없이 화면에서 같은 크기로 보이는 길이(픽셀 좌표)
    private func screenLength(_ points: CGFloat) -> CGFloat {
        points * model.scale / (enclosingScrollView?.magnification ?? 1)
    }

    // MARK: 그리기

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let area = model.visibleRect
        ctx.saveGState()
        ctx.clip(to: bounds)
        ctx.scaleBy(x: 1 / model.scale, y: 1 / model.scale)
        ctx.translateBy(x: -area.minX, y: -area.minY)
        model.renderer.draw(model.state.annotations, in: ctx, hiding: editingID)
        if editingID == nil { drawSelection(ctx) }
        drawPendingCrop(ctx, area)
        ctx.restoreGState()
    }

    private func drawSelection(_ ctx: CGContext) {
        guard let a = model.selected else { return }
        let accent = NSColor.controlAccentColor.cgColor
        ctx.setLineWidth(screenLength(1.5))
        ctx.setStrokeColor(accent)
        if a.handles.isEmpty {
            let pad = screenLength(3)
            ctx.stroke(a.bounds(scale: model.scale).insetBy(dx: -pad, dy: -pad))
        }
        let r = screenLength(4.5)
        for h in a.handles {
            let box = CGRect(x: h.x - r, y: h.y - r, width: r * 2, height: r * 2)
            ctx.setFillColor(.white)
            ctx.fillEllipse(in: box)
            ctx.strokeEllipse(in: box)
        }
    }

    private func drawPendingCrop(_ ctx: CGContext, _ area: CGRect) {
        guard let crop = model.pendingCrop else { return }
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.5).cgColor)
        ctx.addRect(area)
        ctx.addRect(crop)
        ctx.fillPath(using: .evenOdd)
        ctx.setStrokeColor(.white)
        ctx.setLineWidth(screenLength(1))
        ctx.stroke(crop)
    }

    override func resetCursorRects() {
        addCursorRect(visibleRect, cursor: model.tool == .select ? .arrow : model.tool == .draw(.text) ? .iBeam : .crosshair)
    }

    // MARK: 마우스

    override func mouseDown(with event: NSEvent) {
        if editingID != nil {
            // 편집 중 바깥을 누르면 입력만 끝낸다.
            commitText()
            return
        }
        window?.makeFirstResponder(self)
        let p = imagePoint(event)
        let old = model.state

        if model.tool == .crop {
            model.pendingCrop = nil
            drag = .crop(from: clamp(p))
            return
        }
        if let a = model.selected,
           let i = a.handles.firstIndex(where: { hypot($0.x - p.x, $0.y - p.y) <= screenLength(8) }) {
            drag = .handle(a.id, i, old: old)
            return
        }
        // 선택 도구이거나 ⌘ 를 누르고 있으면 기존 주석을 잡는다.
        if model.tool == .select || event.modifierFlags.contains(.command) {
            let a = model.hit(p)
            model.select(a)
            if let a {
                if a.kind == .text, event.clickCount == 2 { beginText(a) } else { drag = .move(a.id, last: p, old: old) }
            }
            return
        }
        guard case .draw(let kind) = model.tool else { return }
        if kind == .text, let a = model.hit(p), a.kind == .text {
            model.select(a)
            beginText(a)
            return
        }
        var a = Annotation(kind: kind, start: p, end: p, color: model.color, level: model.level)
        switch kind {
        case .text:
            a.start.y -= a.fontSize(scale: model.scale) * 0.6
            a.end = a.start
            model.updateLive { $0.annotations.append(a) }
            model.selection = a.id
            beginText(a, old: old)
        case .number:
            a.number = model.nextNumber
            model.updateLive { $0.annotations.append(a) }
            model.selection = a.id
            drag = .move(a.id, last: p, old: old)
        default:
            model.selection = nil
            model.updateLive { $0.annotations.append(a) }
            drag = .create(a.id, from: p, old: old)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let p = imagePoint(event)
        let shift = event.modifierFlags.contains(.shift)
        switch drag {
        case .create(let id, let from, _):
            model.update(id) { $0.end = shift ? constrain(p, from: from, kind: $0.kind) : p }
        case .move(let id, let last, let old):
            model.update(id) { $0.translate(dx: p.x - last.x, dy: p.y - last.y) }
            drag = .move(id, last: p, old: old)
        case .handle(let id, let index, _):
            model.update(id) { a in
                let anchors = [a.end, a.start, CGPoint(x: a.end.x, y: a.start.y), CGPoint(x: a.start.x, y: a.end.y)]
                a.moveHandle(index, to: shift ? constrain(p, from: anchors[index], kind: a.kind) : p)
            }
        case .crop(let from):
            let q = clamp(p)
            let r = CGRect(x: min(from.x, q.x), y: min(from.y, q.y), width: abs(q.x - from.x), height: abs(q.y - from.y))
                .integral.intersection(model.visibleRect)
            model.pendingCrop = min(r.width, r.height) >= 4 ? r : nil
        case nil:
            break
        }
    }

    override func mouseUp(with event: NSEvent) {
        defer { drag = nil }
        switch drag {
        case .create(let id, _, let old):
            guard let a = model.state.annotations.first(where: { $0.id == id }) else { return }
            // 실수로 누른 정도의 크기는 버린다.
            let minimum = 3 * model.scale
            let tooSmall = a.kind == .arrow || a.kind == .line
                ? hypot(a.rect.width, a.rect.height) < minimum
                : min(a.rect.width, a.rect.height) < minimum
            if tooSmall {
                model.updateLive { $0 = old }
            } else {
                model.selection = id
                model.record(since: old)
            }
        case .move(_, _, let old), .handle(_, _, let old):
            model.record(since: old)
        case .crop, nil:
            break
        }
    }

    /// ⇧: 선은 45° 단위, 도형은 정사각형으로 맞춘다.
    private func constrain(_ p: CGPoint, from o: CGPoint, kind: Annotation.Kind) -> CGPoint {
        let dx = p.x - o.x, dy = p.y - o.y
        if kind == .arrow || kind == .line {
            let angle = (atan2(dy, dx) / (.pi / 4)).rounded() * (.pi / 4)
            let length = hypot(dx, dy)
            return CGPoint(x: o.x + cos(angle) * length, y: o.y + sin(angle) * length)
        }
        let side = max(abs(dx), abs(dy))
        return CGPoint(x: o.x + (dx < 0 ? -side : side), y: o.y + (dy < 0 ? -side : side))
    }

    // MARK: 키보드

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection([.command, .control, .option])
        guard flags.isEmpty, drag == nil else { return super.keyDown(with: event) }
        let step = (event.modifierFlags.contains(.shift) ? 10 : 1) * model.scale
        switch event.keyCode {
        case 53: // esc
            if model.pendingCrop != nil { model.pendingCrop = nil }
            else if model.selection != nil { model.selection = nil }
            else { model.tool = .select }
        case 36, 76: model.applyCrop()
        case 51, 117: model.deleteSelection()
        case 123: nudge(-step, 0)
        case 124: nudge(step, 0)
        case 125: nudge(0, step)
        case 126: nudge(0, -step)
        case 33: model.setLevel(model.level - 1)
        case 30: model.setLevel(model.level + 1)
        default:
            let digits: [UInt16] = [18, 19, 20, 21, 23, 22, 26]
            if let i = digits.firstIndex(of: event.keyCode), let color = InkColor(rawValue: i) {
                model.setColor(color)
            } else if let tool = Tool.allCases.first(where: { $0.key.code == event.keyCode }) {
                choose(tool)
            } else {
                super.keyDown(with: event)
            }
        }
    }

    func choose(_ tool: Tool) {
        commitText()
        model.selection = nil
        model.tool = tool
        window?.makeFirstResponder(self)
    }

    private func nudge(_ dx: CGFloat, _ dy: CGFloat) {
        guard let id = model.selection else { return }
        let old = model.state
        model.update(id) { $0.translate(dx: dx, dy: dy) }
        model.record(since: old)
    }

    // MARK: 텍스트 입력

    private func beginText(_ a: Annotation, old: EditState? = nil) {
        textEditOld = old ?? model.state
        editingID = a.id
        let tv = InlineTextView(frame: .zero)
        tv.delegate = self
        tv.string = a.text
        tv.drawsBackground = false
        tv.isRichText = false
        tv.allowsUndo = true
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.textContainerInset = .zero
        tv.textContainer?.lineFragmentPadding = 0
        tv.textContainer?.widthTracksTextView = false
        tv.textContainer?.size = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        tv.isHorizontallyResizable = true
        tv.onCopyAll = { [weak self] in self?.copy(nil) }
        textEditor = tv
        addSubview(tv)
        styleTextEditor()
        window?.makeFirstResponder(tv)
        tv.setSelectedRange(NSRange(location: (a.text as NSString).length, length: 0))
        needsDisplay = true
    }

    /// 편집 중에 색이나 크기를 바꾸면 바로 반영한다.
    private func styleTextEditor() {
        guard let tv = textEditor, let a = model.state.annotations.first(where: { $0.id == editingID }) else { return }
        let font = a.font(scale: 1)
        if tv.font != font { tv.font = font }
        if tv.textColor != a.color.nsColor { tv.textColor = a.color.nsColor }
        tv.insertionPointColor = a.color.nsColor
        layoutTextEditor()
    }

    private func layoutTextEditor() {
        guard let tv = textEditor, let a = model.state.annotations.first(where: { $0.id == editingID }),
              let manager = tv.layoutManager, let container = tv.textContainer else { return }
        manager.ensureLayout(for: container)
        let used = manager.usedRect(for: container).size
        tv.frame = NSRect(x: (a.start.x - model.visibleRect.minX) / model.scale,
                          y: (a.start.y - model.visibleRect.minY) / model.scale,
                          width: used.width + 4, height: max(used.height, a.fontSize(scale: 1) * 1.2))
    }

    func textDidChange(_ notification: Notification) { layoutTextEditor() }

    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard selector == #selector(cancelOperation(_:)) else { return false }
        commitText()
        return true
    }

    func commitText() {
        guard let tv = textEditor, let id = editingID else { return }
        let text = tv.string
        // 먼저 비워야 뷰를 떼면서 다시 불려도 안전하다.
        textEditor = nil
        editingID = nil
        tv.removeFromSuperview()
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            model.updateLive { $0.annotations.removeAll { $0.id == id } }
            model.selection = nil
        } else {
            model.update(id) { $0.text = text }
        }
        model.record(since: textEditOld)
        window?.makeFirstResponder(self)
        needsDisplay = true
    }

    // MARK: 메뉴 명령

    @objc func copy(_ sender: Any?) {
        commitText()
        guard let image = model.exportImage(), image.write(to: pasteboard) else { return NSSound.beep() }
        model.markExported()
        onCopy?()
    }

    @objc func paste(_ sender: Any?) { onOpenPasteboard?(pasteboard) }

    @objc func undo(_ sender: Any?) {
        if let tv = textEditor { tv.undoManager?.undo() } else if drag == nil { model.undo() }
    }

    @objc func redo(_ sender: Any?) {
        if let tv = textEditor { tv.undoManager?.redo() } else if drag == nil { model.redo() }
    }

    @objc func resetCrop(_ sender: Any?) {
        commitText()
        model.resetCrop()
    }

    @objc func zoomIn(_ sender: Any?) { zoom(by: 1.25) }
    @objc func zoomOut(_ sender: Any?) { zoom(by: 0.8) }
    @objc func actualSize(_ sender: Any?) { enclosingScrollView?.magnification = 1; needsDisplay = true }

    private func zoom(by factor: CGFloat) {
        guard let scroll = enclosingScrollView else { return }
        scroll.magnification *= factor
        needsDisplay = true
    }

    // MARK: 파일 끌어 놓기

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let onOpenPasteboard else { return false }
        onOpenPasteboard(sender.draggingPasteboard)
        return true
    }
}

/// 선택한 글자가 없을 때 ⌘C 를 누르면 글자 대신 이미지 전체를 복사한다.
final class InlineTextView: NSTextView {
    var onCopyAll: (() -> Void)?

    override func copy(_ sender: Any?) {
        if selectedRange().length == 0 { onCopyAll?() } else { super.copy(sender) }
    }

    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        item.action == #selector(copy(_:)) || super.validateUserInterfaceItem(item)
    }
}
