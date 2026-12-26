/// How quickly it works. The pointer never takes longer than the engine says, so the calm one rests
/// between the steps instead.
public enum Pace: String, CaseIterable, Sendable {
    case calm, balanced, fast

    public var name: String { rawValue.capitalized }

    /// What is left of a glide, and of a pause that apps can do without.
    var part: Double { self == .fast ? 0.5 : 1 }
    /// So many seconds the eye has after each step.
    var rest: Double { self == .calm ? 0.7 : 0 }

    /// The one that is so much quicker, or nil when there is none.
    public func by(_ steps: Int) -> Pace? {
        let to = Self.allCases.firstIndex(of: self)! + steps
        return Self.allCases.indices.contains(to) ? Self.allCases[to] : nil
    }
}
