# RFCs of `wisp`

Proposals for what `wisp` lacks next to Rails, Django, Laravel and Vapor. The form follows [the guide of the Finch repository](../../../../finch-lang/docs/rfcs/AGENTS.md). Nothing is built until a proposal is accepted.

| RFC | State | Where it belongs |
| --- | --- | --- |
| [0001 Sessions in a database](0001-sessions-in-a-database.md) | Implemented | `wisp`: a small change to a trait, and a new crate `wisp_sessions` |
| [0002 File uploads](0002-uploads.md) | Proposed | **The standard library** for reading a body in pieces and taking multipart apart. `wisp` for the route, a new crate `wisp_files` for keeping files |
| [0003 Reading and checking input](0003-validation.md) | Implemented, except paths in JSON errors | A new crate `wisp_input`. The standard library should say where in the JSON an error was |
| [0004 A cache](0004-cache.md) | Proposed | **The standard library**, as `sync.Cache`. `wisp` needs nothing |

## What makes something belong in the standard library

1. A program that is no web application wants it too.
2. It has one right behaviour, set by a standard or by correctness, and not a matter of taste.
3. Only the standard library can do it, or do it fast.

| | Wanted elsewhere | One right behaviour | Only possible there |
| --- | --- | --- | --- |
| Reading a request in pieces | Any server | Yes, RFC 9112 | **Yes.** `http.Server` reads the whole body before it calls the handler |
| Taking multipart apart | Any server | Yes, RFC 7578 | No, but it already writes multipart |
| Keeping files on a disk or in S3 | Yes | No, many choices | No |
| Checking input | Partly | No, messages and rules are taste | No |
| Where a JSON error was | Yes | Yes | **Yes** |
| A cache in memory | Yes | Yes, it is about races and bounds | Partly. Its speed depends on parts of `sync` that are private |
| Sessions | No | No | No |

## Order

1. **Sessions.** *Done.*
2. **Reading input.** *Done.* Paths in JSON errors wait for the standard library.
3. **Uploads.** The part in the standard library comes first, so ask for that early.
4. **The cache.** Useful, and the least urgent: a query by key takes less than 0.2 ms.
