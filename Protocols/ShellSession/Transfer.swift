import someOS

// All wire types must satisfy the compiler's plain-data check.
extension ShellOperation: Transferable {}
extension ShellInput: Transferable {}
extension ShellOutput: Transferable {}
