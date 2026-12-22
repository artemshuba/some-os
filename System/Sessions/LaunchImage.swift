/// The image of one stage, from its launch's admission until its box takes it. A launch that comes to nothing drops
/// it, and an image in pages goes back.
///
/// A class: an image cannot be copied, and the stages of a launch are kept in an array.
///
/// - Context: Thread, as kernel code.
final class LaunchImage {
    private static let takenTwiceReason: StaticString = "the image of a launch was taken twice"

    /// The image, until ``take()``.
    private var image: ProgramImage?

    init(_ image: consuming ProgramImage) {
        self.image = .some(image)
    }

    /// The image, for its box, once.
    func take() -> ProgramImage {
        guard let image = image.take() else {
            panic(Self.takenTwiceReason)
        }

        return image
    }
}
