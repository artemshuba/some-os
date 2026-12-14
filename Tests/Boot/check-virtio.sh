#!/bin/sh
# Check the two setups of the entropy device in test-boot. QEMU 11.1.4 traces the offset
# in field 4 and the written value in field 6. Virtio 1.3, 3.1.1 and 4.2.3.2 put discovery
# after the driver has read back FEATURES_OK and before DRIVER_OK.
set -eu
export LC_ALL=C

awk '
    function fail(message) {
        print "VIRTIO: " message " at line " NR
        failed = 1
        exit 1
    }
    $1 == "virtio_mmio_write_offset" && $4 == "0x70" {
        if ($6 == "0x0") {
            phase = "reset"
        } else if ($6 == "0xb" && phase == "reset") {
            phase = "features written"
        } else if ($6 == "0xf") {
            if (phase != "ready") fail("DRIVER_OK before queue setup")
            setups++
            phase = "live"
        }
    }
    $1 == "virtio_mmio_read" && $4 == "0x70" && phase == "features written" {
        phase = "features checked"
    }
    $1 == "virtio_mmio_write_offset" && $4 == "0x30" {
        if (phase != "features checked" || $6 != "0x0") fail("unexpected QueueSel")
        phase = "selected"
    }
    $1 == "virtio_mmio_read" && $4 == "0x44" && phase == "selected" {
        phase = "checked"
    }
    $1 == "virtio_mmio_read" && $4 == "0x34" {
        if (phase != "checked") fail("unexpected QueueSizeMax")
        phase = "sized"
    }
    $1 == "virtio_mmio_write_offset" && $4 == "0x44" && $6 == "0x1" {
        if (phase != "sized") fail("unexpected QueueReady")
        phase = "ready"
    }
    END {
        if (failed) exit 1
        if (setups != 2 || phase != "reset") fail("expected two setups and a final reset")
        print "VIRTIO: both queue setups followed feature negotiation"
    }
' "$1"
