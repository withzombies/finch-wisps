# RFC 0009: Signing in with a password, and sessions that end with it

**Status:** Accepted on 24 December 2026 and **implemented**, see [What was built](#what-was-built). *Today* means `90d5b11` (December 2026). Code marked `ignore` shows the proposal. It was compiled against changed copies of the packages, see [What was checked](#what-was-checked).

## Summary

`PasswordLogin` checks a password and `Sessions` remembers who signed in. Neither knows of the other, and strangers can use that. This proposes that one value, `StoredLogin`, goes from the check to the sign-in and is asked for again at each request:

- **Two counts of wrong passwords**, one for a visitor and an account, one for the account in all. A browser that has signed in before has its own, so strangers can neither guess for ever nor keep the owner out of it.
- **Each session carries a seal of the password.** A new password ends every session, also one whose sign-in began before the change. Nobody has to remember to delete anything.
- **Around it:** new hashes when Argon2 gets dearer, a rule for new passwords, "signed in recently", a list of one's sessions, and the way back to the page that was wanted.

```finch,ignore
guard let login = passwords.check(req, name: given.name, password: given.password)? else { return tryAgain() }
return sessions.signIn(req, login, on: wisp.redirect(to: wisp.localTarget(given.next) ?? "/"))
```

## Motivation

A small program on `90d5b11`, with a limit of 10 attempts a minute, printed this:

```text
A: wrong guesses at one account within a minute, limit 10: 30
C: the owner, right password: 429
B: signed in with the old password after the change: true
```

- **A. An accent gives fresh guesses.** Attempts are counted by the name as typed ([auth_passwords.finch:68](../src/auth/auth_passwords.finch)), before the account is looked up. The program looked names up as MySQL does. MySQL 8.4 finds `admin` for `ádmin` with its usual settings, so each accented letter multiplies the limit.
- **B. A sign-in can outlive the change of password.** `check` accepts the old password, the password is changed, `signOutEverywhere` runs, and then `signIn` ([sessions.finch:94](../src/auth/sessions.finch)) makes a session that lasts for up to seven days.
- **C. Strangers can lock somebody out.** Ten wrong guesses a minute are enough. Roost is set up like this ([accounts_api.finch:61](../../../apps/roost/src/web/accounts_api.finch)).

**Folio solved B and most of C by hand.** It has a seal ([credentials.finch:20](../../../apps/folio/src/storage/credentials.finch)), two counts ([limits.finch:74](../../../apps/folio/src/web/limits.finch)) and a function that asks for the password again ([account_api.finch:126](../../../apps/folio/src/web/account_api.finch)). None of it can be used by anybody else.

**The rule for new passwords exists twice, and differs.** Folio counts 10 *bytes* ([accounts.finch:183](../../../apps/folio/src/storage/accounts.finch)) and tells people 10 *characters* ([entries.finch:29](../../../apps/folio/src/admission/entries.finch)). Roost counts characters ([accounts_api.finch:33](../../../apps/roost/src/web/accounts_api.finch)).

**The cost of Argon2 cannot be raised.** `check` has no way to say "store this new hash". Accounts with an old hash would also answer faster than unknown names, 6 ms against 13 ms in the measurement below. That tells a stranger that the account exists.

## Guide-level explanation

### Setting it up

```finch,ignore
let passwords = auth.PasswordLogin.new { name in people.named(name) }?
let sessions = auth.Sessions.new(store) { id in people.withId(id) }
let routes = wisp.Routes.new().use(auth.Authenticate.using(sessions))
```

Both closures answer with the same thing, the account as it is stored now:

```finch,ignore
auth.StoredLogin.new(wisp.Principal(id: row.id, name: row.shown), name: row.name, password: row.password)
```

`name` is what the owner signs in with. It must be the name from the row and not the one that was typed. The counts are there without being asked for. A program without accounts uses `Sessions.forVisitors(store)`.

### A new password

```finch,ignore
let new = req.read { f in f.text("password", auth.newPassword(not: ["folio", me.principal.name])) }?
let stored = passwords.hash(new)?
people.setPassword(me.principal.id, stored)?
return sessions.signIn(req, me.changed(to: stored), on: wisp.noContent())
```

Saving `stored` ends every session of the account. The last line starts a new one for this browser. If it is forgotten, its owner has to sign in again, which is the safe mistake.

### Asking for the password again

Somebody may have found an open browser. A guard lets only those through who showed who they are in the last ten minutes:

```finch,ignore
let recent = auth.RequireRecentProof.new(sessions, withinSeconds: 600).redirecting(to: "/confirm")
account.group("/") { careful in careful.use(recent).get("/password", form).post("/password", change) }
```

Put the page with the form behind it too. Then the question comes before somebody has filled in the form. The page `/confirm` signs the same person in again:

```finch,ignore
let me = (sessions.account(req)?).orNotFound("account")?
guard let login = passwords.confirm(me, password: password)? else { return .err(wisp.Abort.field("password", "is not the right one")) }
return sessions.signIn(req, login, on: wisp.redirect(to: wisp.localTarget(next) ?? "/"))
```

### Where am I signed in?

`sessions.all(req)?` lists the caller's sessions: `id`, `browser` ("Firefox on Linux"), `since`, `seenAt` and `isThisOne`. `sessions.end(id, req)?` ends one of them, and answers false for one of somebody else.

### Back to the page

`RequireUser.redirecting(to: "/login")` now sends to `/login?next=%2Fbirds%2F7`. The sign-in page carries `next` in a hidden field. **Anybody can write a link with a `next` of their own**, so pass it through `wisp.localTarget`, which is nil for everything but a path of this site.

## Reference-level explanation

### Which account is meant

`signInName` puts a name into Unicode form NFC, trims it and makes it lower case. `check` gives that to the closure, and **takes an account only if its own `name` is the same after `signInName`**. `ádmin` is then an unknown name on every database, whatever its idea of equal is. Applications store names in this form and use `signInName` at sign-up.

An account is counted by its id. A name that nobody has is counted by itself, with the same limits and the same answers, so a 429 tells nothing either.

### The counts

| Who | Key | Limit |
| --- | --- | --- |
| A browser that this account knows | the browser's number | 10 in 5 minutes |
| Any other visitor | address (a /64 for IPv6) and account | 10 in 5 minutes |
| All others together | account | 100 in a day |
| Somebody signed in who confirms | account, apart from the rest | 10 in 5 minutes |

- **The total is small so that guessing cannot go on for ever.** It allows about 36,600 guesses a year at one account. Folio's total of 100 in five minutes allows ten million. NIST allows 100 failures in a row and then wants the password disabled. We do not disable it, since any stranger could cause that.
- **A small total alone would lock the owner out**, so known browsers do not use it. `signIn` sets a second cookie, `known-browser`, for a year. It holds a random number and an HMAC of it, whose key is the mark of the password (see below). It needs no table and no secret of the program, it lets nobody in, and it is worthless once the password changes. Signing out leaves it.
- **What remains:** during an attack, the owner cannot sign in *from a new browser*. A reset link still works, because it signs in without this check and makes the browser known.
- **A right password gives its attempt back** and changes nothing else. So the owner's sign-ins do not hand strangers a fresh allowance.
- **An unknown address** counts only towards the total. There is nothing to tell such visitors apart by.
- Trying one password on many names is not stopped here. Put a limit by address on the route, around sign-up too.

### What this needs from RFC 0019

`RateLimit` and `Throttle` become one allowance there. This RFC needs five things of it and says nothing about the rest:

1. Spend several keys at once, all or none. Otherwise a refused attempt still uses up the other count.
2. Give one use back.
3. A clock inside, and `Retry-After` in the answer.
4. Two allowances with memories of their own. Whoever invents names must not push real accounts out.
5. Later, counts that several servers share. Until then each server counts for itself, and three servers allow three times as much.

### What is stored for a password

`passwords.hash` makes one text: a random mark, then the usual hash.

```text
3f0c…9a$argon2id$v=19$m=19456,t=2,p=1$…
```

**The seal of an account is this mark.** A new password has a new mark. A new hash of the same password keeps it. A hash without a mark, as stored today, has the start of its SHA-256 as its mark, so nothing has to be migrated. The column has to hold 32 characters more. An account without a password has an empty seal.

Passwords are put into NFC before hashing, as NIST advises, so that an `é` from any keyboard is the same.

### New hashes

```finch,ignore
passwords.replacing([oldCost], save: { r in people.replacePassword(r.account, from: r.old, to: r.new) })?
```

After a right password whose hash has another cost, `save` gets the new one. It must be `UPDATE … SET password = new WHERE id = ? AND password = old`. **Without the last condition, a sign-in could bring back a password that was changed meanwhile.** If `save` fails, the person is signed in all the same.

A wrong password costs one hash of *every* cost in the list, for an old account, a new one and an unknown name. Take the old cost out of the list when no row has it any more.

| Wrong password, median of 41 | Unknown name | Old hash (9 MiB) | New hash (19 MiB) |
| --- | --- | --- | --- |
| Today | 13.4 ms | 6.0 ms | – |
| Proposed | 19.9 ms | 19.0 ms | 20.3 ms |

Prototype, release build, Apple M5 Max with a load of about 14, second of two similar runs.

### The rule for new passwords

`auth.newPassword(atLeast: 15, not: words)` is a `wisp_input.Rule<String>`.

- **15 characters**, which is what NIST asks for if the password is the only factor. `atLeast` can be lowered to 8, and not below. Characters are counted as people see them. NIST counts code points, which are never fewer, so we are at times stricter.
- **At most 1,024 bytes**, the same constant as in `check`. The reason given today is wrong: hashing 1 MiB took about 1 ms longer than hashing 15 bytes. The limit stays only so that both places agree and a file pasted by mistake gets a clear answer. It leaves room for 256 characters of any kind, and NIST wants at least 64.
- **A short list of common ones, built in.** Of the 99,840 most used passwords in [one public list](https://github.com/danielmiessler/SecLists/tree/master/Passwords/Common-Credentials), 9,248 have 10 characters or more, and only 331 have 15. Those 331 are the list, about 6 KB. `not` adds the program's name and the person's. The whole password is compared, never a part.
- **Nothing about digits, capitals or age.** NIST forbids such rules.
- Asking a service about leaked passwords stays in the application. It calls out and can fail. A rule is a function, so `both` joins the two.

### Sessions

`Session` gets `seal`, `provedAt`, `seenAt` and `browser`.

- `signIn` takes the `StoredLogin` that was checked, and stores **its** seal. Never look the account up again in between.
- Each request compares the session's seal with that of the account as it is now. If they differ, the session is none. In B, the late session is worthless from the start.
- **Several servers** need nothing more, whether they share a database or, like folio's, exchange rows. No message has to arrive in time or in order. A server that has not heard of the new password goes on accepting the old one until it does.
- `Sessions` does the comparing itself, so `current(req)` cannot show a session that has ended. `SessionAuth` goes away, and `Sessions` is an `Authenticator`.
- `sessions.stillHolds(req)` is for open sockets. Unlike `current`, it does not postpone the idle end.
- Confirming is signing in again: a new id, a new `provedAt`, the same data. There is no second way to do it.
- `RequireRecentProof` answers 403 with the field error `proof` to a program, not 401, which would say that the session is over. A reader of pages goes to the page, with `next` only for a GET.
- `signOutEverywhere` stays, for ending sessions without a new password.

**About a device, one short label is stored**, made from a table of a few browsers and systems. No address and no full `User-Agent`: both are personal data, and an address says little to its owner. `seenAt` is written when the idle end is, so it can be a tenth of the idle time old.

**`SessionStore`** gets `list(userId:now:)`, the newest hundred, and `touch` takes `seenAt`. The `id` in the list is the hash that the row is found by. It is made from 256 random bits, and nobody gets in with it. `wisp_sessions` gets a second migration with four columns. Sessions from before it have no seal, so everybody signs in once more.

### Local addresses

`wisp.localTarget(text)` answers with `text` if it begins with `/`, does not begin with `//`, and each byte is a visible ASCII character other than `\`. Browsers read `/\evil.test` as `//evil.test`, and leave out tabs and line breaks, so that `/<tab>/evil.test` is the same. The path of a real request always passes, since it is percent-encoded. There is no list of allowed hosts.

### Room for other ways in

Codes from an app, passkeys and other services are not built. The design must not stand in their way. [RFC 0018](0018-more-ways-in.md) shows what each would need, and it comes down to three things that hold here:

- `signIn` takes a `StoredLogin` and does not ask how somebody proved who they are. A password is one way to get one.
- An account may have no password. Its seal is then empty, and so are its sessions' seals.
- A session can belong to nobody and still hold data, so it can remember a sign-in that is only half done. Every guard refuses it already.

A test signs somebody in without a password, so that this stays true.

### What stays in the application

The table of accounts, the pages, sign-up, mailed links, the limit by address, and what counts as sensitive. Sign-up says "is taken" and so tells who has an account. Hiding that takes a letter instead of an answer, and only the application can decide it.

**In the standard library, nothing has to change.** `crypto` could tell the cost of a stored hash. Others want that and it has one right answer, but comparing the beginning of the text does it in one line. When Finch gets `guard let (a, b)` and `static let`, the code inside gets a little shorter.

## Drawbacks

- One query more for a handler that calls `current` itself, and a second cookie, which says that somebody signed in here once.
- `StoredLogin.new(name:)` can be given the typed name by mistake. Then an accent gets in again, but is still counted by the account's id.
- A wrong password is dearer for as long as an old cost is listed.
- The signatures of `PasswordLogin`, `Sessions` and `SessionStore` all change.

## Rationale and alternatives

- **Do nothing.** The three weaknesses stay, and each application writes folio's seal again.
- **A seal from the whole hash**, as Django and folio have. Simpler, but raising the cost then signs people out of their other browsers.
- **Delete the sessions when the password changes.** This is what B gets past, and it can be forgotten.
- **Lock the account until a letter is opened.** Any stranger can then send letters and lock people out.
- **Two counts without known browsers**, as folio has. A total large enough not to lock the owner out is too large to stop guessing.
- **Keep `next` in the session.** Each stranger who opens a page would start a session, and two tabs would share one target.
- **`redirect(to:)` that refuses other hosts**, as in Rails. Good, but most targets are written in the program. It deserves its own decision.

## Prior art

| System | What it does | What it teaches |
| --- | --- | --- |
| **Django** | Keeps an [HMAC of the password field](https://docs.djangoproject.com/en/6.0/topics/auth/default/) in each session, and hashes again at sign-in | The two disturb each other. A new cost [signs people out elsewhere](https://code.djangoproject.com/ticket/31970), closed as "wontfix". The mark avoids it. Its [source](https://github.com/django/django/blob/main/django/contrib/auth/hashers.py) evens out the time of older hashes as well |
| **django-axes** | [Counts by address](https://django-axes.readthedocs.io/en/latest/4_configuration.html), 3 failures, locked until somebody resets it | An office behind one address is locked out together (our reading) |
| **django-allauth** | [`login_failed`: 10 a minute by address, 5 in 5 minutes by name](https://docs.allauth.org/en/latest/account/rate_limits.html) | Two counts, but the one by name lets strangers lock the owner out |
| **Laravel Fortify** | Counts by [account id if there is one](https://github.com/laravel/fortify/blob/1.x/src/LoginRateLimiter.php), else by the name without accents, always with the address. [Asks again](https://laravel.com/docs/12.x/authentication) after three hours | It met weakness A too. There is no total. `logoutOtherDevices` has to be called and needs a middleware |
| **Rails' generator** | [`rate_limit to: 10, within: 3.minutes`](https://github.com/rails/rails/blob/main/railties/lib/rails/generators/rails/authentication/templates/app/controllers/sessions_controller.rb.tt), and a row with [address and `User-Agent`](https://github.com/rails/rails/blob/main/railties/lib/rails/generators/rails/authentication/templates/app/controllers/concerns/authentication.rb.tt) | The counts are by address only. [`url_from`](https://api.rubyonrails.org/classes/ActionController/Redirecting.html) is our `localTarget` |
| **Devise** | [`lockable`](https://github.com/heartcombo/devise/blob/main/lib/devise/models/lockable.rb) counts in the account's row, 20 by default, and opens again after an hour or by letter | Only accounts that exist can be locked, so the message gives them away. "Paranoid mode" hides it |
| **Phoenix** | `phx.gen.auth` [deletes all tokens](https://phoenix.hexdocs.pm/mix_phx_gen_auth.html) with the password. [Sudo mode](https://github.com/phoenixframework/phoenix/blob/main/priv/templates/phx.gen.auth/auth.ex.eex) wants a sign-in within ten minutes, and returns only to a GET | Proving again is signing in again. We take that, and the ten minutes |
| **Spring Security** | [`validDuration`](https://docs.spring.io/spring-security/reference/servlet/authentication/mfa.html) for a factor. Its [`SessionRegistry`](https://docs.spring.io/spring-security/reference/servlet/authentication/session-management.html) is in memory | Store when it was proved, and let each guard say how long that holds |
| **OWASP** | [Device cookies](https://community.owasp.org/Slow_Down_Online_Guessing_Attacks_with_Device_Cookies) | The known browser is this idea. It names the same weakness for new browsers, and the same way out |
| **NIST** | [SP 800-63B-4](https://pages.nist.gov/800-63-4/sp800-63b.html) | The rule for new passwords |

## Verification

- The program above counts 10 guesses, lets the owner in from their own browser, and prints `false` for B.
- An account and a name that nobody has give the same answers in the same order, from one address and from many.
- **A test counts the hashes** for an unknown name, an old hash, a new one and a damaged one. The first prototype answered unknown names in 2 µs, because a `guard` looked at the account first. Only the measurement showed it.
- Leaving out the comparison of the seal makes the test for B fail.
- On three databases: accented names, the list, ending one session, and a renewal that races with a new password. In a real browser: each address that `localTarget` refuses.

## Plan

1. `wisp.localTarget`, and `next` in `RequireUser`.
2. `name` in `StoredLogin`, `signInName`, and counting by account. This repairs A with today's `Throttle`.
3. The seal: `hash`, `Sessions.new(store, account)`, `signIn` with a `StoredLogin`, the migration of `wisp_sessions`. This repairs B.
4. `provedAt`, `confirm` and `RequireRecentProof`. Then the list, and `stillHolds`.
5. `newPassword` and `replacing`.
6. After RFC 0019: the two counts and the known browser. This repairs C.

## Unresolved questions

1. **May `wisp` set a second cookie, for known browsers?** Recommended: yes. Without it, either guessing goes on or strangers can lock people out.
2. **Is 15 characters the default?** Recommended: yes, as NIST says for a password alone. A program with a second factor passes 8.
3. **Is a total of 100 a day right?** Recommended: yes. It is a choice, not a measured value. NIST's 100 in a row is where it comes from.
4. **Should the list of common passwords be built in?** Recommended: yes, the 331 long ones. Their licence has to be checked first.
5. **Does the mark stand in the same column as the hash?** Recommended: yes. Nobody can then change one without the other.

## Future possibilities

- A new mark without a new password, to end sessions on servers that only exchange rows.
- A closure that hears of sign-ins, failures and ended sessions, for a log.
- A second factor, which `provedAt` prepares. Tokens for programs, once somebody needs them.

## What was checked

- **Run on `90d5b11`:** A, B and C, with a lookup that ignores two accents instead of a MySQL server. MySQL 8.4 itself, for `ádmin` and `ADMIN`.
- **Run as a prototype**, on changed copies of `wisp` and `wisp_sessions`: both counts and the known browser, equal answers for unknown names, the seal with a late sign-in and with a new hash, the list and ending one in memory and on SQLite, recent proof, `stillHolds`, `next`, `localTarget` and the rule with three common passwords. The table of times. The examples above were compiled, some as parts of longer handlers.
- **Not run:** the prototype on PostgreSQL and MySQL, several servers, real browsers, the limit of a hundred in the list, the full list of passwords. The tests of `auth` that exist were taken out of the copy and not adapted. The prototype had a simple count of its own, since RFC 0019 is not written.
- **Read:** the linked pages, most through a tool that sums them up. The sources of Fortify, Rails, Devise and the Django ticket were read directly, Devise and Fortify in part.

## What was built

Everything above, with these differences:

- **`wisp_sessions.migrations()` is a list**, of the first migration and the second. A program takes in all of them, so a later one needs no change there.
- **The list of common passwords has the 84 of the 331 that say something**, such as rows of keys, and 110 shorter ones for programs that ask for fewer than 15 characters. The others are names, addresses and hashes of single people from old leaks. The list comes from SecLists, under the MIT licence, which its file names.
- **Names that nobody has are counted in tables of their own.** The limits are the same.
- **`seenAt` goes on to the end of a session.** Before, it stood still once the end could not be postponed any more.
- **A test counts the hashes** through a closure that only this test replaces.
- The tests of accounts and of the second migration ran on SQLite, PostgreSQL 17 and MySQL 8.4, where `ádmin` finds the row of `admin`. `localTarget` was compared with the URL parser of Node on a million short texts. None that it lets through leaves the site.
