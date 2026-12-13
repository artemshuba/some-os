// expect-error: initializer is inaccessible due to 'package' protection level
import SwiftOS

/// A console the domain was never handed, made from a slot number it guessed.
func forge() -> Console {
    Console(slot: 0)
}
