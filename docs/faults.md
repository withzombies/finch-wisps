# Faults found while comparing and proposing

Found on 24 December 2026 at `90d5b11` with Finch `2704fca6`. Those that were repaired are taken off this list. *Run* means that somebody made it happen, *read* that it was only seen in the code. The RFC in the last column repairs it too, but most can be repaired without.

| Fault | How it is known | RFC |
| --- | --- | --- |
| **Wrong or lost data** | | |
| `wisp_orm`: 9.5 becomes 10 in a whole-number column on PostgreSQL and MySQL. `upsert` without a unique index adds rows on MySQL | Run | `wisp_orm` 0003 |
| **Wrong behaviour** | | |
| `wisp_queue`: a job that hangs keeps its worker for ever, and nothing is logged | Run | `wisp_queue` 0001 |
| `wisp_orm`: `startsWith` reads the whole table on SQLite. A repair has to choose: match capitals there, or make an index without them | Run | |

Faults of Finch are in [finch-issues](../finch-issues/README.md).
