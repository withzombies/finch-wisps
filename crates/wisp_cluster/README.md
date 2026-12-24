# wisp_cluster

Links between the nodes of one application. Every node accepts work from its
users on its own, also while it can reach nobody, and nodes pass on what the
others lack. The package moves entries and never reads them, so it suits
anything that can be merged. `src/ledger.finch` is a small complete example.

## What it promises

- An entry that one node saved reaches every node that is linked to it, directly
  or through others, unless that node's disk is lost first.
- Loss, delay, repetition, crashes and restarts change when entries arrive, and
  nothing else. All nodes end with the same entries.
- Entries arrive in an order that respects cause and effect. Whatever a node did
  after it had seen an entry comes after that entry.

It does not choose a leader or make anyone wait for a majority. Two nodes can
accept things that contradict each other, and the application must settle that
the same way everywhere. Stamps help: they put all entries in one order.

## How it works

**Stamps.** A node gives each thing it accepts a stamp from its `Clock`, a hybrid
logical clock: milliseconds since 1970 with a counter below them. A stamp is
larger than any that the node gave out or received before, so it respects cause
and effect even if the computer's clock is somewhat behind. A stamp and the
node's name identify an entry and order all of them.

**Versions.** A node must save its own entries in the order of their stamps. One
number for each node then says everything about what another node holds: "north
up to 81, south up to 64". It costs the same for ten entries as for ten million,
and nobody has to look through the data to see what is missing.

**Links.** Each node dials every other node and asks "I have this version, what
do I lack?" The answer comes at once if there is something, and otherwise when
something happens or after a second as a sign of life. Then the reader asks
again. There is no separate acknowledgement, since each question says what
arrived, and no difference between a new entry and one from a week ago. After a
long absence the answers come in batches of at most 500 entries or 4 MiB.

**Order in a batch.** Entries go out by stamp and then node, whichever node they
came from. A batch that had to be cut says exactly up to where it is complete, so
the reader never records more than it has.

**Notices.** A `Roster` holds small values that are never saved, such as who is
connected. Linked nodes hear each change, only the latest value is sent, and
everything a node announced is gone when the link to it breaks. Notices are not
passed on, so two nodes without a link between them do not see each other's.

**Files.** Entries should be small, so a picture stays in a file and an entry
mentions its name. `Replica.missingFiles` says which files a node lacks, and it
fetches each from the first peer that has it, half a megabyte at a time between
batches. Name files after a digest of their content, and check it in `keepFile`.
Until a file has been copied, losing the node that has it loses the file.

**Clocks.** Entries are judged by when they happened, so a wrong clock does harm.
Nodes compare their clocks with every message and all go by the middle one, which
leaves a difference of about the time a message takes. A node that starts while it
can reach nobody goes by its own clock until a link is up. A node refuses to talk to one whose clock differs by more than ten seconds
(`maxSkewMs`) and logs which way it is off. It also refuses entries with stamps
further ahead than that. Use a time service on every node.

## Security

Both ends prove that they know the secret before anything else is said. Each
sends a random number, and each answers with an HMAC-SHA-256 over its role as
dialer or acceptor, both names, both numbers and its time. A recorded handshake
is useless later, and a proof cannot be sent back to whoever made it.

**Everything after that is encrypted**, with ChaCha20-Poly1305 and keys that are
made by X25519 for each link and forgotten with it. The proofs cover the public
keys, so nobody in between can put in their own. The number of each message is
sealed with it, so a message that is changed, repeated, dropped or moved ends the
link. Traffic recorded today stays secret even if the cluster's secret leaks
later. Someone who watches still sees the names of the nodes, and how much they
say and when.

Peers behind a TLS proxy can be given as `wss://` addresses. For certificates
from an authority of your own, set `Settings.tlsConfig`.

Serve `cluster.accept` on a listener that only nodes can reach, never beside
the routes for users. It turns away any request with an `Origin` or a `Cookie`.

A node that knows the secret is trusted completely.

## Using it

Implement `Replica` over your storage, then:

```finch,ignore
let member = wisp_cluster.Membership.new(node: "north", secret: secret)?
let cluster = wisp_cluster.Cluster.new(
    member, replica, clock: clock, roster: wisp_cluster.Roster.new(beacon),
    settings: wisp_cluster.Settings(peers: ["10.0.0.2:7000", "wss://south.example"])
)?
```

Register `cluster.accept` at `wisp_cluster.path`, call `cluster.run(until: stop)`
beside the server, and ring the beacon after saving an entry.

- **List every other node on each node.** A node reads only from those on its own
  list. Entries do travel through others, but notices do not.
- **Take a stamp and commit its entry in one turn.** If a later stamp is saved
  first, another node can read past the earlier one and never ask for it.
- **Give a copied or restored database a new node name.** Otherwise it can give
  out stamps that the others believe they have.
- `isReady()` is false until each peer was caught up with or found to be away.
  `status()` and `families(prefix:)`, for a page of `wisp_metrics`, tell for each peer whether it is connected,
  when it was last heard, and how many entries it lacks.

## Tests

`src/simulation_tests.finch` runs several nodes on one task with a network that
drops, delays, repeats and reorders messages, and with crashes and partitions,
all decided by a seed. `src/link_tests.finch` uses real sockets.
