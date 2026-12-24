# wisp

Requests, routes, middleware, sign-in, sessions and WebSockets. The [README of this repository](../../README.md) shows a first program, and `finch run -p wisp_cli --bin wisp -- new ../birds` makes one. Each file in `src` begins with an example. Proposals and what became of them are in [`rfcs`](rfcs/README.md).

## Who may do what

**A handler that forgets to ask looks like one that asked.** It compiles and works, and anybody can close anybody's room. Two things help: doors, which make it impossible, and `walk`, which notices.

### Doors

Give the web layer neither the database nor anything else that can do harm, but `Doors`. A door asks who is calling and answers with a value that can do only what that caller may:

```finch,ignore
impl Doors {
    /// The bird `{id}`, for its owner. To others it does not exist.
    pub func owner(_ req: wisp.Request) -> Result<Owned, wisp.Abort> {
        let user = req.user()?
        let bird = (self.visitor(req)?).bird
        return if bird.owner == user.id { .ok(Owned(bird: bird, behind: self)) } else { .err(wisp.Abort.notFound("bird")) }
    }
}

// In a handler. Without the door there is nothing that has `remove`.
.delete("/birds/{id}") { req in
    (doors.owner(req)?).remove()?
    return wisp.noContent()
}
```

The whole example is in [`tests/doors.finch`](tests/doors.finch). Five rules make it work:

- **The doors are a module of their own**, and the fields of what they hand out are private. One `pub` field with the database in it undoes everything.
- **Everything with power is behind them**: the database, open rooms, mail.
- **First who, then what, then whether.** Whoever looks a thing up before that tells strangers which things exist, by a 403 for one and a 404 for another.
- **To whoever may not even look, a thing does not exist.** Answer 404, in the same words as for one that is missing. 403 is for those who can see it anyway.
- **The write repeats the condition.** A value says what was true when the door opened, so `remove` still deletes only a bird of that owner.

For a program with three routes that is too much. `walk` is worth it for any.

**A rule with many actions is a `Policy`** of `wisp.auth`. It knows no database and only decides, so a page can ask `allows` whether to show a button. The door finds the thing and calls `authorize`. With two or three roles a comparison in the door is enough.

**`RequireRole` is for whole groups**, such as the pages of the staff. Whether somebody owns this bird is a question for a door.

### `walk`

[`wisp_testing.walk`](../wisp_testing/README.md#who-may-do-what) visits every route as several people and compares the answers with a table. A route without a row fails, so a new one cannot be forgotten.

### Without a request

- **A job that acts for somebody** saves who that is, and asks again when it runs, since the right may be gone by then. It needs a door that takes a name. Give that to the worker and never to the web layer.
- **A socket** is let in once, and may stay open for hours. `converse` asks `stillAllowed` from time to time, and that is about the session. Ask for the right again before each message that changes something, and end the conversation when rights change.
- **A command** runs as whoever may read the database, and needs no door.
