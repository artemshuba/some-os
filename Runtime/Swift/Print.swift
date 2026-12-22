/// Writes `string` and `terminator` to `target`, in one piece. The name and the form are the standard
/// library's, whose Embedded build prints only to the output.
public func print<Target: TextOutputStream>(_ string: String, terminator: String = "\n", to target: inout Target) {
    target.write(string + terminator)
}
