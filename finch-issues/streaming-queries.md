# Requirement: read query results row by row

**Status** Sent to the Finch side on 2026-12-22 and confirmed against its code. An RFC is being written there and decides the API. The names here are provisional.

**For** finch-lang, `stdlib/sql`, `sqlite`, `postgres`, `mysql` and `finch-rt`. Read against `cc1fe49`, 2026-12-22.

A program must be able to go through a result of any size in constant memory, in any order the SQL asks for. Names and signatures below are suggestions. The behaviour is the requirement.

## Today

`SqlExecutor.query` "collects every returned row", and it is the only way to read.

| Driver | What holds the whole result |
| --- | --- |
| SQLite | `query_db` steps to the end and builds one byte buffer. `decodeQueryResultWire` then turns that into rows, so both exist at once |
| PostgreSQL | `runExtended` sends `Execute` with max rows 0. `readQueryCycle` appends each `DataRow` to an array |
| MySQL | `readQueryResult` appends each row packet to an array |

`streaming-queries.finch` shows it on SQLite. Reading 1,000,000 rows (a file of 111 MB) with a release build, in a process that only reads:

| | Peak memory | Time |
| --- | --- | --- |
| One query | 819 MB | 0.86 s |
| 500 rows at a time by key | 19 MB | 0.78 s |

The program in this folder also makes the table in the same process, so it shows 821 MB and 98 MB. PostgreSQL and MySQL were read, not measured.

Batches by key are not a full substitute. They see changes made in between, and another order needs a matching index, or each batch sorts everything again.

## The API

```finch,ignore
/// Calls `body` with each row as it arrives. Stops when `body` answers `.stop` or an error.
func queryEach(_ sqlText: String, params: [SqlValue], _ body: (SqlRow) -> Result<RowStep, SqlError>) -> Result<Void, SqlError>
```

A block, because the connection is then always given back. If a cursor in the style of `docs/cursors.md` fits better, it must not be able to outlive the block that owns the connection.

It belongs in `SqlExecutor`, so that generic code such as `wisp_orm` can use it. **Please do not give it a default that calls `query`**: a wrapper that forgets to forward it would load everything into memory without a word. We know of one implementation outside your repository, `Turns` in `folio`, and will change it. `MockSqlDb` needs it as well.

`query` stays as it is.

## Must

1. **Constant memory.** The peak depends on the size of a row and of a batch, not on the number of rows. This includes buffers in the runtime.
2. **Early stop is cheap.** After the first row of 1,000,000, stopping must not read the rest.
3. **The connection is usable afterwards, or discarded.** This holds after the end, a stop, an error from `body`, an error from the server and a row that cannot be decoded. The next borrower must never see leftovers.
4. **Cancellation and deadlines** work while waiting for a row and inside `body`, and release the statement and the connection. SQLite's deadline must cover each step, but not count against a different statement.
5. **An error can come after some rows.** It is returned, and never looks like the end of the result. The documentation says that `body` may already have run.
6. **Another statement on the same connection inside `body`** gives a clear error on all three databases. It must not hang or mix up replies. This includes `queryEach` within `withTransaction`, where the pool is pinned.
7. **On a pool, one connection is held until the block ends.** `body` may use the pool for other statements, which take another connection. With all connections taken, that waits, for ever if `maxConnections` is 1. Document it, or better, make it an error.
8. **Same values as `query`**: the same column names, types and errors for the same SQL and parameters. Column labels are shared between rows, as now.
9. **Not slower than `query`** for a large result, beyond noise. For SQLite this probably means passing a batch of rows across the runtime boundary, not one row per call.

## Notes on each database

These are suggestions, partly from memory of the protocols. Check them against the manuals.

- **SQLite**: keep the prepared statement between calls and finalize it on every exit, also on cancellation and when the connection is closed first. An unfinished statement keeps a read snapshot open, so the WAL file cannot shrink. Do not hold the mutex of the connection while `body` runs, or rule 6 becomes a blocked thread.
- **PostgreSQL**: `Execute` with a row limit answers `PortalSuspended` (`s`, 115), which `readQueryCycle` rejects today as an unexpected tag. Use `Flush` between batches, since `Sync` ends the implicit transaction and with it the portal. To stop, close the portal and `Sync`.
- **MySQL**: there are two ways. Reading the packets one by one is simple and needs no space on the server, but stopping early means discarding the connection or reading the rest, and a slow `body` can run into the server's write timeout. A read-only server cursor with `COM_STMT_FETCH` stops cheaply, but the server may write the result to a temporary table first. Choose one and document its cost. Rule 2 allows discarding the connection.

## Tests we would like to see

- 1,000,000 rows on SQLite under a fixed limit of memory, and a smaller number on real PostgreSQL and MySQL servers.
- For each driver: stop after row 1, an error from `body`, a server error in the middle (such as a division by zero in a late row), cancellation in the middle. After each, an ordinary query on the same pool gives the right answer.
- A row larger than one batch, no rows at all, and a number of rows that is an exact multiple of the batch.
- A second statement inside `body`, on a connection, in a transaction and on a pool of 1.
- The results of `query` and `queryEach` compared for every type of value.

## Not needed

Going backwards, updating through a cursor, keeping a result open between two requests, and running several statements on one connection at once.

## What we do with it

`wisp_orm` gets a typed stream, whose form follows from the API chosen, for exports and reports. Until then it reads in batches by key (`each`), so nothing here is blocked.
