import AppKit
import InkoverCore
import XCTest
@testable import Inkover

@MainActor
final class InkoverTests: XCTestCase {
    /// 왼쪽은 검정, 오른쪽은 흰색에 글자가 있는 2배율 이미지
    private func sample(width: Int = 1200, height: Int = 800, scale: CGFloat = 2) -> LoadedImage {
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.displayP3)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(.white)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        for row in 0..<(height / 80) {
            NSAttributedString(string: "\(row) password=hunter2 안녕하세요 sample text 1234567890",
                               attributes: [.font: NSFont.systemFont(ofSize: 36)])
                .draw(at: CGPoint(x: 30, y: height - 70 - row * 80))
        }
        NSGraphicsContext.current = nil
        return LoadedImage(image: ctx.makeImage()!, scale: scale)
    }

    private func pixel(_ image: CGImage, _ x: Int, _ y: Int) -> NSColor {
        NSBitmapImageRep(cgImage: image).colorAt(x: x, y: y)!.usingColorSpace(.sRGB)!
    }

    private func editor(_ image: LoadedImage? = nil) -> EditorWindowController {
        _ = NSApplication.shared
        let editor = EditorWindowController(image: image ?? sample(), title: "test")
        let board = NSPasteboard(name: .init("inkover-test-\(UUID().uuidString)"))
        editor.canvas.pasteboard = board
        addTeardownBlock { @MainActor in board.releaseGlobally() }
        return editor
    }

    /// 이미지 포인트 좌표로 실제 마우스 이벤트를 보낸다.
    private func mouse(_ e: EditorWindowController, _ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat,
                       flags: NSEvent.ModifierFlags = [], clicks: Int = 1) {
        let p = e.canvas.convert(NSPoint(x: x, y: y), to: nil)
        let event = NSEvent.mouseEvent(with: type, location: p, modifierFlags: flags, timestamp: 0,
                                       windowNumber: e.window!.windowNumber, context: nil, eventNumber: 0,
                                       clickCount: clicks, pressure: 1)!
        switch type {
        case .leftMouseDown: e.canvas.mouseDown(with: event)
        case .leftMouseDragged: e.canvas.mouseDragged(with: event)
        default: e.canvas.mouseUp(with: event)
        }
    }

    private func drag(_ e: EditorWindowController, _ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat,
                      flags: NSEvent.ModifierFlags = []) {
        mouse(e, .leftMouseDown, x1, y1, flags: flags)
        mouse(e, .leftMouseDragged, x2, y2, flags: flags)
        mouse(e, .leftMouseUp, x2, y2, flags: flags)
    }

    private func key(_ e: EditorWindowController, _ code: UInt16, _ chars: String = "") {
        e.window!.firstResponder!.keyDown(with: NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: e.window!.windowNumber,
            context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)!)
    }

    private func settle() { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }

    func testCopyKeepsPixelsAndRetinaScale() throws {
        let e = editor()
        drag(e, 50, 50, 200, 150)
        e.canvas.copy(nil)
        let out = try XCTUnwrap(LoadedImage(pasteboard: e.canvas.pasteboard))
        XCTAssertEqual(out.image.width, 1200)
        XCTAssertEqual(out.image.height, 800)
        XCTAssertEqual(out.scale, 2)
        XCTAssertFalse(e.model.hasUnexportedEdits)
    }

    func testUneditedPixelsAreUnchanged() throws {
        let source = sample()
        let out = try XCTUnwrap(Renderer(base: source.image, scale: 2).export(EditState()))
        for (x, y) in [(35, 40), (100, 50), (400, 130), (1199, 799), (0, 0)] {
            XCTAssertEqual(pixel(out, x, y), pixel(source.image, x, y))
        }
    }

    func testDrawUndoRedoDelete() {
        let e = editor()
        drag(e, 50, 50, 200, 150)
        XCTAssertEqual(e.model.state.annotations.first?.start, CGPoint(x: 100, y: 100))
        XCTAssertEqual(e.model.state.annotations.first?.end, CGPoint(x: 400, y: 300))
        e.canvas.undo(nil)
        XCTAssertTrue(e.model.state.annotations.isEmpty)
        e.canvas.redo(nil)
        XCTAssertEqual(e.model.state.annotations.count, 1)
        e.model.selection = e.model.state.annotations[0].id
        key(e, 51)
        XCTAssertTrue(e.model.state.annotations.isEmpty)
        e.canvas.undo(nil)
        XCTAssertEqual(e.model.state.annotations.count, 1)
    }

    func testClickWithoutDragLeavesNothing() {
        let e = editor()
        drag(e, 50, 50, 50, 50)
        XCTAssertTrue(e.model.state.annotations.isEmpty)
        XCTAssertFalse(e.model.canUndo)
    }

    func testToolKeysWorkWithKoreanInput() {
        let e = editor()
        key(e, 15, "ㄱ")
        XCTAssertEqual(e.model.tool, .draw(.rectangle))
        key(e, 7, "ㅌ")
        XCTAssertEqual(e.model.tool, .draw(.redact))
        XCTAssertEqual(Set(Tool.allCases.map(\.key.code)).count, Tool.allCases.count)
    }

    func testMoveAndResize() {
        let e = editor()
        key(e, 15)
        drag(e, 50, 50, 150, 120)
        drag(e, 150, 120, 200, 180) // 방금 그린 것의 끝점 손잡이
        XCTAssertEqual(e.model.state.annotations.count, 1)
        XCTAssertEqual(e.model.state.annotations[0].rect, CGRect(x: 100, y: 100, width: 300, height: 260))
        key(e, 9)
        drag(e, 120, 50, 130, 60) // 윗변을 잡아 옮기기
        XCTAssertEqual(e.model.state.annotations[0].rect, CGRect(x: 120, y: 120, width: 300, height: 260))
    }

    func testShiftMakesSquareAndStraightLine() {
        let e = editor()
        key(e, 15)
        drag(e, 50, 50, 150, 90, flags: .shift)
        let r = e.model.state.annotations[0].rect
        XCTAssertEqual(r.width, r.height)
        key(e, 37)
        drag(e, 250, 50, 350, 60, flags: .shift)
        XCTAssertEqual(e.model.state.annotations[1].end.y, 100, accuracy: 0.001)
    }

    func testTextEditing() {
        let e = editor()
        key(e, 17)
        mouse(e, .leftMouseDown, 100, 100)
        let tv = e.window!.firstResponder as? NSTextView
        XCTAssertNotNil(tv)
        // 입력 중의 a, r 은 도구를 바꾸지 않고 글자로 들어가야 한다.
        tv?.insertText("ar 한글", replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertEqual(e.model.tool, .draw(.text))
        tv?.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        XCTAssertEqual(e.model.state.annotations.map(\.text), ["ar 한글"])
        XCTAssertTrue(e.window!.firstResponder === e.canvas)
        e.canvas.undo(nil)
        XCTAssertTrue(e.model.state.annotations.isEmpty)

        mouse(e, .leftMouseDown, 100, 100)
        e.canvas.commitText()
        XCTAssertTrue(e.model.state.annotations.isEmpty, "빈 글자는 남지 않는다")
    }

    func testCopyWhileTypingIncludesText() {
        let e = editor()
        key(e, 17)
        mouse(e, .leftMouseDown, 100, 100)
        let tv = e.window!.firstResponder as! NSTextView
        tv.insertText("메모", replacementRange: NSRange(location: NSNotFound, length: 0))
        tv.copy(nil)
        XCTAssertEqual(e.model.state.annotations.map(\.text), ["메모"])
        XCTAssertNotNil(LoadedImage(pasteboard: e.canvas.pasteboard))
    }

    func testNumbersIncrease() {
        let e = editor()
        key(e, 45)
        for x in [50, 100, 150] as [CGFloat] { drag(e, x, 50, x, 50) }
        XCTAssertEqual(e.model.state.annotations.map(\.number), [1, 2, 3])
    }

    func testCropAndUndo() throws {
        let e = editor()
        key(e, 8)
        drag(e, 100, 50, 300, 200)
        key(e, 36)
        var out = try XCTUnwrap(e.model.exportImage())
        XCTAssertEqual([out.image.width, out.image.height], [400, 300])
        settle()
        XCTAssertEqual(e.canvas.frame.size, NSSize(width: 200, height: 150))
        // 자른 뒤에 그린 위치도 원본 좌표와 맞아야 한다.
        key(e, 7)
        drag(e, 10, 10, 50, 50)
        XCTAssertEqual(e.model.state.annotations[0].start, CGPoint(x: 220, y: 120))
        e.canvas.undo(nil)
        e.canvas.undo(nil)
        out = try XCTUnwrap(e.model.exportImage())
        XCTAssertEqual(out.image.width, 1200)
    }

    func testRedactIsFullyOpaque() throws {
        var state = EditState()
        state.annotations = [Annotation(kind: .redact, start: CGPoint(x: 20.4, y: 20.6), end: CGPoint(x: 500.3, y: 90.2), color: .black)]
        let out = try XCTUnwrap(Renderer(base: sample().image, scale: 2).export(state))
        let first = pixel(out, 20, 20)
        for y in 20..<91 { for x in stride(from: 20, to: 501, by: 5) { XCTAssertEqual(pixel(out, x, y), first) } }
    }

    func testHighlightIsVisibleOnDarkAndLight() throws {
        for (background, scale) in [(NSColor(srgbRed: 0.1, green: 0.1, blue: 0.12, alpha: 1), 2.0), (.white, 1.0)] {
            let ctx = CGContext(data: nil, width: 600, height: 200, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.setFillColor(background.cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: 600, height: 200))
            var state = EditState()
            state.annotations = [Annotation(kind: .highlight, start: CGPoint(x: 100, y: 50), end: CGPoint(x: 500, y: 150), color: .yellow)]
            let out = try XCTUnwrap(Renderer(base: ctx.makeImage()!, scale: scale).export(state))
            let a = pixel(out, 10, 10), b = pixel(out, 300, 100)
            let difference = abs(a.redComponent - b.redComponent) + abs(a.greenComponent - b.greenComponent) + abs(a.blueComponent - b.blueComponent)
            XCTAssertGreaterThan(difference, 0.3)
        }
    }

    func testPixelateAndBlurChangeOnlyTheirArea() throws {
        let base = sample()
        for kind in [Annotation.Kind.pixelate, .blur] {
            var state = EditState()
            state.annotations = [Annotation(kind: kind, start: CGPoint(x: 20, y: 20), end: CGPoint(x: 500, y: 90))]
            let out = try XCTUnwrap(Renderer(base: base.image, scale: 2).export(state))
            let a = NSBitmapImageRep(cgImage: base.image), b = NSBitmapImageRep(cgImage: out)
            var inside = 0, outside = 0
            for y in stride(from: 0, to: 200, by: 3) {
                for x in stride(from: 0, to: 700, by: 3) where a.colorAt(x: x, y: y) != b.colorAt(x: x, y: y) {
                    if (20..<500).contains(x), (20..<90).contains(y) { inside += 1 } else { outside += 1 }
                }
            }
            XCTAssertGreaterThan(inside, 500)
            XCTAssertEqual(outside, 0)
        }
    }

    /// INKOVER_SNAPSHOT 에 폴더를 주면 눈으로 볼 결과 이미지를 남긴다.
    func testSnapshot() throws {
        guard let dir = ProcessInfo.processInfo.environment["INKOVER_SNAPSHOT"] else { throw XCTSkip() }
        let e = editor()
        drag(e, 420, 300, 300, 200)
        key(e, 37); drag(e, 20, 390, 300, 390)
        key(e, 15); drag(e, 20, 90, 200, 125)
        key(e, 31); drag(e, 220, 90, 330, 125)
        key(e, 18); key(e, 20)
        key(e, 4); drag(e, 60, 50, 250, 75)
        key(e, 35); drag(e, 40, 130, 200, 158)
        key(e, 11); drag(e, 40, 170, 200, 198)
        key(e, 22); key(e, 7); drag(e, 40, 210, 200, 238)
        key(e, 23); key(e, 45)
        for x in [450, 490, 530] as [CGFloat] { drag(e, x, 60, x, 60) }
        key(e, 18); key(e, 17)
        mouse(e, .leftMouseDown, 400, 320)
        (e.window!.firstResponder as! NSTextView).insertText("여기를 확인\n두 번째 줄", replacementRange: NSRange(location: NSNotFound, length: 0))
        settle()
        func snap(_ name: String) throws {
            let view = e.window!.contentView!
            let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
            view.cacheDisplay(in: view.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name))
        }
        try snap("editing.png")
        e.canvas.commitText()
        settle()
        try snap("committed.png")
        try e.model.exportImage()!.pngData!.write(to: URL(fileURLWithPath: dir).appendingPathComponent("export.png"))
    }
}
