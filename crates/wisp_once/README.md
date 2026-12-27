# wisp_once

Work that is done once, however often it is asked for. A client that got no answer has to send its request again, a button is pressed twice, another service repeats its message, and a job runs again after its server died. All of that is harmless with this, on SQLite, PostgreSQL or MySQL.

```finch,ignore
let orders = wisp_once.Once.new("orders")          // made once, when the program starts

let order = orders.run(db, wisp_once.Key.sent(req, by: me.id)?) { tx in
    let made = Order(buyer: me.id, bird: wanted.bird).insert(tx).orAbort()?
    _ = queue.push(tx, .receipt(order: made.id)).orAbort()?
    return .ok(made)
}?
return wisp.json(order, status: 201)
```

A repeat does not run the block. It gets the `order` of the first time.

**How it works:** the table `wisp_once` has a row for each key, with the result. That row is saved in the same transaction as the work, so after a crash both are there or neither is. The key is unique, so of two at the same moment the database lets one pass and makes the other wait, on any number of servers.

Add all of `wisp_once.migrations()` to the migrations of the program and `wisp_once.tables()` to the list for `wisp_orm.differences`, and call `wisp_once.sweep(db)` once an hour, for example with the timetable of `wisp_queue`.

## The block

- **Use only `tx`.** Whoever uses `db` inside by mistake gets an error, and nothing is saved.
- **If it answers with an error, nothing happened**, and the key can be used again. "Sold out" can become "bought" later.
- **It can run several times before one run is saved.** So send no mail in it. Push a job with `tx`.
- **Its result is kept as plain text**, and must be `Encode` and `Decode`. Put no secret into it. If there is nothing to say, answer with `true`. A new field needs a default, or a repeat from before the release gets a 409.
- `run` begins a transaction of its own and refuses to be a part of another.

## The key

| What arrives twice | Its key |
| --- | --- |
| A request of a client | `Key.sent(req, by: me.id)?`, the header `Idempotency-Key` |
| A form | `Key.of(["form", once, bird, place])`: a random value from a hidden field of the page, and what was typed |
| A message of another service | `Key.of(["billing", news.id])`, after `Webhooks.check` |
| A job | `Key.of(["invoice", id])`, whatever the job is about |

- **`by:` is whose key it is**, so that nobody gets the result of somebody else by guessing.
- **A form needs what was typed as well.** Then somebody who goes back and sends another bird gets another entry, and not the old one.
- Keys of two `Once` with different names never meet.
- A key is remembered for a week, or as long as `keeping(…)` says. After that a repeat is new. So it must be longer than anybody goes on trying.

`tests/flows.finch` has all four as programs would write them.

## What a client has to do

Make the key when somebody presses the button, not when the request is sent. A UUID is right. **Then send the same request with the same key until there is an answer:**

| Answer | Meaning |
| --- | --- |
| The usual one | It is done, now or before |
| 409 with `Retry-After` | It is being done at this moment. Send again |
| 5xx, or none | Send again |
| 400 | There is no key, or more than one |
| 422 with a reason about the key | The key was used for another request |
| Any other | From the handler, as without a key. Nothing was done |

## Other services

A payment cannot be part of a transaction of ours. Save the order, push a job, and let the job call the service **with a key made from our row**, such as `order-<id>`. If the service takes no key, nobody can promise that it does the work once.

## Things to know

- **Nothing notices a route that forgot this.** `run` has to be called.
- **It covers one database**, which all servers share.
- **Cost:** a small write takes about two and a half times as long. A repeat is faster than the first.
- **Another server that has the key is waited for one second**, and on the same server not at all. A server that loses its power leaves its transaction open, and then the key stays taken until the database notices, which can be hours. It is never done twice. Set `idle_in_transaction_session_timeout` on PostgreSQL, or `wait_timeout` on MySQL, to a minute or so. On SQLite the wait is the usual `busy_timeout`.
- Whoever can write here can add rows, so limit how often with `traffic.RateLimit`.
