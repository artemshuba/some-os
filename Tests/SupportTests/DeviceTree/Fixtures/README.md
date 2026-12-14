# Device tree fixtures

`qemu-virt.dtb` is the device tree QEMU 11.1.4 builds for the machine the boot tests run, the
flags of the Makefile's `QEMU_MACHINE_FLAGS` with the interrupt controller pinned to GICv2. QEMU
pads its blob to 1 MiB; `dtc` (DTC 1.8.1, installed with QEMU) rewrites it without the padding,
8075 bytes. It was made with these two commands:

```sh
qemu-system-aarch64 -machine virt,gic-version=2,dumpdtb=qemu-virt-full.dtb -accel tcg,thread=single \
    -cpu cortex-a72 -smp 2 -m 128M -display none -monitor none
dtc -I dtb -O dtb -o qemu-virt.dtb qemu-virt-full.dtb
```

It is committed and not rebuilt by `make`, so the host tests need neither QEMU nor `dtc`. Make it
again when the QEMU version or the machine flags change, and update the values `DeviceTreeTests`
expects. `dtc -I dtb -O dts qemu-virt.dtb` prints it as text.

QEMU fills `rng-seed` and `kaslr-seed` under `/chosen` with random numbers on every run, so a fresh
dump never matches this file byte for byte. The tests must not depend on the values of those two
properties.
