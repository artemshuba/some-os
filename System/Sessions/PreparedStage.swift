import Support

/// A program about to be started, with all that is not the launch's to make: its image is there, wherever it
/// came from.
struct PreparedStage {
    /// The name of the box of every installed program: a thread's name is part of the kernel's image. What the user
    /// is told has the program's own.
    private static let installedBoxName: StaticString = "installed program"

    /// The name the user typed.
    let name: [UInt8]

    /// The name of the box and its thread.
    let boxName: StaticString

    /// Whether the program is given an input.
    let readsInput: Bool

    let image: LaunchImage
    let words: BoxArguments

    /// The shipped `command` as a stage called `name`, with `words`.
    init(_ command: ShellProgram, name: [UInt8], words: BoxArguments) {
        self.name = name
        boxName = command.name
        readsInput = command.readsInput
        image = LaunchImage(.bundled(command.program))
        self.words = words
    }

    /// An installed program with `image` as a stage called `name`, with `words`.
    init(installed image: consuming StagedImage, readsInput: Bool, name: [UInt8], words: BoxArguments) {
        self.name = name
        boxName = Self.installedBoxName
        self.readsInput = readsInput
        self.image = LaunchImage(.staged(image))
        self.words = words
    }
}

extension LaunchDecision.Stage {
    /// The stage ready to start, when nothing has to be fetched for it; nil for an installed program.
    var prepared: PreparedStage? {
        guard case .shipped(let command) = program else {
            return nil
        }

        return PreparedStage(command, name: name, words: words)
    }
}
