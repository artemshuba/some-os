// expect-error: a typed domain imports someOS, the protocols and the libraries, and nothing else
import Drivers
import ShellSession
import someOS

/// Receiving an input batch cannot grant direct access to the serial port.
func bypassSession(_ input: ShellInput, port: borrowing Drivers.Console) -> UInt8? {
    port.receive()
}
