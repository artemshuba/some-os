// A domain imports this module and nothing else, and Embedded Swift does not import the concurrency
// library by itself: this module brings it, so a domain has tasks, task groups and actors.
@_exported import _Concurrency

/// What a typed domain runs: the entry point a domain's module gives the kernel.
///
/// The kernel starts a domain on a thread of its own, with a heap of its own, and runs ``run(_:)``
/// as the domain's first task, lending it the grant it was started with: the domain's whole reach.
/// A domain borrows its grant, so it cannot give away what it was lent. When ``run(_:)`` returns,
/// the domain has finished.
public protocol DomainProgram: SendableMetatype {
    /// The capabilities the domain is started with.
    associatedtype Grant: ~Copyable, Sendable

    /// The domain's name, which starts each of its lines.
    static var name: StaticString { get }

    /// The pages of the heap each life of it gets, all at once; it cannot take more, and one that runs
    /// out of them ends the domain. 64, 256 KiB, for a program that does not say.
    static var heapPageCount: Int { get }

    /// The domain's work, given its grant for as long as it runs.
    static func run(_ grant: borrowing Grant) async
}

extension DomainProgram {
    public static var heapPageCount: Int { 64 }
}
