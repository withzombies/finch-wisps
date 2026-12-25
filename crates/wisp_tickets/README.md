# wisp_tickets

Links that work once: for a new password, an address to confirm, an invitation or a sign-in by mail. They are kept in the program's database, on SQLite, PostgreSQL or MySQL. Accounts, pages and letters stay yours.

Each purpose is a type. Its fields are what the link remembers:

```finch,ignore
struct Reset: Encode, Decode { let account: wisp_orm.Uuid }

impl wisp_tickets.Ticket for Reset {
    static func purpose() -> String { "reset" }
    static func lastsSeconds() -> Int { 3_600 }
    // Using one link ends the others of the same purpose and owner.
    func owner() -> String { self.account.description() }
    // What must still be the same when the link is used. Nil if the account is gone.
    func seal<DB: sql.SqlExecutor>(_ db: DB) -> Result<String?, sql.SqlError> {
        .ok((Account.login(db, self.account)?).map { a in a.seal() + " " + a.address })
    }
}

let resets = wisp_tickets.Tickets<Reset>.new()
```

Add all of `wisp_tickets.migrations()` to the migrations of the program, and call `wisp_tickets.sweep(db)` once an hour, for example with the timetable of `wisp_queue`.

## From the request to the click

1. **The handler that is asked for a letter looks nothing up.** It queues a job and always answers the same, or its answer or its time would say who has an account. Limit how often with `traffic.Allowance`, by the address as it was typed and by client.
2. **The job makes the link**, with `resets.issue(db, Reset(account: id))`. It sends it to the address **as it is stored**, since a look-alike could have been typed. The start of the link is a setting. Never take it from the request, whose `Host` anybody can choose.
3. **The token stands after `#`**, as in `https://example.org/reset#<token>`, so no log and no `Referer` ever has it. The page puts it into its form:

   ```html
   <form method="post"><input type="hidden" name="token"> … <button>Set the password</button></form>
   <script nonce="…">document.forms[0].token.value = location.hash.slice(1); history.replaceState(null, "", location.pathname)</script>
   ```

   **Never send the form by script.** Mail scanners open every link, and would use it up.
4. **The handler of the form uses the link and makes the change, or neither:**

   ```finch,ignore
   _ = resets.look(db, token)?                  // hashing is slow, so not for made-up links
   let hashed = passwords.hash(password)?
   resets.spend(db, token) { tx, reset in
       Account.query().keyed(reset.account).update(tx, [Account.password.to(mem.Secret(hashed))]).orAbort()
   }?
   ```

`tests/flows.finch` has all four flows as programs would write them, with their tables. Copy from there.

| Flow | Fields | Owner | Seal | Lasts |
| --- | --- | --- | --- | --- |
| New password | account | account | password and address | an hour |
| Confirm or change an address | account, new address | account | password | a day |
| Sign in by mail | account | account | address | 15 minutes |
| Invitation | id of the invitation's own row | that id | `""`, or nil once the row is gone | two weeks |

## Things to know

- **Every failure is the same 410**: used, withdrawn, too old, for another purpose, or never made.
- **If the change fails, the link still works.** So a taken address or a mistake in a form costs nothing.
- **The change runs in a transaction.** Use only the `tx` it gets. To send a letter, push a job with `tx`.
- **A change that should end links calls `withdraw`** in its own transaction, such as a new password that is chosen in the account. The seal sees it as well, but not if both happen at the same moment. MySQL may end one of the two then (`.tryAgain`), so give that transaction `attempts: 5`. `spend` tries again by itself, but only as long as your change has not begun.
- **Several links may be out at once**, and there is no limit. A job that is tried again makes another, and the first may still arrive.
- **Signing in by mail proves an address.** If the account had a password before that, a stranger may have chosen it, so take it away. `flows.finch` does.
- Switch off click tracking at the mail provider. It passes every link through somebody else.
- `security.SignedUrls` is enough if doing it twice does no harm and nobody will want to take it back, such as a download or leaving a mailing list.
- It needs one database that all servers share.
