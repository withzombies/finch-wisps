# RFC 0015: One set of keys, and forms without tokens

**Status:** Accepted on 24 December 2026. Both parts are implemented, see the end. Only `websocket.accept` still ignores the scheme by itself. *Today* means wisps `90d5b11` with the Finch installed on 24 December 2026. The examples are marked `ignore`, since the API does not exist. *What was checked* says which parts ran in a prototype.

The two parts can be accepted alone. If only one is wanted, take B: it removes more than it adds.

## Summary

**A. Keys.** `KeyRing` can change its key without breaking anything, but knows only three uses, all of them `wisp`'s own. `Csrf` takes raw bytes instead and cannot change them. This proposes one ring for a program, from which an application makes signers for its own purposes, and a way to check the webhooks of others:

```finch,ignore
let keys = security.KeyRing.parse(text)?                                     // "wispkey_…", or several with commas
let links = security.Signed<Unsubscribe>.new(keys, for: "unsubscribe")?
let text = links.sign(Unsubscribe(person: 7, list: "news"), expiresInSeconds: 30 * 86_400)?
let wish = links.read(text).orAbort()?                                       // an Unsubscribe, or 403
```

**B. Forms.** Every current browser says whether a request comes from a page of the same site. One guard, `kernel.use(security.SameOrigin.new())`, reads that and falls back to `Origin`. `Csrf` goes away, with its secret, its cookie, the hidden field and the 403 for a page that was open too long. The starter then needs no secret at all.

## Motivation

We ran each of these on today's code:

| | Answer |
| --- | --- |
| A form that was open while the secret of `Csrf` changed | 403 |
| `Csrf` with the secret `aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa` | Accepted |
| `KeyRing.parse("correcthorsebatterystaplecorrecthorsebattery")` | Accepted, since those letters happen to be base64 |
| A link signed by a server with the new key in front, read by one that still has only the old key | Refused |
| `SameOrigin`: a page at `http://site.test` posts to `https://site.test` | **Let through** |
| `SameOrigin`: our own page with `Referrer-Policy: no-referrer` | Refused |
| `SameOrigin`: our own page behind a proxy that changes `Host` | Refused |
| `SameOrigin` in front of a socket, opened by another site | **Let through** |

**Applications rebuild the ring.** Folio signs session tokens and the identities of pages with a list of keys of its own, newest first ([accounts.finch:94 and 152](../../../apps/folio/src/storage/accounts.finch), [store.finch:126](../../../apps/folio/src/storage/store.finch)). `KeyRing` does just that, but [has no use](../src/security/keyring.finch) called "session".

**The starter takes any 32 letters**, and makes a secret up if there is none ([main.finch:29](../../wisp_cli/starter/src/main.finch)).

**There are two guards against the same attack**, and neither is right alone. `SameOrigin` ignores the scheme ([guards.finch:19](../src/traffic/guards.finch)). `Csrf` cannot protect a form with files ([csrf.finch:25](../src/security/csrf.finch)), makes every page with a form private or uncacheable, and needs code in every form and every test. Roost has `SameOrigin` in front of its socket ([lib.finch:40](../../../apps/roost/src/lib.finch)), where it does nothing. `websocket.accept` saves it.

## Guide-level explanation

### A. Keys

**Make one** with the new command `birds keys:new`. It prints `wispkey_` and 43 letters. `KeyRing.parse` accepts nothing else. So a password, a cut-off copy or an empty variable stops the program at its start. A scanner for leaked secrets can recognise the prefix.

**Sign something** that a visitor carries and brings back. `Signed<T>` has a purpose, a type and an end. `read` answers with the value, with `.expired` if it was ours and is too old, or with `.notOurs` if it was changed or made for another purpose.

Everybody can read what is inside, and **nobody can take it back** before its end. What has to work only once, such as a new password, needs a row in a database.

**Change the key** in three steps. Each step reaches all servers before the next begins:

| Step | Setting | |
| --- | --- | --- |
| 1 | `old,new` | All accept the new one, and none signs with it |
| 2 | `new,old` | All sign with the new one |
| 3 | `new` | After the longest `expiresInSeconds` has passed |

With one server, step 1 is not needed. **If the key leaked, go straight to step 3** and accept that everything signed is void.

**Check a webhook.** The secret comes from the other service, so it is not in the ring:

```finch,ignore
let hooks = security.Webhooks.standard(secrets: [secret])?
.post("/hooks/billing") { req in
    let news = hooks.check(req)?        // news.id, news.sentAt, news.body
    …
}
```

`standard` reads [Standard Webhooks](https://github.com/standard-webhooks/standard-webhooks/blob/main/spec/standard-webhooks.md). For others, say where the parts are. This is GitHub:

```finch,ignore
let hooks = security.Webhooks.signedAs(secrets: [secret]) { req in
    guard let tag = encoding.decodeHex((req.header("X-Hub-Signature-256") ?? "").dropFirst(7)).ok() else { return nil }
    return .some(security.WebhookClaim(signed: req.raw.body, tags: [tag], sentAt: nil, id: nil))
}?
```

A service repeats a message when it got no answer, for days in some cases. So save `news.id` in a unique column, in the same transaction as what the message causes.

### B. Forms

Put the guard into the kernel once, inside `TrustedProxies` and `Cors` and outside sign-in. Then no route can be forgotten, and sign-in forms are covered too. A form has nothing in it but its fields.

**Another site that may post here**, such as a sign-in service that returns with a form, is named by its origin. Do that on the one route and not for the whole program, which then has the guard in its groups:

```finch,ignore
let fromApple = security.SameOrigin.new().trusting(["https://appleid.apple.com"])?
routes.group("/signin/apple") { inner in inner.use(fromApple).post("/", finish) }
```

**Webhooks, programs and tests need no exception.** They send neither header, and pass.

**A GET must not change anything.** The guard lets it through, since otherwise nobody could link to the site. So signing out is a form and not a link.

## Reference-level explanation

### A. Purposes that never meet

The ring keeps the secrets and derives a key for each use with HKDF-SHA-256, as today. The label of each key says what it is for:

```text
wisp cookie signature v1              wisp's own three, unchanged
application signature v1:unsubscribe  everything an application names
```

Wisp's labels all begin with `wisp `, and an application cannot change how its own begin. The purpose is the rest of the label, so two different purposes always give two labels. There is no list to keep and no name that is reserved. A purpose with a typing error signs well and is read by nobody, so make each `Signed` once and pass it on.

```finch,ignore
impl KeyRing {
    pub static func parse(_ text: String) -> Result<KeyRing, KeyError>      // .missing, .malformed
    pub static func newKey() -> Result<String, KeyError>
    pub static func generate() -> Result<KeyRing, KeyError>                 // for tests and one's own machine
}
impl<T: Encode & Decode> Signed<T> {
    pub static func new(_ keys: KeyRing, for purpose: String) -> Result<Signed<T>, KeyError>
    pub func sign(_ value: T, expiresInSeconds: Int) -> Result<String, wisp.Abort>
    pub func read(_ text: String) -> Result<T, SignedError>
}
```

- `KeyRing.new` and `accepting` go away, since `parse` reads a list. No error repeats what was given. The text is `<end>.<JSON in base64url>.<HMAC>`. The signature is checked first, in constant time, and nothing is decoded before that.
- A key without a purpose is not handed out. Nobody needs one yet, and it would be the way around all of this.
- In [RFC 0008](0008-settings.md), `s.key` reads this form and no other 32 bytes. It already refuses a missing key on a real server.
- A signed cookie without `maxAgeSeconds` has no end, so step 3 can end it early.
- **If B is turned down**, `Csrf.new(keys, sessionCookie:)` takes the ring, with a label of `wisp`'s own. Open forms then survive steps 1 and 2, and the starter reads its key with `parse`.

### A. Webhooks

`check` compares every signature in the request with every secret, in constant time, over the bytes as they arrived. Several secrets are for the time when the other service changes its own.

- **Time.** If the format has one, it may differ from ours by five minutes in either direction, as [Slack](https://docs.slack.dev/authentication/verifying-requests-from-slack/) advises. It is part of what is signed.
- **GitHub signs [only the body](https://docs.github.com/en/webhooks/using-webhooks/validating-webhook-deliveries).** An old message can be sent again for ever, and the id in its header can be changed. The example leaves the id out for that reason.
- **An empty secret is an error**, because anybody can compute a signature with it. That is what a forgotten variable gives.
- **Formats of single services are not built in**, since they are theirs to change. The guide shows GitHub, Slack and Stripe, and tests hold them to published examples.
- `WebhookSender.new(secrets:)` with `headers(id:body:)` signs in the standard form, for programs that send. Each receiver gets a secret of its own.

### B. The rule

For everything but GET, HEAD and OPTIONS, **and for every request that opens a WebSocket**:

1. More than one `Origin` or `Sec-Fetch-Site`: refuse.
2. `Origin` is on the list of `trusting`: pass.
3. `Sec-Fetch-Site` is `same-origin`: pass. If it is `same-site`, `cross-site` or unknown: refuse.
4. It is missing or `none`, so `Origin` decides. No `Origin`: pass.
5. `Origin` has the host and port of `Host`: pass, unless it begins with `http://` and `req.isSecure()` is true. Anything else, also `null`: refuse.

What browsers send, from our own run with a page at `site.test`:

| Request | Chromium 153 | Firefox 155 | WebKit 26.6 |
| --- | --- | --- | --- |
| Own form, HTTPS, also after a reload | `same-origin` | `same-origin` | `same-origin` |
| Own form, `no-referrer`, HTTPS | `same-origin`, `Origin: null` | the same | the same |
| From a subdomain | `same-site` | `same-site` | `same-site` |
| From another site, or from HTTP to HTTPS | `cross-site` | `cross-site` | `cross-site` |
| Own form, **plain HTTP** | only `Origin` | only `Origin` | only `Origin` |
| Socket over TLS, any page | **only `Origin`** | both | both |

- **Old browsers.** `Sec-Fetch-Site` came with Chrome 76, Firefox 90 and Safari 16.4, and [96.9 % of use](https://caniuse.com/mdn-http_headers_sec-fetch-site) has it. The rest falls to steps 4 and 5. Only browsers from [before 2020](https://words.filippo.io/csrf/) send neither. For them the `SameSite=Lax` of our cookies is what remains.
- **Plain HTTP** gets no `Sec-Fetch-Site`, except on one's own machine. Step 5 handles it. With `no-referrer` over plain HTTP, forms are refused. The default of `SecurityHeaders` is another one.
- **Subdomains are strangers.** An old blog at `blog.site.test` may be run by others. Name the ones you trust. There is no switch for all of them, and `trusting` refuses a star.
- **HTTP against HTTPS.** Browsers that send the header have it right. For the others, and for sockets in Chromium, step 5 needs `TrustedProxies`, as only that knows that visitors use HTTPS. Without it, step 5 compares hosts alone. HSTS closes that gap.
- **`none`** means that no page asked. We still look at `Origin`, unlike Go. WebKit [once sent `none`](https://bugs.webkit.org/show_bug.cgi?id=256472) for frames of other sites, fixed in 2024.
- **Sockets.** `websocket.accept` compares hosts itself (`allowsOrigin` in `stdlib/websocket/accept.finch`) and ignores the scheme, as `SameOrigin` does today. The guard now does this properly before it. A trusted origin has to be named in `AcceptOptions` as well.
- **`Cors`** decides who may *read*, and this who may *write*. A page elsewhere that does both must be in both lists. An API that any website may write to with a token goes in a group without the guard.

### B. What goes away

- `Csrf`, `csrfToken`, `csrfField`, `csrfTokenKey`, and `_csrf` in `readForm`. That is 254 lines with their tests, against 52 for the new guard without its tests.
- `traffic.SameOrigin` moves to `wisp.security`, beside `Cors`.
- **[RFC 0006](0006-forms.md):** `sightingForm(req)` becomes `html.Form.new("sighting")`, and a form needs no request any more. `carrying` was there for the token, so it is not built, and neither is the check for actions on other sites. If 0006 is built first, step 1 below removes both.
- **[RFC 0002](0002-uploads.md):** the rule that `_csrf` stands before the first file goes. The guard decides from the headers, before the body is read.
- **[RFC 0005](0005-testing.md):** its `Browser` should send `Sec-Fetch-Site` where a real one would.

The starter, rewritten and with its four tests passing, has 173 lines where it had 198. `app_tests.finch` no longer cuts a token out of a page.

### Where the code goes

**In the application:** which purposes there are, how long a value lasts, remembering the ids of webhooks, and the formats of single services. HMAC, HKDF and comparing in constant time are in the standard library already. Of the rest, by the [three questions](README.md#what-makes-something-belong-in-the-standard-library):

| | Wanted elsewhere | One right behaviour | Only possible there |
| --- | --- | --- | --- |
| `websocket.accept` comparing the scheme | Any server | Yes | **Yes**, and it needs to be told the scheme |
| The guard | Only servers for browsers | Nearly | No. Go has it there, as many use Go without a framework |
| Signed values, webhooks | Partly | No, formats are choices | No |

## Drawbacks

- The guard trusts one header of the browser. A proxy that removes `Sec-Fetch-Site` and `Origin` turns it off without a sign. A token would notice. A browser from before 2020 sends neither, and loses the token too.
- Over plain HTTP, behind a proxy that changes `Host`, all forms are refused until `trusting` names the public address.
- Keys made with `openssl rand` have to be made again.
- `Signed` is easy to use for things that one should be able to take back. Only the documentation warns.

## Rationale and alternatives

- **Do nothing.** Folio's copy of the ring stays, and so does the hole from HTTP to HTTPS.
- **Keep `Csrf` as a fallback**, as Laravel does. Then every form still needs its token, for browsers that `Origin` already covers.
- **Refuse if both headers are missing**, as SvelteKit does, or if only a cookie is there. That stops scripts, tests and webhooks, or needs a list of exceptions, to protect browsers from before 2020.
- **`Origin` alone.** It is `null` for our own pages with `no-referrer`, and does not match behind a proxy that changes `Host`. `Sec-Fetch-Site` is right in both cases.
- **An enum for purposes.** The compiler would find typing errors. But `KeyRing` would have to be generic over it, and so would everything that takes one.
- **Encrypted columns.** Not here. Step 3 would have to wait until every row was written again, and such a column cannot be searched. They need an RFC of `wisp_orm`. Encryption that always gives the same result is not an answer: Rails [cannot rotate its keys](https://guides.rubyonrails.org/active_record_encryption.html).

## Prior art

| System | What it does | What it teaches |
| --- | --- | --- |
| **Go** 1.25 | [`CrossOriginProtection`](https://pkg.go.dev/net/http#CrossOriginProtection): `Sec-Fetch-Site`, then `Origin` against `Host`. Lets both missing pass, and ignores the scheme in the fallback on purpose | We take the rule, and add the scheme, `none` and sockets. Its list of [exempt patterns matched too much](https://github.com/golang/go/issues/75054) at first. Groups do that job here |
| **Rails** | From 8.2, which is not released, [`:header_only`](https://edgeapi.rubyonrails.org/classes/ActionController/RequestForgeryProtection/ClassMethods.html) is the default and forms have no token. It lets `same-site` pass | People on a local network without HTTPS were locked out, so a missing header [now passes over HTTP](https://github.com/rails/rails/blob/main/actionpack/CHANGELOG.md). We do not trust subdomains |
| **Laravel** 13 | [The header first, then the token](https://laravel.com/docs/13.x/csrf). `originOnly` drops the token, `allowSameSite` is off | Two mechanisms, and `@csrf` in every form still |
| **Django** | Tokens. [A proposal](https://github.com/django/new-features/issues/98) for a second middleware is open. The first objection was that OWASP called the header only an addition | OWASP has since changed |
| **OWASP** | [Allows it](https://cheatsheetseries.owasp.org/cheatsheets/Cross-Site_Request_Forgery_Prevention_Cheat_Sheet.html) for software that "targets only modern browsers". Checking `Origin` as a fallback "is a mandatory requirement". Its section on `Origin` wants a missing one refused | We have the fallback. On the last point we follow Go, for the reason above |
| **SvelteKit** | [`Origin` against its own](https://github.com/sveltejs/kit/blob/main/packages/kit/src/runtime/server/csrf.js), for the content types of forms only. No tokens | It works without tokens. Judging by content type is one more thing to get wrong |
| **Phoenix** | Tokens. An [open change](https://github.com/phoenixframework/phoenix/pull/6913) requires the header for sockets | In our run Chromium sends none there, so requiring it would shut Chrome out |
| **Spring** | [Tokens](https://docs.spring.io/spring-security/reference/features/exploits/csrf.html). It explains at length what to do when the session with the token has ended. A [change like ours](https://github.com/spring-projects/spring-security/pull/19822) is open | Stale tokens trouble people everywhere |
| **Phoenix**, keys | [`Phoenix.Token`](https://phoenix.hexdocs.pm/Phoenix.Token.html): a purpose and an age. The age is given when reading | We put the end into the text, so that no reader can forget it |
| **Django** and **Laravel**, keys | `SECRET_KEY_FALLBACKS`, [`APP_PREVIOUS_KEYS`](https://laravel.com/docs/13.x/encryption) | A second setting for old keys cannot say "accept the new one, but do not sign yet". The order of one list can |

## Verification

- Every row of the table of browsers, as requests against the guard. A mutation of each of the five steps makes a test fail.
- For random pairs of purposes, a value for one is never read by the other. No application purpose gives a key of `wisp`'s own.
- Each step of the rotation understands its neighbours in both directions. A changed letter anywhere in a signed text gives `.notOurs`, never `.expired`.
- Webhooks against the published examples, with an empty secret, a wrong time and a changed body.

## Plan

1. **B:** the new `SameOrigin`, the starter without `Csrf`, then `Csrf` removed. It needs nothing of A.
2. **A:** the written form of a key, `keys:new`, and `KeyRing.parse` as the only way in.
3. `Signed`, then `Webhooks`, then `WebhookSender`.
4. *Standard library:* the scheme in `websocket.accept`.

## Unresolved questions

1. **Does `Csrf` go away altogether?** Recommended: yes. Nobody else uses these packages yet, and `Origin` covers the browsers that lack the new header.
2. **Do requests with neither header pass?** Recommended: yes.
3. **Is `same-site` refused, without a switch?** Recommended: yes. `trusting` names single subdomains.
4. **Does `KeyRing` accept only keys with the prefix `wispkey_`?** Recommended: yes. It is the only way to tell a key from a password.
5. **Is Standard Webhooks the only format built in?** Recommended: yes. The others are a few lines in the guide.

## Future possibilities

`check` of RFC 0008 could warn about a kernel without `SameOrigin`. `Sealed<T>` could stand beside `Signed<T>`, for values that the visitor must not read.

## What was checked

- **Run, on today's code:** all rows of the table under *Motivation*. They were requests built by hand and given to a `Kernel`, without a network.
- **Run, in a copy of `wisp`:** `KeyRing.parse` and `newKey`, `Signed`, `Csrf` on a ring, `SameOrigin`, `Webhooks` and `WebhookSender` compile and pass five tests. These include all four stages of the rotation, GitHub's published example and a published signature in the standard form. The other tests of `wisp` still pass, except one that expects another error for an empty key. The starter runs with the new guard and without a secret, and passes its tests.
- **Run, in browsers:** Chromium, Firefox and WebKit from Playwright, without a window, through a proxy to local servers with a certificate of our own. Not tried: Safari itself, telephones, web views and browsers from before 2023.
- **Read:** the linked pages and the source of Go, Rails, Laravel, SvelteKit and `websocket.accept`. That Rails 8.2 is not released comes from the list of versions on rubygems.org.
- **Not tried:** Slack's and Stripe's formats against a published example, `keys:new`, the time that signing takes, and the guard in front of a socket that really opens.
- **From memory:** `SECRET_KEY_FALLBACKS`, and that browsers from before 2020 honour `SameSite`.

## What was built

Part B came first and is as proposed. Part A differs in this:

| | |
| --- | --- |
| `s.key` | Answers with a `KeyRing` and not with a text to parse, so a wrong key is one of the mistakes that settings report together |
| `keys:new` | Runs before any setting is right, since a real server does not start without a key |
| `KeyRing.empty()` | New. Signs nothing and accepts nothing. It stands in for a key that was wrong, until the mistake is reported |
| `KeyRing.new` and `accepting` | Gone, as proposed. The error for too few bytes stays for `JwtKey` |
| `WebhookSender.newSecret()` | New, for the secret of a new listener |
| Slack and Stripe | How to read theirs is in `webhooks_tests.finch`. Slack's is held to its published example. Stripe publishes none with its secret |

**Folio keeps its own list of keys.** They are not a setting: each server makes one, sends it to the others, and all are accepted. That is not the ring's order of old and new.

- **Tests:** a signed text with each letter changed, 300 purposes, each step of a change with its neighbours, the published examples of Standard Webhooks, GitHub and Slack with changed parts and at both ends of the five minutes, and what a sender signs.
- **Not tried:** a real service that sends webhooks, and the time that signing takes.
