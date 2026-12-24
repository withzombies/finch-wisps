# RFC 0010: Links that work once

**Status:** Accepted on 24 December 2026 and **implemented** in [`wisp_tickets`](../../wisp_tickets/README.md), see [What was built](#what-was-built). *Today* means `90d5b11`. The code below is taken from a prototype that ran, except where it says otherwise.

## Summary

Confirming an address, choosing a new password, changing an address, inviting somebody and signing in by mail all need the same thing: a link that works once, for a while, and that something else can end early. `wisp` has nothing for it. This proposes a small crate, `wisp_tickets`, with one table. Each purpose is a type of its own:

```finch,ignore
let resets = wisp_tickets.Tickets<Reset>.new()
// In a job, which then sends the letter:
let token = resets.issue(db, Reset(account: account.id))?
// In the handler, when the button is pressed:
resets.spend(db, token) { tx, reset in
    Account.query().keyed(reset.account).update(tx, [Account.passwordHash().to(hashed)]).orAbort()
}?
```

The link is used up in the same transaction as the change, so both happen or neither. Pages, letters and accounts stay in the application. The README of the crate shows the five flows.

## Motivation

**Two of our three programs cannot let anybody back in.** Roost has accounts and no way to replace a forgotten password. The starter has no accounts at all.

**The third wrote it by hand, twice.** In folio, [`registrar.finch`](../../../apps/folio/src/mail/registrar.finch) has 267 lines, [`invitations.finch`](../../../apps/folio/src/mail/invitations.finch) 179 and [`former_addresses.finch`](../../../apps/folio/src/mail/former_addresses.finch) 97. Much of that is about addresses, or about servers that may be apart. The link itself is about 60 lines, once at [`registrar.finch:244`](../../../apps/folio/src/mail/registrar.finch#L244) and again at [`invitations.finch:86`](../../../apps/folio/src/mail/invitations.finch#L86) and [155](../../../apps/folio/src/mail/invitations.finch#L155), with another form of token.

**It is easy to get wrong.** Folio's comments and other frameworks' bug reports list the ways:

| Mistake | What happens |
| --- | --- |
| Look, then change, as two steps | Two requests at once both succeed. Folio prevents it with an actor, which only helps within one process |
| The purpose is a text that somebody has to compare | A link to confirm an address could also set a password |
| A new link replaces the old one | A stranger who keeps asking keeps the owner out ([`registrar.finch:80`](../../../apps/folio/src/mail/registrar.finch#L80)) |
| A new password leaves old links alive | Whoever knew the old password still has a way in |
| Opening the link uses it up | A mail scanner gets there first |
| The link and the address it confirms are saved apart | [Devise had this race](https://github.com/heartcombo/devise/issues/5783): people could confirm an address that was not theirs |

**`SignedUrls` is no substitute.** Such a link works as often as one likes, and nothing ends it early. In a test the same link was accepted twice, as intended.

## Guide-level explanation

### Say what a link is for

```finch,ignore
struct Reset: Encode, Decode {
    let account: wisp_orm.Uuid
}

impl wisp_tickets.Ticket for Reset {
    static func purpose() -> String { "reset" }
    static func lastsSeconds() -> Int { 3600 }
    func owner() -> String { self.account.description() }
    // A new password or a new address ends every link that is out.
    func seal<DB: sql.SqlExecutor>(_ db: DB) -> Result<String?, sql.SqlError> {
        .ok((Account.find(db, self.account)?).map { a in a.passwordHash + " " + a.address })
    }
}
```

- The **fields** are what the link remembers. Whoever holds the link cannot see or change them.
- The **owner** is whom or what it is for. Using one link ends the others of the same purpose and owner.
- The **seal** is what must still be the same when the link is used. Nil means that there is nothing left to use it on, such as a deleted account. If nothing should end a link early, answer `.some("")`.

`seal` has no default, so nobody can forget to think about it. And a link of one kind cannot do the work of another:

```text
error[E0274]: missing required method `seal(_:)` in `impl Ticket for Invite`
error[E0371]: type mismatch in argument: expected `Reset`, found `Invite`
```

### Forgotten password, from start to end

The handler asks nothing of the database about the account. It queues a job and always gives the same answer:

```finch,ignore
.post("/forgot") { req in
    let typed = req.read { f in f.text("address") }?
    _ = queue().push(db, .reset(typed: typed)).orAbort()?
    return wisp.noContent()
}
```

The job looks for the account, makes the link and sends the letter **to the address as it is stored**, not as it was typed:

```finch,ignore
guard let account = later(Account.query().filter(Account.address().equals(typed)).first(self.db))? else { return .ok(()) }
guard let token = later(resets.issue(self.db, Reset(account: account.id)))? else { return .ok(()) }
let letter = resetLetter(to: account.address, f"{self.origin}/reset#{token.expose()}")
```

`self.origin` is a setting. Never take it from the request, whose `Host` anybody can choose. If sending fails, the job runs again and makes another link. The first still works, since that letter may have arrived after all.

The page moves the token from the address into the form, and waits for a person to press the button:

```html
<form method="post"><input type="hidden" name="token"> … <button>Set the password</button></form>
<script nonce="…">document.forms[0].token.value = location.hash.slice(1); history.replaceState(null, "", location.pathname)</script>
```

The last handler:

```finch,ignore
.post("/reset") { req in
    let (token, password) = req.read { f in (f.text("token"), f.text("password", wisp_input.length(from: 10, to: 200))) }?
    _ = resets.look(db, token)?      // hashing is slow, so not for made-up links
    let hashed = crypto.hashPassword(password).mapError { _ in wisp.Abort.internal("no hash") }?
    resets.spend(db, token) { tx, reset in
        Account.query().keyed(reset.account).update(tx, [Account.passwordHash().to(hashed)]).orAbort()
    }?
    return wisp.noContent()
}
```

`look` says what a link is for without using it, for example to show who invites. Hash the password before `spend`, because SQLite lets nobody else write during a transaction.

### The other flows

| Flow | Fields | Owner | Seal | Lasts |
| --- | --- | --- | --- | --- |
| Confirm or change an address | account, new address | account | password hash | a day |
| New password | account | account | password hash and address | an hour |
| Sign in by mail | account | account | address | 15 minutes |
| Invitation | id of the invitation's own row | that id | `""`, or nil once the row is gone | two weeks |

- **The new address stands in the link's row**, so what is confirmed is what the letter was sent to. If somebody else took it meanwhile, the unique index refuses, the reply is 409, and nothing has changed.
- **An invitation needs a row of its own**, because the owner wants to see and withdraw it. The link only opens it.
- **Signing in by mail proves an address.** If the account had a password before its address was ever confirmed, a stranger may have chosen it. Remove that password and end the sessions at the first sign-in.

### When a signed address is enough

Use `SignedUrls` if doing it twice does no harm **and** nobody will want to take it back: a download, a calendar feed, leaving a mailing list. For anything that lets somebody in or changes who may do what, use a ticket.

## Reference-level explanation

```finch,ignore
pub trait Ticket: Encode & Decode { … }     // the four functions above
impl<T: Ticket> Tickets<T> {            // and new() and withClock(_:)
    func issue<DB: sql.SqlExecutor>(_ db: DB, _ ticket: T) -> Result<mem.Secret<String>?, sql.SqlError>
    func look<DB: sql.SqlExecutor>(_ db: DB, _ token: String) -> Result<T, wisp.Abort>
    func spend<DB: sql.SqlExecutor, R>(_ db: DB, _ token: String, _ change: (DB, T) -> Result<R, wisp.Abort>) -> Result<R, wisp.Abort>
    func withdraw<DB: sql.SqlExecutor>(_ db: DB, owner: String) -> Result<Int, sql.SqlError>
}
func sweep<DB: sql.SqlExecutor>(_ db: DB) -> Result<Int, sql.SqlError>     // beside migration()
```

Jobs issue and handlers spend, hence the two kinds of error. The token is a `mem.Secret`, so printing it by mistake does not compile. `issue` and `withdraw` take a transaction as well as a pool.

**The table** `wisp_tickets` has a UUID, the hash of the token (unique), the purpose, a hash of the owner, a hash of the seal, the fields as JSON, and the end. The token is `auth.SecretToken`: 256 random bits, of which only the SHA-256 is stored. The seal is hashed so that the table holds no copy of a password's hash. The owner is hashed because MySQL compares text without regard to capitals. The fields are plain text, so put no secret into them.

### Spending

1. Find the row by the hash of the token, the purpose and the end. If there is none, answer 410. No transaction yet, so made-up tokens never take a lock.
2. Begin a transaction, and lock **all** links of this purpose and owner with one statement.
3. Delete the row. If the count is not 1, somebody else was faster: 410.
4. Work out the seal again inside the transaction, and compare.
5. Delete the owner's other links of this purpose, and run the closure.
6. If anything answers with an error, everything is rolled back **and the link still works**.

Step 2 is there because the first prototype lacked it. When two different links of one owner were used at the same moment, each transaction waited for the other's row. PostgreSQL ended one of them after a second, in 200 of 200 rounds. With step 2 this happened in none.

**The closure must only use `tx`**, and not send mail. Push a job with `tx` instead, such as the notice that the password was changed.

**The seal has one gap.** On PostgreSQL and MySQL, an ordinary change of password can commit between steps 4 and 6. Whoever writes that change should call `withdraw` in its transaction. It meets `spend` at the same rows, so one of the two comes first. The seal covers the places where this was forgotten.

**There is one answer for every failure.** Never issued, used, withdrawn, too old, of another purpose, or written by an older program with other fields: always 410 with "this link was used, withdrawn or is too old".

### Where the token stands

**After `#`.** Browsers do not send that part, so no log of ours, of a proxy or of a content network has it, and neither does a `Referer`. `AccessLog` leaves out the query but logs the path, unless `hidingPaths` is set. A token in the path is therefore in the log by default.

**Mail scanners** fetch every link in a letter. Here they get an empty form. Some may run scripts too (we do not know which), so the page must never send the form by itself. That is why there is a button. A scanner that presses buttons would still use the link up. Switch off click tracking at the mail provider, since it passes every link, and so every token, through somebody else.

### What asking for a letter may reveal

- The reply is the same for every address, and the search is in a job, so its time tells nothing either.
- Count requests by the address **as typed**, whether it has an account or not, and by client. `traffic.Throttle` does both. The numbers belong to the application. Folio allows 5 letters an hour to an address and 40 to a client ([`limits.finch:57`](../../../apps/folio/src/web/limits.finch#L57)).
- A stranger can use up the allowance of an address. Its owner then has to wait for a new letter, but the links already sent go on working.
- Signing up with an address that is taken must not say so. Send its owner a letter instead.

**There is no limit on open links.** Folio keeps five, because they share one record. Here each is a row, guessing 256 bits does not get easier, and the rows are bounded by the limits on letters and by `sweep`. A limit would do harm: a job tried eight times would end the link of its own first letter. Call `sweep` once an hour from the timetable of `wisp_queue`, next to the one for sessions.

### Where the code goes

| | |
| --- | --- |
| `wisp_tickets` | The above, about 150 lines. Depends on `wisp` and `wisp_orm`, as `wisp_sessions` does |
| `wisp`, `wisp_mail`, `wisp_queue` | Nothing. A job says whom a letter is for and never holds a link |
| Its README and a test | The four flows of the table, compiled and run |
| The starter | Nothing now. If it gets accounts, confirming and resetting come with them, as code to own |
| The application | Accounts, pages, wording, limits, former addresses, notices |
| The standard library | Nothing. A command line program does not want it, and lifetimes and seals are taste |

**There is no trait for the store**, unlike with sessions. The point is to share a transaction with the change, and a store in memory cannot do that. Tests use `sqlite.inMemory()`.

## Drawbacks

- The page needs JavaScript. Without it nobody can use the link.
- The README's flows are copied by hand, and a mistake found in them later does not reach the copies.
- It works with one shared database. Folio, whose servers can be apart, could not use it as it is.
- A database restored from a backup knows used links again, until they end. For passwords the seal still stops them if the password differs.

## Rationale and alternatives

- **Do nothing.** Every program with accounts writes this, and the mistakes above are the usual ones.
- **No table, a signed token that holds a piece of the state**, as Rails and Django do. It is less to store, but works "once" only if the change alters that state. Signing in or accepting an invitation need not. Nobody can withdraw a single one, and there would be two ways to do it.
- **One enum for all purposes**, as `wisp_queue` has for jobs. A job is read in one place, which handles all cases. A link is used in as many places as there are purposes, and each would have to refuse the others.
- **`spend` answers with the ticket, and the caller makes the change.** Simpler, but a crash in between loses the link, and forgetting the transaction would not show.
- **Ready-made flows in `wisp`.** They need a model of accounts, pages and texts. That is how a framework ends up with dozens of settings.
- **The token in the query and a page with a button.** Works without JavaScript, but the token is in proxies' logs and in the history.

## Prior art

| System | What it does | What it teaches |
| --- | --- | --- |
| **Phoenix** | [One table](https://raw.githubusercontent.com/phoenixframework/phoenix/main/priv/templates/phx.gen.auth/schema_token.ex.eex) with a context, a hash and the address it was sent to. 15 minutes for signing in, 7 days for a new address | The closest model. But the context is a text. The code is generated and ["will not be updated"](https://phoenix.hexdocs.pm/mix_phx_gen_auth.html), which is why the risky part is a crate here. Its docs describe [passwords planted by strangers](https://phoenix.hexdocs.pm/Mix.Tasks.Phx.Gen.Auth.html) |
| **Rails** | [`generates_token_for`](https://api.rubyonrails.org/classes/ActiveRecord/TokenFor/ClassMethods.html) signs a value that a block returns, and compares it later. Never ends unless told | The block is our `seal`. Its value can be read in the token, and ours cannot |
| **Django** | [Hashes the password, last sign-in and address](https://raw.githubusercontent.com/django/django/main/django/contrib/auth/tokens.py) into the token. [Warns](https://docs.djangoproject.com/en/6.0/topics/auth/default/) that the time of sending tells who has an account | Search and send in a job. [Send to the stored address](https://www.djangoproject.com/weblog/2019/dec/18/security-releases/): a look-alike one once got the letter |
| **Laravel** | [One link for each address](https://raw.githubusercontent.com/laravel/framework/12.x/src/Illuminate/Auth/Passwords/DatabaseTokenRepository.php), a new one deletes the old. The broker [answers `INVALID_USER`](https://raw.githubusercontent.com/laravel/framework/12.x/src/Illuminate/Auth/Passwords/PasswordBroker.php) for unknown ones | Keep several. Do not hand the caller an answer that it must remember to hide |
| **Spring Security** | [Deletes the row and checks the count](https://raw.githubusercontent.com/spring-projects/spring-security/main/core/src/main/java/org/springframework/security/authentication/ott/JdbcOneTimeTokenService.java), as we do. [Five minutes, and a page with a form](https://docs.spring.io/spring-security/reference/servlet/authentication/onetimetoken.html) | The same way to use one up. But the table holds the token itself |
| **Devise** | [One hashed token in the user's row](https://raw.githubusercontent.com/heartcombo/devise/main/lib/devise/models/recoverable.rb), cleared when password or address change. Hiding who has an account is [a setting, off by default](https://raw.githubusercontent.com/heartcombo/devise/main/lib/generators/templates/devise.rb) | Safe must be the only way. Its race over changed addresses came from two columns that belong together |

**What users regret** is scanners above all: [Better Auth](https://github.com/better-auth/better-auth/discussions/6985) users are told to allow several uses, and [Supabase](https://supabase.com/docs/guides/troubleshooting/otp-verification-failures-token-has-expired-or-otp_expired-errors-5ee4d0) advises to use the token up only when the user submits it. [RFC 8058](https://www.rfc-editor.org/rfc/rfc8058.txt) moved leaving a mailing list to POST for the same reason.

## Verification

- The contract runs on SQLite, PostgreSQL and MySQL: another purpose, too old, looking twice, several links, a failed change, a changed seal, withdrawing.
- Two callers with one link, and two callers with two links of one owner: exactly one succeeds each time, and the other gets 410 and no other error.
- `spend` against a change of password that calls `withdraw`: the end is as if one had come after the other.
- Without the count in step 3, the test of two callers must fail. Without step 2, the one with two links must fail on PostgreSQL.

## Plan

1. `wisp_tickets` with its contract on three databases, and `sweep`. Useful alone, and nothing existing changes.
2. The README, with the reset as a compiled example, its page, and when `SignedUrls` is enough. A sentence in `signed_urls.finch` that points there.
3. The other three flows as examples.

## Unresolved questions

1. **A crate of its own, and not part of `wisp_sessions`?** Recommended: yes. A program can want either without the other.
2. **The token after `#`, although the page then needs JavaScript?** Recommended: yes. No log then has a token by accident.
3. **No ready-made flows, only compiled examples?** Recommended: yes, until two programs have copied them and we see what stayed the same.
4. **No limit on open links?** Recommended: yes, for the reasons above.

## Future possibilities

`static let` on types, which Finch will get, turns `purpose` and `lastsSeconds` into constants. Recovery codes for a second factor could be tickets. Short codes typed by hand could not: they can be guessed, so somebody has to count the attempts.

## What was checked

- **Run**, on Finch `925013a7`, a Mac and a debug build: a prototype of the whole crate with the contract above, on SQLite in memory, a SQLite file with a pool of 4, PostgreSQL 17 and MySQL 8.4. Two callers with one link, and two with two links of one owner, 200 rounds each on all four: one success and one 410 every time. Before step 2 was added, PostgreSQL reported 200 deadlocks. In these rounds the seal stayed the same, so only the deleting decided.
- **Run:** the forgotten password from request to second click, with `wisp_queue` and a mailer in memory. The three compiler errors, of which two are shown. A signed address accepted twice. The page, in Chrome with a content policy: the server saw the token only in the body of the POST, and it was gone from the address bar.
- **Read:** the linked pages and sources, some through a summary.
- **Not tried:** `spend` against a change of password at the same moment, the confirm, sign-in and invitation flows, `sweep`, real mail scanners, and whether services that rewrite links keep what is after `#`.

## What was built

The above, with these differences:

- `migrations()` answers with a list, as in `wisp_sessions`.
- **The seal of an account is `StoredLogin.seal()`** of RFC 0009, not the hash. A hash that is only made anew at another cost therefore ends no link.
- All four flows are in `tests/flows.finch` and run on SQLite. The contract and the races run on SQLite, PostgreSQL 17 and MySQL 8.4, now also `spend` against a change of password that calls `withdraw`.
- Without the lock of step 2 the race fails on PostgreSQL and MySQL, and without the count of step 3 as well.
