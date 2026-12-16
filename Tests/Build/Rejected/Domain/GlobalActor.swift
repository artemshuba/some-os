// expect-error: the attribute @globalActor is not allowed in a typed domain
import someOS

/// An actor every instance of the domain would share, made in whichever came first.
@globalActor
actor Registry {
    static let shared = Registry()
}
