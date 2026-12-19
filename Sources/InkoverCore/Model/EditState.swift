import CoreGraphics

/// 실행 취소의 단위가 되는 편집 상태
public struct EditState: Equatable {
    public var annotations: [Annotation] = []
    public var crop: CGRect?
    /// 스포트라이트 바깥의 어둡기. 여러 개여도 한 번만 어둡게 하므로 함께 쓴다. 1(밝음)~9(어두움)
    public var spotlightDim = 5
    public init() {}

    public subscript(id: Annotation.ID) -> Annotation? { annotations.first { $0.id == id } }
}
