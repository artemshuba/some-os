import someOS

// Both wire types must satisfy the compiler's plain-data check.
extension ShellInput: Transferable {}
extension ShellOutput: Transferable {}
