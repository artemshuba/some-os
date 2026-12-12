// expect-error: initializer is inaccessible due to 'fileprivate' protection level

// Compiled as part of Drivers. Even a driver using an inferred type must go through its region.
public func mintRegister<Value: RegisterValue>(at address: UInt) -> Register<Value> {
    .init(address: address)
}
