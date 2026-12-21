import Foundation

/// 실행 취소의 단위가 되는 편집 상태
public struct EditState: Equatable {
    public var annotations: [Annotation] = []
    public var crop: CGRect?
    /// 원본 이미지. nil 이면 처음 연 이미지다. 병합하면 바뀌고 실행 취소로 돌아온다.
    public var base: UUID?
    /// 원본을 시계 방향으로 90° 돌린 횟수 (0~3)
    public var turns = 0
    /// 스포트라이트 바깥의 어둡기. 여러 개여도 한 번만 어둡게 하므로 함께 쓴다. 1(밝음)~9(어두움)
    public var spotlightDim = 5
    public init() {}

    public subscript(id: Annotation.ID) -> Annotation? { annotations.first { $0.id == id } }
}
