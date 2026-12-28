import CoreGraphics

/// 대충 잡은 영역을 그 안의 경계에 맞춘다. 결과는 언제나 처음 영역 안쪽이다.
///
/// 네 변을 각각 안쪽으로 옮긴다.
/// - 한 가지 색인 줄(여백)은 걷어 낸다. 가는 선(테두리) 하나는 지나가지만, 넓은 단색 면 다음에 다른 색 면이 오면 그 경계에서 멈춘다.
/// - 한 가지 색이 아닌 줄(글자, 그림)을 만나면 멈춘다.
/// - 첫 줄부터 한 가지 색이 아니면(사진 배경 위의 창 등), 바깥 1/3 안에서 길고 곧은 경계를 찾아 거기로 간다.
/// 다시 맞춰 달라졌으면 그 결과를 쓴다. 그대로면 여백 없이, 그래도 그대로면 내용 너머의 다음 경계선으로 간다.
enum ContentFitter {
    /// 같은 색으로 보는 차이. 스크린샷은 압축 손실이 없어 연한 회색 배경과 흰 카드처럼 미묘한 차이도 구분한다.
    static let tolerance = 3

    enum Step: CaseIterable {
        /// 여백을 걷어 내고 내용이나 경계에서 멈춘다.
        case trim
        /// 여백을 두지 않는다.
        case tight
        /// 내용 너머의 다음 경계선으로 간다.
        case nextLine
    }

    /// 글자처럼 흩어진 내용에서 멈췄을 때 `padding` 만큼 여백을 둔다. `padsBoxEdges` 면 카드 같은 상자의 변에서도 둔다.
    /// 걷어 낸 만큼까지만 두므로 처음 영역을 넘지 않는다.
    static func fit(_ rect: CGRect, in image: CGImage, colorSpace: CGColorSpace, scale: CGFloat,
                    padding: CGFloat, padsBoxEdges: Bool = false) -> CGRect? {
        // 먼저 네 변을 함께 평가해 그럴듯한 사각형을 찾는다. 없을 때만 변을 따로 옮기는 방식으로 넘어간다.
        if let r = rectangle(rect, in: image, colorSpace: colorSpace, scale: scale, padding: padding, padsBoxEdges: padsBoxEdges) {
            return r
        }
        for step in Step.allCases {
            if let r = fit(rect, in: image, colorSpace: colorSpace, scale: scale, padding: padding, padsBoxEdges: padsBoxEdges, step: step) {
                return r
            }
        }
        return nil
    }

    /// 사각형 엔진의 결과에 여백을 더한다. 바깥이 비어서 고른 변(글자)에만, `padsBoxEdges` 면 모든 변에 둔다.
    /// 여백은 처음 영역을 넘지 않는다. 바깥 겹부터 보되, 여백을 더하면 처음 영역과 같아지는 겹(방금 맞춘 결과에
    /// 다시 맞춘 것)은 건너뛰고 그 안의 다음 겹으로 간다.
    static func rectangle(_ rect: CGRect, in image: CGImage, colorSpace: CGColorSpace, scale: CGFloat,
                          padding: CGFloat, padsBoxEdges: Bool) -> CGRect? {
        let start = rect.integral.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard !start.isNull, let cropped = image.cropping(to: start), let bitmap = Bitmap(cropped, colorSpace: colorSpace),
              let fitter = RectangleFitter(bitmap, scale: scale) else { return nil }
        let pad = Int(padding.rounded())
        for found in fitter.ranked() {
            let box = found.rect
            func amount(_ open: Bool, _ room: Int) -> Int { open || padsBoxEdges ? min(pad, room) : 0 }
            let left = box.left - amount(found.open.left, box.left), top = box.top - amount(found.open.top, box.top)
            let right = box.right + amount(found.open.right, bitmap.width - box.right)
            let bottom = box.bottom + amount(found.open.bottom, bitmap.height - box.bottom)
            guard max(left, top, bitmap.width - right, bitmap.height - bottom) > 0 else { continue }
            return CGRect(x: start.minX + CGFloat(left), y: start.minY + CGFloat(top), width: CGFloat(right - left), height: CGFloat(bottom - top))
        }
        return nil
    }

    static func fit(_ rect: CGRect, in image: CGImage, colorSpace: CGColorSpace, scale: CGFloat,
                    padding: CGFloat, padsBoxEdges: Bool, step: Step) -> CGRect? {
        let imageRect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let start = rect.integral.intersection(imageRect)
        guard !start.isNull, start.width >= 2, start.height >= 2,
              let cropped = image.cropping(to: start), let bitmap = Bitmap(cropped, colorSpace: colorSpace) else { return nil }
        let w = bitmap.width, h = bitmap.height
        let rows = Lines(count: h, length: w) { bitmap[$1, $0] }
        let columns = Lines(count: w, length: h) { bitmap[$0, $1] }
        let options = Options(scale: scale, padding: step == .trim ? Int(padding.rounded()) : 0, padsBoxEdges: padsBoxEdges, step: step)
        let top = rows.stop(from: 0, inward: 1, options), bottom = rows.stop(from: h - 1, inward: -1, options)
        let left = columns.stop(from: 0, inward: 1, options), right = columns.stop(from: w - 1, inward: -1, options)
        let x0 = left, x1 = w - 1 - right, y0 = top, y1 = h - 1 - bottom
        // 내용이 없으면(전부 한 가지 색) 맞출 것이 없다.
        guard x0 < x1, y0 < y1 else { return nil }
        let result = CGRect(x: start.minX + CGFloat(x0), y: start.minY + CGFloat(y0), width: CGFloat(x1 - x0 + 1), height: CGFloat(y1 - y0 + 1))
        return result == start ? nil : result
    }

    struct Options {
        /// 지나갈 수 있는 테두리의 두께
        let thinLine: Int
        /// 이만큼 길게 이어지면 글자가 아니라 상자의 변으로 본다.
        let boxEdge: Int
        /// 줄의 양 끝에 걸친 둥근 모서리나 세로 테두리는 무시한다.
        let endAllowance: Int
        let padding: Int
        let padsBoxEdges: Bool
        let step: Step

        init(scale: CGFloat, padding: Int, padsBoxEdges: Bool, step: Step) {
            self.padsBoxEdges = padsBoxEdges
            self.step = step
            thinLine = max(Int((3 * scale).rounded()), 2)
            boxEdge = max(Int((40 * scale).rounded()), 16)
            endAllowance = max(Int((14 * scale).rounded()), 4)
            self.padding = padding
        }
    }

    /// 가로줄들(또는 세로줄들). `pixel(i, t)` 는 i 번째 줄의 t 번째 픽셀이다.
    struct Lines {
        let count: Int
        let length: Int
        let pixel: (Int, Int) -> Bitmap.Pixel

        /// 줄이 한 가지 색인지와 그 색. 양 끝에서 이어진 다른 색(둥근 모서리, 세로 테두리)은 짧으면 무시한다.
        func uniform(_ i: Int, _ options: Options) -> Bitmap.Pixel? {
            let color = pixel(i, length / 2)
            let allowance = min(options.endAllowance, length / 10)
            var low = 0, high = length - 1
            while low < allowance, !pixel(i, low).isSimilar(to: color, tolerance: ContentFitter.tolerance) { low += 1 }
            while length - 1 - high < allowance, !pixel(i, high).isSimilar(to: color, tolerance: ContentFitter.tolerance) { high -= 1 }
            guard low <= high else { return nil }
            for t in low...high where !pixel(i, t).isSimilar(to: color, tolerance: ContentFitter.tolerance) { return nil }
            return color
        }

        /// 같은 색이 가장 길게 이어진 길이. `excluding` 과 비슷한 색(걷어 낸 배경)은 세지 않는다.
        func longestRun(_ i: Int, excluding background: Bitmap.Pixel? = nil) -> Int {
            var best = 0, run = 0
            var color = pixel(i, 0)
            for t in 0..<length {
                let p = pixel(i, t)
                if let background, p.isSimilar(to: background, tolerance: ContentFitter.tolerance) {
                    run = 0
                    continue
                }
                if run > 0, p.isSimilar(to: color, tolerance: ContentFitter.tolerance) { run += 1 } else { color = p; run = 1 }
                best = max(best, run)
            }
            return best
        }

        /// 바깥 끝 `from` 에서 안쪽(`inward` = ±1)으로 옮길 거리
        func stop(from edge: Int, inward: Int, _ options: Options) -> Int {
            var i = edge, steps = 0
            if options.step == .nextLine { return lineJump(from: edge, inward: inward, options) }
            guard let first = uniform(i, options) else { return lineJump(from: edge, inward: inward, options) }
            var color = first, run = 0
            while (0..<count).contains(i) {
                guard let c = uniform(i, options) else { break }
                if !c.isSimilar(to: color, tolerance: ContentFitter.tolerance) {
                    // 넓은 단색 면 다음의 다른 색 면은 카드나 패널이므로 그 경계에서 멈춘다.
                    if run > options.thinLine { return steps }
                    color = c
                    run = 0
                }
                run += 1
                steps += 1
                i += inward
            }
            guard (0..<count).contains(i) else { return steps }
            // 글자처럼 흩어진 내용이면 여백을 두고, 상자의 변이면 딱 맞춘다.
            // 이미지 전체에서 맞출 때는 상자가 줄 길이의 절반에 못 미칠 수 있어 절대 길이도 본다.
            let edge = longestRun(i, excluding: color)
            let isBoxEdge = !options.padsBoxEdges && (edge * 2 >= length || edge >= options.boxEdge)
            return isBoxEdge ? steps : max(steps - min(options.padding, steps), 0)
        }

        /// 바깥이 한 가지 색이 아니면, 바깥 1/3 안에서 처음 나오는 길고 곧은 경계(한 가지 색이 길게 이어지고 바깥 줄과 다른 줄)로 간다.
        private func lineJump(from edge: Int, inward: Int, _ options: Options) -> Int {
            let limit = max(count / 3, 1)
            for steps in 1..<limit {
                let i = edge + inward * steps, outer = i - inward
                guard (0..<count).contains(i) else { break }
                let run = longestRun(i)
                guard run * 2 >= length else { continue }
                // 바깥 줄과 대부분 다르면 경계다.
                var differing = 0
                for t in stride(from: 0, to: length, by: max(length / 200, 1)) where !pixel(i, t).isSimilar(to: pixel(outer, t), tolerance: ContentFitter.tolerance) {
                    differing += 1
                }
                if differing * 2 >= (length + max(length / 200, 1) - 1) / max(length / 200, 1) { return steps }
            }
            return 0
        }
    }
}
