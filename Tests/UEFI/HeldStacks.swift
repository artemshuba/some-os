import Arch

/// Thread stacks taken from the kernel, so that a command finds none. The direct kernel's starvation test
/// holds its own the same way: neither image may compile the other's test sources.
struct HeldStacks: ~Copyable {
    /// One stack and those taken before it. An array cannot hold a value that cannot be copied.
    private final class Link {
        var stack: ThreadStack?
        var next: Link?

        init(_ stack: consuming ThreadStack, next: Link?) {
            self.stack = .some(stack)
            self.next = next
        }
    }

    private var first: Link?

    /// Takes stacks until the kernel has none left.
    mutating func takeAll() {
        while let stack = try? KernelHeap.makeThreadStack() {
            first = Link(stack, next: first)
        }
    }

    /// Returns the stack taken last, if there is one.
    mutating func returnOne() -> Bool {
        guard let link = first else {
            return false
        }

        if let stack = link.stack.take() {
            KernelHeap.returnThreadStack(stack)
        }

        // Unlinked one at a time: releasing the whole chain at once would recurse through every link.
        first = link.next
        link.next = nil
        return true
    }

    mutating func returnAll() {
        while returnOne() {}
    }
}
