/// Something a box is handed when it is made: the box's whole reach.
///
/// A box gets its capabilities from whoever makes it, and never any other way: there is no global
/// name, no path and no call that finds one. Each becomes a slot the box holds, in the same table as
/// typed domains' capabilities; handle `n` names the slot of the `n`-th capability handed in, from
/// 1, so a zeroed register names nothing. A handle whose capability is withheld names nothing either,
/// and those after it keep their numbers.
enum Capability {
    /// A console endpoint: what the box writes goes to the channel, and from there to the console,
    /// under the channel's name.
    case console(ConsoleChannel)

    /// A console's input: what its owner delivers, the box reads, and can do nothing else with.
    case input(ConsoleInput)

    /// The writing end of a pipe: what the box writes, the holder of the other end reads.
    case pipeWriter(BytePipe)

    /// The reading end of a pipe.
    case pipeReader(BytePipe)

    /// What the box's slot reaches.
    var slotContent: SlotContent {
        switch self {
        case .console(let channel): .console(channel)
        case .input(let input): .input(input)
        case .pipeWriter(let pipe): .pipeWriter(pipe)
        case .pipeReader(let pipe): .pipeReader(pipe)
        }
    }
}
