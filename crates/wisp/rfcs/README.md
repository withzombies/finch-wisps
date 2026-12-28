# RFCs of `wisp`

Proposals for what `wisp` lacks next to Rails, Django, Laravel and Vapor. The form follows [the guide of the Finch repository](../../../../finch-lang/docs/rfcs/AGENTS.md). Nothing is built until a proposal is accepted.

| RFC | State | Where it belongs |
| --- | --- | --- |
| [0001 Sessions in a database](0001-sessions-in-a-database.md) | Implemented | `wisp`: a small change to a trait, and a new crate `wisp_sessions` |
| [0002 File uploads](0002-uploads.md) | Implemented | Finch reads bodies and multipart in pieces. `wisp` has the route, and a new crate `wisp_files` keeps the files |
| [0003 Reading and checking input](0003-validation.md) | Implemented | A new crate `wisp_input`. Paths in JSON errors are in Finch now, as `JsonError.path()`, and `wisp` does not use them yet |
| [0004 A cache](0004-cache.md) | Accepted, done in Finch | `sync.Cache` is there. `wisp` needs nothing |

The following were written on 24 December 2026, after [the comparison with seven frameworks](../../../docs/comparison/README.md). Those of `wisp` were **accepted** on the same day, except 0018. Those of other packages were accepted later that day. 0020 is still **proposed**, and is not to be built yet. What is built says so here.

| RFC | In one sentence |
| --- | --- |
| [0005 Testing](0005-testing.md) | A browser as a value, which keeps cookies and fills in forms. A crate `wisp_testing`. **Done** |
| [0006 Forms](0006-forms.md) | A refused form comes back with everything that was typed, and all mistakes on top. **Done** |
| [0007 Languages](0007-languages.md) | Routes for each language, and texts that do not compile if one is missing. **Implemented** |
| [0008 Settings](0008-settings.md) | File, variables and options become one struct, with every mistake at once, and `check` before a release. **Implemented** |
| [0009 Signing in](0009-signing-in.md) | Strangers cannot lock anybody out, and a new password ends every session. **Done** |
| [0010 Links that work once](0010-links-that-work-once.md) | For resets, invitations and addresses. A crate `wisp_tickets`. **Done** |
| [0011 Answers in pieces](0011-answers-in-pieces.md) | Large files and events without holding them in memory, and refusals before the body is read. **Done** |
| [0012 Conversations](0012-conversations.md) | Typed messages over a socket, and one way to end. **Implemented** |
| [0013 Routes and links](0013-routes-and-links.md) | An address is a value that registers a route and makes its links. Programs inside programs, and files that browsers keep for ever. **Done** |
| [0014 Work beside the server](0014-work-beside-the-server.md) | Named work that starts with the server, and one order for stopping. **Implemented** |
| [0015 Keys and forms](0015-keys-and-forms.md) | `Csrf` goes away. One set of keys, signed values and webhooks. **Implemented** |
| [0016 Watching a program](0016-watching-a-program.md) | Numbers of your own, and one id for a request and all that it caused. **Implemented**, except spans |
| [0017 Doors](0017-doors.md) | A test that visits every route as several people. **Done** |
| [0018 More ways in](0018-more-ways-in.md) | Codes from an app, passkeys, other services. **Not accepted.** It stays as a test of 0009 |
| [0019 One allowance](0019-one-allowance.md) | One limit for middleware and handlers, instead of two. **Done** |
| [0020 Localization](0020-localization.md) | Dates, numbers, plurals and checked texts in each language. **Moved to Finch, proposed there** |

Later ones:

| RFC | In one sentence |
| --- | --- |
| [0021 Done once](0021-done-once.md) | A request can be sent again any number of times, because its key is saved together with its work. A crate `wisp_once`, and `Idempotency` goes away. **Implemented** |
| [0022 Live pages](0022-live-pages.md) | A page shows what was saved on another server, because the news only says "look again". A crate `wisp_live`. **Postponed**, not to be built yet |

And those of other packages:

| RFC | In one sentence |
| --- | --- |
| [`wisp_orm` 0002 Times](../../wisp_orm/rfcs/0002-times.md) | Times that sort correctly on every database. **Done** |
| [`wisp_orm` 0003 Checking models](../../wisp_orm/rfcs/0003-checking-models.md) | Every difference between the models and the tables, in one test. **Done** |
| [`wisp_orm` 0004 Transactions and errors](../../wisp_orm/rfcs/0004-transactions-and-errors.md) | Transactions inside transactions, and errors that name the field. **Done** |
| [`wisp_orm` 0005 Migrations at work](../../wisp_orm/rfcs/0005-migrations-at-work.md) | Changing tables while people use them. **Done** |
| [`wisp_queue` 0001 Jobs that hang](../../wisp_queue/rfcs/0001-jobs-that-hang.md) | Limits, cancelling, and a timetable with time zones. **Done** |
| [`wisp_mail` 0001 Letters](../../wisp_mail/rfcs/0001-letters.md) | A letter written once, as text and HTML. **Done** |
| [`wisp_cli` 0001 Packages and shipping](../../wisp_cli/rfcs/0001-packages-and-shipping.md) | Packages from git, and a program in one file. **Done** |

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

## Where they meet

| | Decided so |
| --- | --- |
| Making links: 0007 and 0013 | `Path` of 0013. Step 2 of 0007 is then not built, and `Routes.each` works with paths that the words of a language hold |
| The token in forms: 0006, 0015 and `wisp_mail` 0001 | 0015 first. `carrying` of 0006 is then not built, and unsubscribing needs no exception |
| Checks before a release: 0008 and `wisp_orm` 0003 | One command, `check`. The models are one of its findings |
| Numbers of the queue: 0016 and `wisp_queue` 0001 | `families` of 0016 |
| Counting wrong passwords: 0009 and 0019 | 0019 first |
| Locks that are not free in time: `wisp_orm` 0004 and 0005 | A case of its own, `.lockTimeout`. Requests never repeat it, and migrations do |

## Order

Those above make those below smaller. Lines do not wait for each other unless they say so.

1. **What removes or changes most:** 0015 part B, then 0011, then 0013. Each later step would otherwise be written twice.
2. **Accounts:** 0019, 0009, 0010.
3. **Pages:** 0006 after 0015, then 0007.
4. **The database:** `wisp_orm` 0002, 0003, 0005.
5. **Running a program:** 0014, then 0008 after `wisp_orm` 0003. `wisp_queue` 0001 at any time, and 0016 after it.
6. **At any time:** `wisp_mail` 0001, 0012, and part A of 0015.
7. **Uploads:** what is left of 0002.
8. **Tests, after the others:** 0005, then 0017.
