/// A plain model of some bookkeeping, driven beside the real one a step at a time.
///
/// It owns both, takes each step in both, and says what differs. A step that makes no sense where it comes, a
/// writer that writes after it closed, does nothing: so any part of a sequence of steps is a sequence too, and
/// a long one that fails can be shortened.
protocol StepModel {
    /// One thing that happens to the bookkeeping.
    associatedtype Step

    /// The bookkeeping and its model as new.
    init()

    /// A step drawn from `random`, whether or not it makes sense where it comes.
    static func randomStep(from random: inout SplitMix) -> Step

    /// Takes `step`; returns what went wrong, nil when nothing did.
    mutating func take(_ step: Step) -> String?

    /// Lets everything that can still happen by itself happen, after the last step; returns what went wrong,
    /// nil when nothing did.
    mutating func settle() -> String?
}
