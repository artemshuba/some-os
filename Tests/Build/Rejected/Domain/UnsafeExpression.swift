// expect-error: unsafe code is not allowed in a typed domain
import SwiftOS

/// Reads memory through a pointer it made itself: strict memory safety allows it once marked.
func peek(_ numbers: [Int]) -> Int {
    numbers.withUnsafeBufferPointer { buffer in unsafe buffer[0] }
}
