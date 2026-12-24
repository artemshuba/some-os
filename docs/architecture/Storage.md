# Block storage and the object store

[Architecture](../ARCHITECTURE.md) · [Invariants](../INVARIANTS.md) · [Testing](../TESTING.md)

The direct boot profile uses a data disk of its own. The interactive system opens the store
on a [disk beside the boot disk](#the-data-disk-of-the-interactive-system). The
[block driver](../../Domains/Drivers/Disk/) owns the device. [Storage](../../Domains/Services/Storage/)
uses its service to publish immutable objects and revisions. Applications hold
collection capabilities and never need a block address.

- [Disk protocol](#the-disk) and [on-disk format](#object-format-and-publication)
- [Reclamation](#reclamation) and [space pressure](#history-and-space-pressure)
- [Client sessions](#the-storage-domain) and [commit recovery](#commit-recovery)
- [Large values](#large-values) and [inspection](#inspection-and-repair)

`make run` reuses a sparse data image. `make run-fresh` replaces it. The disk is
initially 1 GiB unless `DISK_SIZE` overrides the size. [disk-image.py](../../Tools/disk-image.py)
prepares a separate file and publishes a new image with a hard link. Concurrent creators
check an existing image's size without overwriting it.

## The data disk of the interactive system

`make run-uefi DATA_DISK=<image>` attaches a raw image next to the boot disk. The system uses
the first block device that is [not the boot disk](Boot.md#persistent-boot).
[DataDisk](../../System/Startup/DataDisk.swift) starts the disk and storage domains over it
through [StorageDomains](../../System/Storage/StorageDomains.swift), the setup the direct
profile's demonstrations use too. The store takes the whole disk, from block 0.

The kernel never grants the right to make a store here. A disk without one stays as it is, even
when it bears the mark of a new extent. The storage domain sends one `StorageFinding`, and the boot
summary and `about` show it in a `Data disk` row: `Store, 3 MiB`, `No store`, `Unusable`
or `Timeout`. The reason is on the domain's serial line. A machine without a data disk has no row.

The two domains serve this one store to every service that has a right to a collection of it, for the
whole session. [DataDisk](../../System/Startup/DataDisk.swift) alone starts and ends them:

| Service | Its right |
| --- | --- |
| [Web server](Networking.md#the-published-site) | To read the collection `site` |
| [Publisher](Networking.md#publishing) of the site | To read and change it |
| [Programs domain](Domains.md#installed-programs) | To read the collection `programs` |

Together they keep at most four sessions open, two for the server and one for each of the others: as many as
the storage domain has. A
[SupervisedStoreRight](../../System/Storage/SupervisedStoreRight.swift) serves a holder that may start again. Each
new life of the storage domain sends the current life of the holder a new right, and each new life of the holder
gets the current right at once. Two rights can wait for a holder, and later ones are dropped, so every
holder takes them in a task of its own, also while nobody asks it for anything.

Without a network card the two rights to the site end before the prompt appears, and the programs keep the store.
A disk without a usable store, or one that does not answer within three seconds, has all rights and both domains
ended by then, and the system starts without it.

`shutdown` ends the holders first: the network with the server and the publisher, then the programs domain. Then
the kernel lets the rights go, the storage domain has no client left, and the disk domain nobody that asks it.
All of them have the same three seconds. When one still waits for the disk after that, the line
`data disk timeout` says so, the store is closed under it, and the shutdown goes on. The last line about the disk is
`data disk closed after 1 lives of the storage domain, all pages returned`. It compares the machine's pages, slots
and thread stacks with those before the services started, and says `resources held` when any is missing.

### Installing programs

A program that no kernel carries reaches the system on the data disk. The guest has no way to receive a file
yet, so the build host puts it there:

```sh
make program-disk PROGRAMS=stamp PROGRAM_DISK_IMAGE=build/programs.img
```

It makes the image when there is none and ends with the list of what is on it.
[ProgramDisk](../../Tools/ProgramDisk/) runs the store engine of the kernel over
[an image file](../../Tools/ProgramDisk/FileMedium.swift), so the image is one a machine could have written.
It reads and writes only the blocks the engine asks for. The size of the image does not matter.

- **What is stored.** The collection `programs` keeps no history. Its entry `manifest` is a
  [ProgramManifest](../../Protocols/ProgramLibrary/ProgramManifest.swift): the name, description, input use, image
  size and image SHA-256 of every program, in the order of the names. The image of `stamp` is the large
  value `image.stamp`. A store has no way to list its entries, so the manifest is what names them.
- **One commit.** An installation publishes the image and the new manifest together. Whoever reads both from
  one snapshot never sees a new entry beside an old image. When the disk is full the tool makes room once and
  tries again.
- **What is refused.** The tool checks the name and description as the shell would, the file as the kernel's
  [ELF reader](../../Kernel/Support/Box/ELFImage.swift) would, and that a box has the page frames for its
  segments, stack and translation tables. A refusal leaves the disk as it was. These checks protect the user of the
  tool. They are no reason for the system to trust a disk.
- **Limits.** An image has at most 256 KiB, the page frames of one box. The manifest is one object with room
  for about 500 programs.

The tool locks the image while it has it open, which QEMU does not notice. Never install on the image of a
running machine: both would publish over each other's store.

`make run-uefi DATA_DISK=build/programs.img` boots a system that lists `stamp` in `help` and runs it. What happens
between the name and the first instruction is in [Installed programs](Domains.md#installed-programs).

To have a published site on the same disk, name its image: `make run-site` installs `PROGRAMS` on
`build/site-disk.img` before it boots.

## The disk

The disk domain (`Domains/Drivers/Disk`) drives the virtio block device and serves its clients over a
channel of `BlockRequest`s (`Protocols/Block`); the scribe (`Tests/Guest/Domains/Scribe`) is its client.

1. **What the disk is.** At its start the disk domain reads `capacity`, the configuration's first
   field, 64 bits, in 512-byte sectors, and the agreed features: `VIRTIO_BLK_F_RO`, which makes it
   refuse writes, and `VIRTIO_BLK_F_FLUSH`, without which nothing makes an answered write durable
   (virtio 1.3, 5.2.3 to 5.2.6.2). It tells a client that asks (`BlockGeometry`).
2. **A request is a chain.** `VirtioBlockRequest.perform` writes the 16-byte header, `le32 type`,
   `le32 reserved`, `le64 sector`, at the start of a page of its own, and `0xff` at byte 16, where
   the device writes the status; then it builds the chain: the header, which the device reads; the
   data, which it reads for a write and writes for a read; and byte 16 of the header's page, which
   it writes last (5.2.6). The domain writes the command and the sector, the kernel only where the
   pages are. The status maps to a `BlockResult`: `OK` to done, `UNSUPP` to unsupported, `IOERR`
   and a status the device never wrote to a device error. The status is read only when the device
   says it wrote the data of a read and the status (`UsedChain.writtenByteCount`): a device may
   say less than it wrote, and the driver may trust only what it says (virtio 1.3, 2.7.8.2), so a
   shorter answer makes the request unavailable.
3. **The protocol.** A `BlockRequest` is an operation, measure, read, write or flush, a sector, an
   optional `PageBuffer` and the `Sender<BlockReply>` to answer on; a `BlockReply` is a `BlockResult`,
   the buffer back, and for a measure the disk's `BlockGeometry`, which takes no request of the device. The client's buffer goes into the chain and back to the client in the answer, never
   copied. The disk refuses a request before its device sees it when the buffer is missing or not
   a whole number of sectors, when the sectors reach past the end, when it writes a read-only disk, or
   when it asks for a flush the device does not have. It serves until its receiver finds the channel closed: the last client let go. A client
   makes an answer channel for each request and sends its only sender in the request: a disk that
   ends, or drops the request, without answering closes that channel, so the client's wait ends
   with `.closed` instead of never. Whether a write it never had an answer for was done is not
   known; the client does not try it again.

## Object format and publication

`Libraries/StoreFormat` says how a store lies on blocks of 4 KiB, and does everything with it that
needs no disk of its own; the storage domain, below, gives it one. Its medium is a protocol,
`StoreMedium`: read, write and flush. Its engine, `StoreEngine`, keeps a store of 1 MiB to 2^48 blocks, and
opens one by reading at most eleven blocks, whatever its size.

**An object** is a header, its links to other objects and a payload, in at most 16 whole blocks. Its name
is the SHA-256 of those bytes (`Digest`), so an object never changes: a new version is a new object. The
header names the payload's type and version (`Schema`), and a type writes and reads its own payload
(`StoredValue`). What a client gives is checked and hashed once, as a `ClientObject`.

1. **The layout** (`StoreLayout`) follows from the number of blocks alone. The superblocks and the
   allocation maps have places of their own at both ends of the store, each in three slots and two
   copies. Between them lies the pool, where all objects are, after two bitmaps kept for a collector.
2. **An allocation map** has a bit for each block of a zone of 126 MiB, and a map above has an entry
   for each of 100 under it, with its digest and its free blocks (`BlockMap`). Finding a free block
   reads one path of maps. A zone nothing was stored in has no map written, so a large disk is
   formatted as fast as a small one.
3. **A link** is an object's digest and where it lies (`StoredLink`), so the store needs no index of
   its objects. On the disk the addresses follow the object, under a seal (`ObjectSeal`) that also
   says where the object itself lies; the digest covers the value alone, and no address reaches a
   client. The store's own objects have two copies, a client's has one.
   An object lies in one run of blocks. When none so long is found, it lies in up to 16 pieces, and the link
   names a list of them, a block in two copies (`FragmentDescriptor`). Blocks free in small holes are so as good
   as any. The search looks at no more than 8 zones (`BlockMap.takeRuns`), takes all pieces from the last of
   them, and goes on from there for the next object, so it finds longer runs further on, and a put costs a few
   reads on a disk of any size.
4. **Entries, collections and histories** are B+ trees of one-block nodes (`StoredTree`). A change
   writes a path of new nodes and shares the rest with the tree before. Replacing one entry writes
   15 blocks in a store of 3 MiB and 35 in one of 1 TiB with trees of four levels.
   A value larger than an object (`LargeValue`) is a length and such a tree of its pieces, each an object of
   65,424 bytes but the last. Writing a run of bytes writes the one or two pieces it lies in, a path of the
   tree and, once, at the commit, the object that names the tree. In a value of 1 GiB that is 24 blocks,
   beside the commit's own. The value before is left whole, so a write that fails changes nothing. Cutting off
   the end costs one path, however much goes (`StoredTree.ending`).
5. **A publication** (`Publication`) is what a commit ends in: its objects and maps are written where
   nothing refers to them, then a flush, both copies of the superblock, and a flush. A loss of power
   leaves the store before or the one after, each with everything it reaches. A superblock names the current state and the one before the last commit, and the
   histories apart from both, so that letting old revisions go changes neither state.
   `StoreEngine.commit` publishes a new state; `checkpoint` and `removeRevisions` publish the same one.
6. **Opening** (`StoreOpening`) takes the newest whole publication, requires the one before it to fit,
   and checks every root before writing a missing superblock copy. After a repair it flushes and
   requires both copies of each protected publication on disk. A store is made only in an extent
   whose first block bears the mark of a new one (`FreshMark`), which says where the extent starts
   and how large it is. Both a new format and one resumed with its mark still present check the
   root and the allocation paths to its two copies before clearing the mark, each in both its copies: one
   that is not there is written again, and the disk is refused when it does not keep that either.
   If a parent map cannot be read again on the way to a zone, opening fails with the mark still
   present. The next open checks the whole path again.

## Reclamation

A block reachable from either of the two recoverable publications must remain intact.
`StoreEngine.startReclaiming` begins a cycle. The storage service calls `reclaim`
one step at a time, allowing commits to run between steps.

1. **Choosing** (`HistorySelection`). Of a collection's older revisions the last 15 stay, and then fewer
   the older they are (`AgeRule`): 35 of 100, 142 of a million. Of those, the newest of all collections
   first, as many stay as fit a fifth of the pool, or half of what would be free without them. A
   revision costs the blocks nothing else that stays needs; one that does not fit is passed over, and
   older ones are still tried, with a bound on the work in vain.
2. **Pruning** (`HistoryPruning`). The others leave the histories, up to 512 in one publication.
3. **Walking** (`RootWalk`, `StoreWalk`). First the same state is published again if the publication
   before leads to anything else. From there, and from what the open sessions pin (`Pins`), every link is
   followed. Two bits for each block say what was found (`BlockMarks`): in
   memory when they fit, or in the two bitmaps after the superblocks. At most 64 objects wait on the way
   down; one that has to leave is found again by its mark, so a chain of any length takes a few reads an
   object. Of an object in pieces both lists and every piece are marked, from the list; when neither copy of
   that is whole, the cycle ends and frees nothing. The pieces of a large value are marked from their tree, and
   none is read. A block taken meanwhile is marked as it is taken, before anything is written there.
4. **Sweeping** (`BlockMap.free`). What has no mark becomes free, up to 16 zones in one publication. It
   takes no block of the pool, so a full store can do it. An error before this frees nothing.

`StoreLayout` sets aside two reserves of 98 blocks each. An ordinary change
must leave both reserves intact. A failed request reports the space required.
`CommitRoom` allows a removal-only commit to use the first reserve. A single-name
removal can also use the second, so it remains possible to delete an entry on a
full store. Under pressure the commit can discard the preceding revision.

## The storage domain

Four typed domains keep a typed value across boots, each with only the right it needs. The author
(`Tests/Guest/Domains/Author`) may write two collections, its document's and its diary, and knows no disk; the
reader (`Tests/Guest/Domains/Reader`) may read the first; the storage domain (`Domains/Services/Storage`) keeps the store
in its part of the disk and has no device; the disk domain drives the device and knows no store.
`Protocols/Store` is what a client imports. `StorageDemonstration` starts the two clients, after the
scribe's round, over the same port, on a `StorageRound`: the disk domain and the supervised storage
domain, which `StorageLimitsDemonstration`, `StorageSpaceDemonstration` and `LargeValuesDemonstration` use too.

The storage domain is told where on the disk its store starts, and takes everything from there to the
disk's end: the disk domain says how much that is, whether it can be written, and whether a write can be
made durable (`DiskExtent`). It opens the store it finds; it makes one only where the disk bears the mark
of a new one and its grant lets it (`StorageGrant.mayMakeStore`), as on the images that
`Tools/disk-image.py` makes. Whatever else it finds, it says why it opens nothing (`StorageRefusal`), writes
nothing and ends: `make test-unfit-disks` boots on ten such disks, and `make test-large-disk` on one of
1 TiB.

- **What a client holds.** A `Store` is the right to one collection, to read it or also to write
  it: the kernel chose which when it made the channel, so the client never names a collection.
  `snapshot()`, `snapshot(revision:)` and `begin()` open sessions. A `Snapshot` reads one revision,
  which never changes, and may be sent to another domain. A `Transaction` collects changes nobody else sees;
  `commit()` consumes it and returns the snapshot of what it made, and one that is dropped is
  aborted. Each is a sender on a channel of its own, so dropping it is all an ending needs. A
  `Key<Value>` names an entry and its type; an `ObjectID<Value>` names one version of a value.
- **What travels.** Every request carries the only sender of its own answer's channel. A value is
  encoded in the client, in pages of its own allowance, and those pages go to the storage domain,
  to the disk domain and to the device, and come back, never copied, but for an object in pieces, each of
  which goes through pages of the storage domain's. A read takes two requests:
  how many blocks the object has, then a buffer of that size.
- **Who may see what.** A digest opens nothing. `SessionState` keeps the objects a session was
  shown (`KnownObjects`): under a name of its entries, as a link of one it read, or stored by it. It reads, names
  and links to those alone. Without the check of links a client could store an object that links to
  a digest it worked out, read it, and so be shown what it never reached. The right is the
  session's, not the client's: the author holds its diary by one right and is refused it through
  the other. All this is checked in the storage domain, which answers messages and trusts no
  client's library. A type whose name starts with `store.` is the store's own, and no client stores
  one.
- **One at a time.** Each client and each session has a task on one actor, `StorageService`. An
  actor lets another task in wherever one waits, and a write or a commit waits for the disk, so
  `SharedStore` hands the engine itself to one task at a time. Tasks wait at a `Turnstile`: for a
  channel nobody sends on, whose closing wakes them.

### Commit recovery

- **A collection has one transaction.** `begin()` beside an open one is refused, `.busy`. One whose
  client dropped it, or was cancelled in its commit, is not in the way: `begin()` waits until it
  is over. The storage domain knows it by `Receiver.isAbandoned`: no sender is left. So a client
  that never heard how its commit ended, `.outcomeUnknown(base:)`, learns it from the base of its
  next transaction.
- **When a commit fails halfway,** nobody knows which root the disk holds (invariant 26). The
  storage domain leaves the request unanswered and ends; the next to open the store finds out.
- **A life ends, and the next opens the store.** The storage domain is supervised on a fresh grant
  for each life, and keeps nothing a next life needs. The kernel's `StorageLives` holds what
  outlives it: a sender to the disk domain, of which each life gets a second
  (`DomainServices.duplicate(_:heldBy:)`), so the disk domain never finds its last client gone
  between two lives; and a `StoreRight` for each client's right, the channel on which its holder
  gets it at each life. What a life had queued at the disk domain stays queued, and is served before
  anything the next life asks, so an open never misses a superblock that was on its way. When the
  supervisor lets the domain go, the kernel drops both, the disk domain ends, and a client that waits
  finds no store.
- **What the author does about it.** Its commit throws `.outcomeUnknown(base:)`. It waits for its
  right at the next life, begins a transaction, and compares its base: past the old one, the commit
  was done and is not repeated; otherwise it commits again. `StorageFault` names the four points at
  which a life can fault on purpose in its first commit: before the first flush and before the
  superblock the old root stands; with the first copy of the superblock on its way and before the
  answer, the new one. In the third the next life finds one copy, and writes the other.

### Clients and limits

- **The reader.** It opens a snapshot by its own right, and is sent another by the author; both read
  the same document. A transaction is refused it, and so is every change it asks for message by
  message on a session that only reads (`HandmadeSession`), as a program without the protocol's
  library could; no refusal gives a buffer back. It knows what the author's diary says, works out the page's digest
  (`ObjectID(of:)`), and is refused the page. Then the author commits two revisions more and ends:
  both snapshots still show the old one, and the reader finds the next by its number. The reader shares no code with
  the author; they agree on the schema, which each object carries.
- **The limits.** An object has at most 65,488 bytes and 512 links. The storage domain keeps 4
  sessions at once, shows each at most 256 objects, and lets a transaction change at most 512 names;
  a collection has as many entries as were added, and a store 512 collections. Each limit is an error
  its client gets, and never the storage domain's end. `make test-storage-limits` gives the hoarder
  (`Tests/Guest/Domains/Hoarder`) a store over the whole disk: it reaches each limit, fills four transactions on
  four collections at once, and commits them. That takes about 480 KiB of the storage domain's heap, and
  some 650 while it makes room on a disk that is short of it. At the end each of the 2,048 names stands for a
  large value that its transaction changed, whose pieces' tree the domain keeps from being freed: about 1
  MiB, while it makes room. A large disk adds the maps it keeps in memory, some 30 of 4 KiB at most, so the
  domain may take 2 MiB.

### History and space pressure

- **History.** A collection keeps its older revisions or does not, as its client's right says
  (`StoreClient.keepsHistory`), and its first commit settles it: a right that says otherwise later may
  read it, and begins no transaction. The right to a collection is the right to all the revisions it
  keeps. `snapshot(revision:)` finds one in the tree of its history, and `revision(before:)` says which
  is the newest before another: a client does not count on every number being there. Revision 0 is the
  empty collection, and one that is not kept is an error, `.noSuchRevision`. The author's diary keeps no
  history. `restore(revision:)` in a transaction has
  its entries be an older revision's, and its commit makes them the next revision: nothing is
  undone, history only grows, and no object is written again. A transaction always starts from the
  newest revision, so one asked for on an older is refused. At the end of each boot the author
  goes back to revision 1; the next boot finds the first edition there, looks at the revision
  before, restores that and goes forward from it. A boot cut short before the way back left its
  last edition as the newest, and the author goes on from it.
- **Making room.** One task of the domain's runs the cycles (`SharedStore.makeRoom`), and sleeps until there
  is one to run: when little room is left (`StoreEngine.needsReclaiming`), or when a client was refused for
  want of it and something changed since the last began (`Housekeeping`). It takes the engine as a
  session does, for one step. After a step, a session that waits comes before the next, so a client waits
  for one step at most: the reads of one object and of one list of pieces, or one publication.
- **What a session keeps.** Everything a session can reach is under the entries it reads, or under those it
  was shown something in before, or was stored by it. `SessionHold` pins these, in the same turn of the
  engine that found or wrote them. Its end lets them go; when another task has the engine just then, that is
  done as the engine comes back. Pins are in memory alone: a life that ends takes them with it, and its
  clients' sessions are over as well.
- **Waiting for room.** A client that is refused for want of room hears `.full` when making room would give
  none, and otherwise `.reclaiming` with a `SpaceTicket`. The ticket holds nothing and grants nothing: it
  says how many blocks have to be free, and how many the transaction had stored by then, which the client
  stores again when it starts over: of a large value the lists of its pieces count too, which each write makes
  anew. A client need not start over: it may wait with its transaction open and ask the same again, and
  `Transaction.commit(waitingForRoomIn:)` does so for the commit. `Store.waitForSpace` sends it back, and the answer comes when the cycle
  ends (`SpaceWaiter`), or at once when there is room. A client that waits is an entry in a
  list, not a task, so the storage domain goes on serving it. It waits for one whole cycle more when something changed during the
  first, and then hears `.full`: so nobody waits for ever, and a client that repeats what was refused
  comes to an end. When the storage domain ends, the channel closes, and the client asks the next life.

### Large values

- **Values larger than an object.** A `LargeKey` names an entry that holds bytes. A client reads and writes
  them at any offset, at most 65,424 in one call (`LargeBytes`, `Transaction.write(_:at:count:from:)`), cuts
  off the end and renames the entry; a `Key<Value>` of the same name is refused, `.wrongSchema`. So nobody
  ever holds all of such a value in memory, the storage domain at most two of its pieces. What a transaction writes is
  in the store at once and in no revision: its edits keep a `LargeDraft` for the name (`SessionEntries`), and
  the commit writes the object that names the pieces' tree. A draft's tree is pinned, and the next one takes
  its place, so what a transaction writes over makes room for what it writes next. When a walk began
  in between, the older tree stays pinned beside the newer until the walk ends: the walk does not look under what is newer than itself
  (`Pins.replace`). A session is never shown the store's own objects of such a value.

### Inspection and repair

- **Reading all of it.** The disk may spoil what nobody reads, and a reader takes the second copy when the
  first is bad and tells nobody. A scrub (`StoreEngine.startScrubbing`, `goOnScrubbing`) reads everything
  both publications and the open sessions lead to, with both copies of what has two: the superblocks, the
  allocation maps from the top one down, then every object by the walk that making room uses
  (`StoreWalk`), which for a scrub reads values and pieces as well, notes damage and goes on past it. At the end
  it holds the maps against what it found: no block in use may be free. One bad copy is written again from
  the whole one, flushed and read back. A value has one copy: when that is bad, it is counted as lost, and
  so is anything with two bad ones, and what only that leads to is not read. A map that was whole may fail
  when it is read again on the way to others, or to hold it against what was found: the report counts what was
  passed over for that, and does not call the store whole.
- **Who asks for it.** An inspector, over a right of its own (`StoreInspector`, `InspectionRight`), which leads
  to no collection. It hears a `ScrubReport`: how much was read, how many copies were bad and are whole
  again, how many objects are lost, the first block of each, and what was passed over. The scrub takes the engine for a step
  as making room does, so sessions go on meanwhile (`SharedStore.scrub`). There is one set of marks: a scrub
  waits for a cycle that is under way, and a cycle that begins ends the scrub, as clients may wait for
  the room. Its report is then not complete, and asking again starts from the beginning. An inspector that waits no more has
  dropped its end of the request's `wish`, which ends the scrub at its next step. Nothing asks by itself yet.

If both copies of the latest superblock are lost, the disk can look like an interrupted
publication. Opening it can recover the preceding revision. A scrub cannot reconstruct
an object without a verified copy.

The API exposes collections and immutable objects. File identities across renames,
directory entries, hard links, open-but-unlinked files, sparse holes and independent
write durability would require additional semantics.

## Current constraints

| Design choice | When to revisit it |
| --- | --- |
| The disk serves one request at a time with one header page. Clients ask for its geometry on the same channel. No partitions, no cache, no discard or write-zeroes; a flush reaches the device only when it offers `FLUSH`. | Several requests in flight at once. |
| A client that waits for room gets none kept for it: another may take it first, and then it waits again. One that gives up keeps its place among the 16 until the cycle ends. Nobody is told when room comes after a wait ended in `.full`. The author waits for none. | Many clients that compete for the last room, or one that must not be overtaken. |
| An object in pieces stays so until its value is stored again: nothing moves objects to make longer runs. Each piece is read and written by itself, through a buffer it is copied from or into. | A store that has been nearly full for long, whose large values are read often. |
| A domain whose clients have all left ends only once the cycle under way has: about two seconds on an empty disk of 1 TiB, in QEMU, and longer on a full one. | A machine that must turn off at once. |
| The walk that finds free blocks reads every object that has links, each time. Marks of more than four zones go to the disk. One object of a client's that is damaged and has links ends the cycle, and nothing is freed while it is reached. | A disk so large that a cycle takes too long beside its clients, or one that loses blocks. |
| The author settles only a commit the storage domain ended in. Ended under any other call, it gives up with a line. | A client that must go on through every end of a service it uses. |
| The storage domain is trusted to stay in its blocks, as its right to the disk reaches all of it. It keeps 4 sessions at once, whoever opens them, so one client can leave the others none, and serves one request for the store at a time; its clients are queued before it starts. | A second client of the disk that must be safe from it; clients that come later. |

## Verification

[read-store.py](../../Tools/read-store.py) is an independent host decoder.
`make test-store-images` checks the format and `make test-store` checks successive
boots. For commit interruption, pressure, fragmented values and repair, see the
[storage test targets](../TESTING.md#the-steps-of-make-test).

- **Model-based traces.** A trace is a list of steps, 64 bits each, that a seed makes (`Libraries/StoreTrace`).
  What a step does is worked out from the state it meets, so any part of a trace is one, and what goes wrong
  is shortened by leaving steps out. `TraceRunner` has a store do the steps and holds each answer against
  `TraceModel`, which keeps of every value the seed its bytes are made from. After a loss every collection must be at its
  last answered commit, or at the one that was under way, with all of it. There are two stores to do it. On
  the host it is the engine on a simulated disk, where the power goes, requests are refused, copies go bad
  and things are destroyed (`make test-storage-trace`). In the kernel it is the storage domain, as a client sees it:
  the replayer (`Tests/Guest/Domains/Replayer`) reads its trace from the store by a right of its own, and the storage domain
  faults in the middle (`make test-storage-replay`).
