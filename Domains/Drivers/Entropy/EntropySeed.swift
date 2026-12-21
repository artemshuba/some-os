import someOS

/// Sixteen random bytes from the entropy device, for a key of another domain. Each seed is sent once, and
/// its sender keeps no copy.
public typealias EntropySeed = Pair<UInt64, UInt64>
