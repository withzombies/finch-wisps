# wisp_sessions

Keeps the sessions of `wisp.auth` in the program's database, on SQLite, PostgreSQL or MySQL. They outlive a restart, and all servers that share the database know them.

```finch,ignore
let store = wisp_sessions.DatabaseSessions.new(db)
let sessions = auth.Sessions.new(store) { id in people.withId(id) }.lasting(idleSeconds: 7_200, lifetimeSeconds: 604_800)
```

Add all of `wisp_sessions.migrations()` to the migrations of the program, and `wisp_sessions.tables()` to the list for `wisp_orm.differences`, if it has one. Everything else is as with the store in memory.

- **Call `store.sweep()` about once an hour**, for example with the timetable of `wisp_queue`. Nobody can use a session that has ended, but its row stays until then.
- **Do not keep secrets in a session.** Its data is plain text in the table. The secret in the browser's cookie is not there, only a hash of it.
- **Two requests at once lose nothing.** If they write different names, both are kept. If they write the same one, the later counts.
- **Each request with a session cookie costs one query**, through a unique index. Postponing the end takes one more, at most once in a tenth of the idle time.
- **If the database does not answer, neither does the page.** The visitor gets an error, and is not taken for somebody who is signed out.
- Anyone for whom a page calls `Sessions.put` gets a row. Unlike the store in memory, this one has no greatest number, so limit the rate of such routes with `traffic.RateLimit`.
- Each row has a UUID as its id.
