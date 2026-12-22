import Foundation

/// 실행 취소의 단위가 되는 편집 상태
public struct EditState: Equatable, Codable {
    public var annotations: [Annotation] = []
    public var crop: CGRect?
    /// 원본 이미지. nil 이면 처음 연 이미지다. 병합하면 바뀌고 실행 취소로 돌아온다.
    public var base: UUID?
    /// 원본을 시계 방향으로 90° 돌린 횟수 (0~3)
    public var turns = 0
    /// 내보낼 때의 크기 배율. 편집 좌표는 바뀌지 않는다.
    public var outputScale: CGFloat = 1
    /// 이미지 둘레의 배경. nil 이면 없다.
    public var backdrop: Backdrop?
    /// 스포트라이트 바깥의 어둡기. 여러 개여도 한 번만 어둡게 하므로 함께 쓴다. 1(밝음)~9(어두움)
    public var spotlightDim = 5
    public init() {}

    /// 원본을 90° 돌린다. 주석도 함께 돌지만 글자와 번호는 읽기 쉽게 똑바로 둔다. `size` 는 돌리기 전 원본의 크기다.
    public mutating func rotate(clockwise: Bool, size: CGSize, scale: CGFloat) {
        let map: (CGPoint) -> CGPoint = clockwise ? { CGPoint(x: size.height - $0.y, y: $0.x) } : { CGPoint(x: $0.y, y: size.width - $0.x) }
        crop = crop.map { Span(map($0.origin), map(CGPoint(x: $0.maxX, y: $0.maxY))).rect }
        for i in annotations.indices { annotations[i].rotate(clockwise: clockwise, scale: scale, map: map) }
        turns = (turns + (clockwise ? 1 : 3)) % 4
    }

    public subscript(id: Annotation.ID) -> Annotation? { annotations.first { $0.id == id } }
}
