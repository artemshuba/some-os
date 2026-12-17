/// Prints the identity compiled into this system image.
@main
struct Version {
    static func main() {
        print(SystemIdentity.name, terminator: " ")
        print(SystemIdentity.version)
    }
}
