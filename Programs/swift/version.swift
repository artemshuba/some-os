/// Print the identity compiled into this system image. The startup stub passes one unused word.
@c(main)
public func version(_ argument: Int) -> Int32 {
    guard StandardOutput.write(SystemIdentity.name),
        StandardOutput.write(" "),
        StandardOutput.write(SystemIdentity.version),
        StandardOutput.write("\n")
    else {
        return 1
    }

    return 0
}
