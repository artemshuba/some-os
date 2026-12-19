/// Ends the program with `status`, after writing everything printed. A status other than 0 stays as it is;
/// 0 becomes 1 when any output or input was lost, as when `main` returns.
public func exit(_ status: Int32) -> Never {
    program_exit(status)
}
