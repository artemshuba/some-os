#!/bin/sh
# Check the setups of the virtio devices in test-boot: the entropy device's two, one for each
# life of its domain, the block device's one and the GPU's two, one for each life of the display,
# in that order. QEMU 11.1.4 traces the offset in field 4 and the written value in field 6. Virtio
# 1.3, 3.1.1 and 4.2.3.2 put discovery after the driver has read back FEATURES_OK and before
# DRIVER_OK.
#
# Then the chains each device took (`virtqueue_pop`, with its queue in field 3, and how many
# descriptors the device writes in field 7 and reads in field 9), counted by that shape; the
# devices are told apart by their queues, in the order they first took a chain:
# - the entropy domain's first life gives one page whole, 1+0, and its second life each of its three
#   fills as a chain of the page's two halves, 2+0 (Domains/Entropy/Entropy.swift);
# - the disk domain asks for a sector past the end and the scribe's read, header, data and status,
#   2+1 twice; the scribe's write, 1+2; and its flush, a header and a status alone, 1+1
#   (Domains/Disk/VirtioBlockRequest.swift). The scribe's read past the end never reaches the
#   device. The scribe waits for each answer before it asks again, so the device takes them in
#   that order, which is checked too: a flush before the write would make nothing durable;
# - each life of the display sends three commands of a command and a response, 1+1, to find the
#   screen, make the resource and show it, and attaches its frame with a command, the memory entry
#   the kernel writes and a response, 1+2 (Domains/Display/GPUControl.swift); then it shows each
#   frame with two commands, 1+1: the first life frames 1 to 40, the second 41 to 120. So 246
#   commands and two attachments.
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
    $1 == "virtqueue_pop" {
        if (!($3 in device)) device[$3] = ++devices
        chains[device[$3] ":" $7 "+" $9]++
        if (device[$3] == 2) blockOrder = blockOrder (blockOrder == "" ? "" : ",") $7 "+" $9
    }
    $1 == "virtio_mmio_write_offset" && $4 == "0x44" && $6 == "0x1" {
        if (phase != "sized") fail("unexpected QueueReady")
        phase = "ready"
    }
    END {
        if (failed) exit 1
        if (setups != 5 || phase != "reset") fail("expected five setups and a final reset")
        if (devices != 3 || length(chains) != 7) fail("expected three devices to take chains of seven shapes")
        if (chains["1:1+0"] != 1 || chains["1:2+0"] != 3) {
            fail("expected the entropy device to take one request of one written descriptor and three chains of two")
        }
        if (chains["2:2+1"] != 2 || chains["2:1+2"] != 1 || chains["2:1+1"] != 1) {
            fail("expected the block device to take two reads, a write and a flush")
        }
        if (blockOrder != "2+1,2+1,1+2,1+1") {
            fail("expected the block device to take its two reads, then the write, then the flush, not " blockOrder)
        }
        if (chains["3:1+1"] != 246 || chains["3:1+2"] != 2) {
            fail("expected the GPU to take 246 commands and two attachments with their memory entries")
        }
        print "VIRTIO: every queue setup followed feature negotiation; the entropy device took three chains of two, the block device two reads, a write and a flush in that order, and the GPU 246 commands and two attachments"
    }
' "$1"
