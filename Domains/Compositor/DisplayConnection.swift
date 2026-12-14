import Screen
import SwiftOS

/// The compositor's side of one life of the display: the life's link, and the display's frame
/// while the compositor holds it.
struct DisplayConnection: ~Copyable {
    /// Which life of the display this is, counting from 1.
    let life: Int

    /// The life's link.
    let link: DisplayLink

    /// The display's frame, between the display handing it over and the compositor giving it back.
    var frame: AttachedBuffer?
}
