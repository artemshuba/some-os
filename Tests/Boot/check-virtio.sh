#!/bin/sh
# Check the setups of the virtio devices in test-boot: the entropy device's two, one for each
# life of its domain, the block device's two, one under the scribe and one under the storage domain,
# and the GPU's two, one for each life of the display, in that order. QEMU 11.1.4 traces the offset in field 4 and the written value in field 6. Virtio
# 1.3, 3.1.1 and 4.2.3.2 put discovery after the driver has read back FEATURES_OK and before
# DRIVER_OK.
#
# Then the chains each device took (`virtqueue_pop`, with its queue in field 3, and how many
# descriptors the device writes in field 7 and reads in field 9), counted by that shape; the
# devices are told apart by their queues, in the order they first took a chain:
# - the entropy domain's first life submits one page whole, 1+0 (checked on serial), then faults.
#   The reset may come before QEMU takes it (virtio 1.3, 3.3). The second life waits for each of
#   its three fills as a chain of the page's two halves, 2+0 (Domains/Drivers/Entropy/Entropy.swift);
# - a chain for the block device is a read, a header, data and a status, 2+1; a write, 1+2; or a flush,
#   a header and a status alone, 1+1 (Domains/Drivers/Disk/VirtioBlockRequest.swift). Under the scribe it
#   takes the disk domain's own read of a sector past the end and the scribe's read, its write and its
#   flush. The scribe's read past the end never reaches the device. Every client waits for each answer
#   before it asks again, so the device takes them in that order, which is checked too: a flush before
#   the write would make nothing durable;
# - under the storage domain, on a disk marked as new, it takes the disk domain's own read again, the
#   reads of the six superblocks and of the mark, and the first publication of a store. Each publication
#   ends as it must, in the writes of its objects and maps, a flush, the writes of both copies of its
#   superblock and a flush (Libraries/StoreFormat/Engine). The store is read back before the mark is
#   cleared, and that is flushed. Then the first life's commit stops at its first flush, where the domain
#   faults; the next life reads the six superblocks and flushes before it shows what it found; and the
#   author's three commits follow, with that of its diary after the first. Nothing else is ever flushed.
#   How large the disk is takes no request of the device: the disk domain knows;
# - each life of the display sends three commands of a command and a response, 1+1, to find the
#   screen, make the resource and show it, and attaches its frame with a command, the memory entry
#   the kernel writes and a response, 1+2 (Domains/Drivers/Display/GPUControl.swift); then it shows each
#   frame with two commands, 1+1: the first life frames 1 to 40, the second 41 to 120. So 246
#   commands and two attachments.
set -eu
export LC_ALL=C

awk '
    BEGIN {
        letter["2+1"] = "R"
        letter["1+2"] = "W"
        letter["1+1"] = "F"
        scribe = "RRWF"
        newStore = "RRRRRRRR" "WWWWF" "WWF" "R+" "WF"
        cutShort = "[RW]*WF" "RRRRRR" "F"
        commit = "[RW]*WF" "WWF"
        expectedOrder = "^" scribe newStore cutShort commit commit commit commit "R*$"
    }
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
    /^Taking exception 7 \[Breakpoint\]/ && setups == 1 && phase == "live" {
        firstFault = 1
    }
    $1 == "virtqueue_pop" {
        if (!($3 in device)) device[$3] = ++devices
        if (setups == 1) {
            if ($7 != 1 || $9 != 0 || firstPage) fail("unexpected first entropy request")
            firstPage = 1
        } else if (device[$3] == 1 && (setups != 2 || $7 != 2 || $9 != 0)) {
            fail("unexpected request after the entropy restart")
        }
        chains[device[$3] ":" $7 "+" $9]++
        if (device[$3] == 2) {
            shape = $7 "+" $9
            if (!(shape in letter)) fail("unexpected chain of the block device")
            blockOrder = blockOrder letter[shape]
        }
    }
    $1 == "virtio_mmio_write_offset" && $4 == "0x44" && $6 == "0x1" {
        if (phase != "sized") fail("unexpected QueueReady")
        phase = "ready"
    }
    END {
        if (failed) exit 1
        if (setups != 6 || phase != "reset") fail("expected six setups and a final reset")
        if (!firstFault) fail("expected the first entropy domain to fault before reset")
        if (devices != 3 || length(chains) != 6 + firstPage) fail("unexpected devices or chain shapes")
        if (chains["1:2+0"] != 3) {
            fail("expected the restarted entropy device to take three chains of two")
        }
        if (blockOrder !~ expectedOrder) {
            fail("expected the block device to take the requests of the scribe, then a new store, a commit cut short, an open and four commits, not " blockOrder)
        }
        if (chains["3:1+1"] != 246 || chains["3:1+2"] != 2) {
            fail("expected the GPU to take 246 commands and two attachments with their memory entries")
        }
        print "VIRTIO: every queue setup followed feature negotiation; the entropy device took three chains of two, the block device the requests of the scribe and then a new store, a commit cut short, an open and four commits, each flushed before its superblocks and after, and the GPU 246 commands and two attachments"
    }
' "$1"
