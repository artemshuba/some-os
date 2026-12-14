/// A fixed array with one element for each core the kernel can number, indexed by a core's
/// ``CoreIndex/rawValue``.
///
/// Held inline, so a value of one allocates nothing and can live in the interrupt path. Its count
/// is ``CoreIndex/limit``, which is defined from it, so the two cannot disagree.
public typealias PerCore<Element: ~Copyable> = InlineArray<8, Element>
