// expect-error: consumed more than once
import SwiftOS

/// Keeps a console and gives the same one away: a right copied.
func share(_ console: consuming Console, with keep: (consuming Console) -> Void) {
    let mine = console
    keep(console)
    _ = mine
}
