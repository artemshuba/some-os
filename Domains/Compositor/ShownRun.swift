/// The frames one life of the display showed: a run of frames, as the compositor shows them in
/// order.
struct ShownRun {
    /// Which life of the display showed them.
    let life: Int

    /// The first frame it showed.
    let first: Int

    /// The last frame it showed, so far.
    var last: Int
}
