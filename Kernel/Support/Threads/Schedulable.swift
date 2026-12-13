/// A thread as ``RunQueue`` handles it: an object with an identity and a state the queue keeps.
///
/// Two conform: the kernel's thread, and the host tests' stand-in, which lets the queue's decisions
/// be tested with no stack and no context switch.
public protocol Schedulable: AnyObject {
    /// Where the thread is in its life. Only the run queue changes it once the thread is handed
    /// to it.
    var state: ThreadState { get set }
}
