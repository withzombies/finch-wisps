# Faults found while comparing and proposing

Found on 24 December 2026 at `90d5b11` with Finch `2704fca6`. None is repaired yet. *Run* means that somebody made it happen, *read* that it was only seen in the code. The RFC in the last column repairs it too, but most can be repaired without.

| Fault | How it is known | RFC |
| --- | --- | --- |
| **Wrong or lost data** | | |
| `wisp_orm`: an `Instant` does not sort by time, so `below`, `least` and `most` are wrong, and `raised` loses changes | Run, three databases | `wisp_orm` 0002 |
| `wisp_orm`: a forgotten field in `columns()` by hand silently reads its default | Run | `wisp_orm` 0002 |
| `wisp_orm`: `insertAll` of 700 rows fails in part and keeps 500, unless the caller has a transaction | Run | `wisp_orm` 0004 |
| `wisp_orm`: two `ManyToMany.set` at once keep the values of both | Run, with the same SQL by hand | `wisp_orm` 0004 |
| `wisp_orm`: 9.5 becomes 10 in a whole-number column on PostgreSQL and MySQL. `upsert` without a unique index adds rows on MySQL | Run | `wisp_orm` 0003 |
| `wisp_orm`: SQLite's recipe for rebuilding a table deletes rows that point at it, and says `ok` | Run | `wisp_orm` 0005 |
| `wisp_queue`: an entry of the timetable that changes from `.hourly` to `.daily` under one name never comes again | Run | `wisp_queue` 0001 |
| **Security** | | |
| Starter: `APP_HTTPS=false` turns HTTPS on | Run | 0008 |
| Starter: any 32 letters are accepted as `APP_SECRET`, and HSTS is never sent | Run, and read | 0008, 0015 |
| `PasswordLogin`: anybody can lock out anybody by guessing. A sign-in that began before a new password outlives it. On MySQL `ádmin` is `admin` | Run | 0009, 0019 |
| `SameOrigin`: a page on `http://` may post to `https://` of the same host | Run | 0015 |
| `RateLimit`: a caller who was refused is forgotten when enough new ones come | Run | 0019 |
| `Policy`: its example tells strangers which things exist | Run | 0017 |
| `html.RefusedForm`: its debug text shows a typed password | Read | 0006 |
| Folio: `quotable` lets U+202E through, which turns text around | Run | `wisp_mail` 0001 |
| **Wrong behaviour** | | |
| `wisp_queue`: a job that hangs keeps its worker for ever, and nothing is logged | Run | `wisp_queue` 0001 |
| `wisp_queue`: a program that cannot read a job gives it up at the first attempt | Run | `wisp_queue` 0001 |
| `wisp_queue`: `.daily(hour: 25)` means 1:00, and weekday 9 is Tuesday | Run | `wisp_queue` 0001 |
| Sockets of folio and roost: the reason for a refusal at the greeting never arrives, a message that cannot be encoded is skipped, and a flooding page stays for 26 s | Run, in a small program | 0012 |
| `/readyz` refuses the connection while a program stops, instead of saying 503. A second Ctrl-C does nothing | Run | 0014 |
| `html.Form.tick` ticks a box for `"false"`. `RefusedForm.values` keeps only the last of several values | Read | 0006 |
| The error page for browsers leaves out which fields were wrong, and a strict content policy blocks its `style` | Read | 0006 |
| The `RateLimit` headers have the names of an older draft | Read | 0019 |
| `wisp_orm`: `startsWith` reads the whole table on SQLite | Read | |

Faults of Finch are in [finch-issues](../finch-issues/README.md).
