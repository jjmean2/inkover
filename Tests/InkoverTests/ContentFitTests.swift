import AppKit
import InkoverCore
import XCTest

/// 흔한 화면 구조를 합성해 자동 맞춤의 기준을 정한다. 좌표는 모두 픽셀이다.
final class ContentFitTests: XCTestCase {
    private struct Screen {
        let ctx: CGContext
        let height: Int

        init(width: Int, height: Int, background: CGFloat? = nil) {
            ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            self.height = height
            if let background {
                fill(CGRect(x: 0, y: 0, width: width, height: height), gray: background)
            } else {
                // 사진 같은 배경화면
                var seed: UInt32 = 7
                for y in stride(from: 0, to: height, by: 2) {
                    for x in stride(from: 0, to: width, by: 2) {
                        seed = seed &* 1_103_515_245 &+ 12345
                        let v = CGFloat((seed >> 16) & 0xFF) / 255
                        ctx.setFillColor(CGColor(srgbRed: v, green: 0.5 * v + 0.2, blue: 1 - v, alpha: 1))
                        ctx.fill(flip(CGRect(x: x, y: y, width: 2, height: 2)))
                    }
                }
            }
        }

        /// 왼쪽 위가 원점인 좌표를 CoreGraphics 좌표로
        func flip(_ r: CGRect) -> CGRect { CGRect(x: r.minX, y: CGFloat(height) - r.maxY, width: r.width, height: r.height) }

        func fill(_ r: CGRect, gray: CGFloat, radius: CGFloat = 0) {
            ctx.setFillColor(CGColor(gray: gray, alpha: 1))
            ctx.addPath(CGPath(roundedRect: flip(r), cornerWidth: radius, cornerHeight: radius, transform: nil))
            ctx.fillPath()
        }

        /// 1px 테두리가 있는 상자
        func box(_ r: CGRect, gray: CGFloat, border: CGFloat) {
            fill(r, gray: border)
            fill(r.insetBy(dx: 1, dy: 1), gray: gray)
        }

        /// 글자처럼 띄엄띄엄 놓인 작은 막대들
        func text(_ r: CGRect, gray: CGFloat) {
            var x = r.minX
            var i = 0
            while x < r.maxX {
                let w = CGFloat([5, 7, 4, 6, 9][i % 5])
                fill(CGRect(x: x, y: r.minY + CGFloat(i % 3), width: min(w, r.maxX - x), height: r.height - CGFloat(i % 3)), gray: gray)
                x += w + CGFloat([2, 3, 2, 8][i % 4])
                i += 1
            }
        }

        var renderer: Renderer { Renderer(base: ctx.makeImage()!, scale: 1) }
    }

    private func fit(_ r: Renderer, _ rect: CGRect) -> CGRect? { r.fit(rect, state: EditState(), composite: false, padding: 6) }

    // MARK: 창

    /// 배경화면 위의 창. 제목 막대, 구분선, 카드, 글 문단이 있다.
    private func window() -> (Renderer, window: CGRect, title: CGRect, card: CGRect) {
        let s = Screen(width: 800, height: 600)
        let window = CGRect(x: 100, y: 80, width: 560, height: 400)
        s.box(window, gray: 1, border: 0.55)
        s.fill(CGRect(x: 101, y: 81, width: 558, height: 27), gray: 0.93)
        s.fill(CGRect(x: 101, y: 108, width: 558, height: 1), gray: 0.8)
        let title = CGRect(x: 330, y: 90, width: 100, height: 9)
        s.text(title, gray: 0.2)
        let card = CGRect(x: 140, y: 140, width: 220, height: 130)
        s.fill(card, gray: 0.96, radius: 10)
        s.text(CGRect(x: 160, y: 165, width: 150, height: 10), gray: 0.1)
        s.text(CGRect(x: 160, y: 190, width: 170, height: 10), gray: 0.1)
        s.text(CGRect(x: 400, y: 150, width: 220, height: 10), gray: 0.15)
        s.text(CGRect(x: 400, y: 175, width: 200, height: 10), gray: 0.15)
        return (s.renderer, window, title, card)
    }

    func testRoughSelectionSnapsToWindowOnWallpaper() throws {
        let (r, window, _, _) = window()
        XCTAssertEqual(fit(r, CGRect(x: 70, y: 50, width: 620, height: 460)), window)
        XCTAssertEqual(fit(r, CGRect(x: 92, y: 30, width: 580, height: 470)), window, "변마다 여백이 달라도")
    }

    func testRetryingStepsInside() throws {
        let (r, window, title, _) = window()
        var current = window
        var steps: [CGRect] = []
        while let next = fit(r, current), steps.count < 6 {
            XCTAssertTrue(current.contains(next), "\(next) 은 \(current) 안쪽")
            XCTAssertNotEqual(next, current)
            steps.append(next)
            current = next
        }
        XCTAssertGreaterThanOrEqual(steps.count, 2, "\(steps)")
        // 첫 번째 안쪽 단계는 창 테두리를 벗기고 제목을 포함한다.
        XCTAssertFalse(steps[0].contains(window.origin))
        XCTAssertTrue(steps[0].contains(title), "\(steps)")
    }

    func testCardOnFlatBackground() throws {
        for (background, card, ink) in [(0.94, 1.0, 0.1), (0.12, 0.2, 0.9)] as [(CGFloat, CGFloat, CGFloat)] {
            let s = Screen(width: 600, height: 400, background: background)
            let box = CGRect(x: 200, y: 150, width: 300, height: 180)
            s.fill(box, gray: card, radius: 12)
            let words = CGRect(x: 230, y: 190, width: 220, height: 40)
            s.text(CGRect(x: 230, y: 190, width: 170, height: 10), gray: ink)
            s.text(CGRect(x: 230, y: 220, width: 220, height: 10), gray: ink)
            let r = s.renderer
            XCTAssertEqual(fit(r, CGRect(x: 150, y: 100, width: 420, height: 280)), box, "배경 \(background)")
            // 다시 맞추면 카드 안의 글자에 여백을 두고 맞춘다.
            let inner = try XCTUnwrap(fit(r, box))
            XCTAssertTrue(inner.contains(words.insetBy(dx: 1, dy: 1)), "\(inner)")
            XCTAssertLessThanOrEqual(inner.minX, words.minX - 5)
            XCTAssertTrue(box.contains(inner))
        }
    }

    func testParagraphGetsPaddingWithinSelection() throws {
        let s = Screen(width: 500, height: 300, background: 1)
        s.text(CGRect(x: 100, y: 100, width: 250, height: 10), gray: 0.1)
        s.text(CGRect(x: 100, y: 120, width: 200, height: 10), gray: 0.1)
        let r = s.renderer
        XCTAssertEqual(fit(r, CGRect(x: 60, y: 70, width: 340, height: 110)), CGRect(x: 94, y: 94, width: 262, height: 42))
        // 여백을 둘 자리가 모자라면 처음 영역까지만
        XCTAssertEqual(fit(r, CGRect(x: 97, y: 98, width: 300, height: 60)), CGRect(x: 97, y: 98, width: 259, height: 38))
        // 글자를 가로질러 잡으면 그 변은 그대로다.
        XCTAssertEqual(fit(r, CGRect(x: 60, y: 70, width: 200, height: 110))?.maxX, 260)
    }

    func testNeverLeavesTheSelection() {
        let (r, _, _, _) = window()
        var seed: UInt32 = 1
        func random(_ n: Int) -> CGFloat {
            seed = seed &* 1_103_515_245 &+ 12345
            return CGFloat(Int(seed >> 16) % n)
        }
        for _ in 0..<120 {
            let rect = CGRect(x: random(700), y: random(500), width: 20 + random(400), height: 20 + random(300))
            if let result = fit(r, rect) { XCTAssertTrue(rect.integral.contains(result), "\(rect) → \(result)") }
        }
    }

    func testListRowsAndRetina() throws {
        // 2배율, 구분선이 있는 목록
        let s = Screen(width: 800, height: 600, background: 0.97)
        let list = CGRect(x: 100, y: 100, width: 600, height: 360)
        s.box(list, gray: 1, border: 0.8)
        for i in 1..<4 { s.fill(CGRect(x: 101, y: 100 + CGFloat(i) * 90, width: 598, height: 2), gray: 0.88) }
        for i in 0..<4 { s.text(CGRect(x: 140, y: 130 + CGFloat(i) * 90, width: 300, height: 20), gray: 0.15) }
        let r = Renderer(base: s.ctx.makeImage()!, scale: 2)
        XCTAssertEqual(r.fit(CGRect(x: 60, y: 60, width: 680, height: 450), state: EditState(), composite: false, padding: 12), list)
    }

    // MARK: 내용물 경계

    func testFindsLongStraightEdgesButNotText() throws {
        let (r, window, _, card) = window()
        let edges = try XCTUnwrap(r.contentEdges(for: EditState()))
        let xs = Set(edges.vertical.map(\.position)), ys = Set(edges.horizontal.map(\.position))
        // 창의 바깥 테두리, 카드의 변, 제목 막대 아래 구분선
        XCTAssertTrue(xs.isSuperset(of: [window.minX, window.maxX, card.minX, card.maxX]), "\(xs.sorted())")
        XCTAssertTrue(ys.isSuperset(of: [window.minY, window.maxY, card.minY, card.maxY, 108, 109]), "\(ys.sorted())")
        // 글자 획(높이 10)은 경계가 아니다.
        XCTAssertFalse(edges.vertical.contains { (400...620).contains($0.position) && $0.range.overlaps(150...160) })
        // 사진 배경은 경계가 너무 많아 버린다.
        let photo = Screen(width: 300, height: 200).renderer
        XCTAssertEqual(try XCTUnwrap(photo.contentEdges(for: EditState())).vertical.count, 0)
    }

    /// INKOVER_SNAPSHOT 에 폴더를 주면 찾은 경계를 그린 그림을 남긴다.
    func testSnapshotContentEdges() throws {
        guard let dir = ProcessInfo.processInfo.environment["INKOVER_SNAPSHOT"] else { throw XCTSkip() }
        let (r, _, _, _) = window()
        let edges = try XCTUnwrap(r.contentEdges(for: EditState()))
        let image = r.base
        let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        ctx.setFillColor(CGColor(gray: 1, alpha: 0.55))
        ctx.fill(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let h = CGFloat(image.height)
        ctx.setLineWidth(2)
        ctx.setStrokeColor(CGColor(srgbRed: 0.9, green: 0.1, blue: 0.4, alpha: 1))
        for s in edges.vertical { ctx.strokeLineSegments(between: [CGPoint(x: s.position, y: h - s.range.lowerBound), CGPoint(x: s.position, y: h - s.range.upperBound)]) }
        ctx.setStrokeColor(CGColor(srgbRed: 0.1, green: 0.6, blue: 0.9, alpha: 1))
        for s in edges.horizontal { ctx.strokeLineSegments(between: [CGPoint(x: s.range.lowerBound, y: h - s.position), CGPoint(x: s.range.upperBound, y: h - s.position)]) }
        let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
        try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: dir).appendingPathComponent("content-edges.png"))
    }

    // MARK: 사각형으로 함께 맞추기

    /// 카드 하나를 목표로 대충 잡았는데, 아래에 글자 줄, 오른쪽에 세로 구분선, 왼쪽에 작은 아이콘이 함께 들어온 화면
    private func crowdedCard() -> (Renderer, card: CGRect, selection: CGRect) {
        let s = Screen(width: 700, height: 500, background: 0.94)
        let card = CGRect(x: 200, y: 150, width: 300, height: 180)
        s.fill(card, gray: 1, radius: 8)
        s.text(CGRect(x: 230, y: 190, width: 200, height: 10), gray: 0.1)
        s.text(CGRect(x: 230, y: 215, width: 160, height: 10), gray: 0.1)
        s.text(CGRect(x: 210, y: 360, width: 190, height: 9), gray: 0.3)
        s.fill(CGRect(x: 540, y: 0, width: 1, height: 500), gray: 0.8)
        s.fill(CGRect(x: 160, y: 200, width: 18, height: 18), gray: 0.35, radius: 4)
        return (s.renderer, card, CGRect(x: 150, y: 100, width: 420, height: 290))
    }

    func testCrowdedSurroundingsFitOutsideFirstThenTheCard() throws {
        let (r, card, selection) = crowdedCard()
        // 바깥 겹부터: 아이콘·카드·글자·구분선을 모두 감싼 경계, 다시 누르면 카드
        let outer = try XCTUnwrap(fit(r, selection))
        XCTAssertEqual(outer, CGRect(x: 154, y: 144, width: 387, height: 231), "\(outer)")
        var current = outer, steps: [CGRect] = []
        while let next = fit(r, current), steps.count < 4 { steps.append(next); current = next }
        XCTAssertTrue(steps.prefix(2).contains(card), "\(steps)")
    }

    /// 흰 바탕에 회색 카드 2×3. 카드마다 주황 그림과 글자 두 줄이 있다.
    private func cardGrid() -> (Renderer, group: CGRect, cards: [CGRect], selection: CGRect) {
        let s = Screen(width: 900, height: 600, background: 1)
        var cards: [CGRect] = []
        for row in 0..<2 {
            for column in 0..<3 {
                let card = CGRect(x: 80 + CGFloat(column) * 250, y: 60 + CGFloat(row) * 250, width: 230, height: 230)
                s.fill(card, gray: 0.95, radius: 12)
                s.ctx.setFillColor(CGColor(srgbRed: 0.98, green: 0.55, blue: 0.15, alpha: 1))
                s.ctx.addPath(CGPath(roundedRect: s.flip(CGRect(x: card.minX + 40, y: card.minY + 25, width: 150, height: 120)),
                                     cornerWidth: 10, cornerHeight: 10, transform: nil))
                s.ctx.fillPath()
                s.text(CGRect(x: card.minX + 20, y: card.minY + 165, width: 180, height: 10), gray: 0.15)
                s.text(CGRect(x: card.minX + 20, y: card.minY + 190, width: 120, height: 10), gray: 0.4)
                cards.append(card)
            }
        }
        return (s.renderer, CGRect(x: 80, y: 60, width: 730, height: 480), cards, CGRect(x: 0, y: 0, width: 900, height: 600))
    }

    func testCardGridFitsTheWholeGroupFirst() throws {
        let (r, group, cards, selection) = cardGrid()
        let outer = try XCTUnwrap(fit(r, selection))
        XCTAssertEqual(outer, group.insetBy(dx: -6, dy: -6), "카드 묶음 + 여백")
        let card = try XCTUnwrap(fit(r, outer))
        XCTAssertTrue(cards.contains(card), "다시 누르면 카드 하나: \(card)")
    }

    /// INKOVER_SNAPSHOT 에 폴더를 주면 처음 영역(파랑)과 맞춘 결과(빨강부터 차례로)를 그린다.
    func testSnapshotCrowdedCard() throws {
        let (r, _, selection) = crowdedCard()
        try snapshot(r, selection, name: "crowded-card.png")
    }

    func testSnapshotCardGrid() throws {
        let (r, _, _, selection) = cardGrid()
        try snapshot(r, selection.insetBy(dx: 4, dy: 4), name: "card-grid.png")
    }

    private func snapshot(_ r: Renderer, _ selection: CGRect, name defaultName: String) throws {
        guard let dir = ProcessInfo.processInfo.environment["INKOVER_SNAPSHOT"] else { throw XCTSkip() }
        var steps: [CGRect] = []
        var current = selection
        while let next = fit(r, current), steps.count < 3 { steps.append(next); current = next }
        let image = r.base, h = CGFloat(image.height)
        let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        func flip(_ r: CGRect) -> CGRect { CGRect(x: r.minX, y: h - r.maxY, width: r.width, height: r.height) }
        ctx.setLineWidth(2)
        ctx.setLineDash(phase: 0, lengths: [6, 4])
        ctx.setStrokeColor(CGColor(srgbRed: 0.1, green: 0.4, blue: 1, alpha: 1))
        ctx.stroke(flip(selection))
        ctx.setLineDash(phase: 0, lengths: [])
        for (i, step) in steps.enumerated() {
            ctx.setStrokeColor(CGColor(srgbRed: 1, green: CGFloat(i) * 0.35, blue: 0.1, alpha: 1))
            ctx.stroke(flip(step).insetBy(dx: 1, dy: 1))
        }
        let name = ProcessInfo.processInfo.environment["SNAP_NAME"].map { "\($0)-\(defaultName)" } ?? defaultName
        try NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!
            .write(to: URL(fileURLWithPath: dir).appendingPathComponent(name))
    }

    func testBusyPhotoIsLeftAlone() {
        let s = Screen(width: 400, height: 300)
        XCTAssertNil(fit(s.renderer, CGRect(x: 50, y: 50, width: 300, height: 200)))
    }
}
