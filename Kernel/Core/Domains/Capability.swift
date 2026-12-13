/// Something a box may use, named in its calls by a handle: the box's whole reach.
///
/// A box gets its capabilities when it is made, from whoever makes it, and never any other way:
/// there is no global name, no path and no call that finds one. Handle `n` names the `n`-th
/// capability handed in, from 1, so a zeroed register names nothing.
enum Capability {
    /// A console endpoint: what the box writes goes to the channel, and from there to the console,
    /// under the box's name.
    case console(ConsoleChannel)
}
