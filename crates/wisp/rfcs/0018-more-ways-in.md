# RFC 0018: A second factor, passkeys and signing in with others

**Status:** Not accepted, on 24 December 2026. OAuth, codes from an app and passkeys will not be built, and Finch is not asked for signatures. The text stays as a test of the design: [RFC 0009](0009-signing-in.md) has to leave room for them, so that they can be added without changing it. *Today* means wisps `90d5b11` with the Finch installed on 24 December 2026, and its sources at `925013a7`. Code marked `ignore` shows the proposal. *What was checked* says which parts ran in a prototype. This is one map with three parts. Each can be accepted alone, and a fourth section is a request to Finch that can be handed over by itself. It builds on [RFC 0009](0009-signing-in.md) (`StoredLogin`, the seal, "signed in recently") and [RFC 0010](0010-links-that-work-once.md) (mailed links).

## Summary

| Part | What it gives | Waits for | Size |
| --- | --- | --- | --- |
| 1. A code from an app | A stolen password is not enough | RFC 0009. **Nothing in Finch** | M |
| 2. Passkeys | Nothing to type, and nothing a false site can steal | RFC 0009, two kinds of signature in Finch | L |
| 3. Signing in with others | No password with us | RFC 0009. **Nothing in Finch** either, see below | M |

**Nobody has asked for any of the three.** So the recommendation is: accept the designs, build none of them now, and do two small things. Keep one door through which every sign-in goes, so that a second step can be put into it later. And hand the request to Finch, because it is small and others wait longest for it. Build part 1 when the first program with accounts is open to strangers.

## Motivation

A password that was used elsewhere too, or typed into a false page, lets a stranger in. RFC 0009 cannot help against that: the password is right. No program here has a workaround to show. Roost has only [`PasswordLogin`](../../../apps/roost/src/web/accounts_api.finch), and folio only its own passwords. That is also the reason to wait. The reason to write this down is how often others got it wrong. The [release notes of django-allauth](https://docs.allauth.org/en/latest/release-notes/recent.html) from September to December 2026 alone list these and more:

| Mistake | Where it is answered here |
| --- | --- |
| A code could be used twice, if it was written in another way, or came at the same moment | Part 1: the *step* is saved, in one conditional write |
| Failed passkeys used up the tries for codes, so strangers locked people out | Part 1: only who has shown the password can try |
| What a cancelled sign-in had proved counted for the next person, and a new password did not end one that was under way | Part 1: a half sign-in is a session of its own, with the seal of RFC 0009 |
| Passkeys were accepted without PIN or fingerprint | Part 2: always required, no setting |
| `"false"` was read as "address confirmed" | Part 3: only the JSON value `true` counts |
| A provider's changeable name was taken for the person | Part 3: `issuer` and `subject`, nothing else |

## Part 1: A code from an app

An authenticator app and the server share a secret. From it and the time, both work out the same six digits every 30 seconds ([RFC 6238](https://www.rfc-editor.org/rfc/rfc6238.txt), "TOTP"). The application calls one other function than before:

```finch,ignore
let second = auth.SecondStep.new(sessions, wisp_factors.Factors.new(db, keys), page: "/code")
.post("/login") { req in
    guard let login = passwords.check(req, name: given.name, password: given.password)? else { return tryAgain() }
    return second.signIn(req, login, on: wisp.redirect(to: next))       // instead of sessions.signIn
}
.post("/code") { req in
    match second.finish(req, code: given.code, on: wisp.redirect(to: next))? { … }    // .signedIn(reply, failuresBefore), .wrong or .locked
}
// To switch it on and off, behind RequireRecentProof:
let offer = second.offer(req, issuer: "Birds")?       // offer.address for the QR code, offer.text for typing
let codes = second.confirm(req, code: given.code)?    // nil if the code is wrong. Ten recovery codes, shown once. second.remove(req) undoes it
```

Without a second factor, `second.signIn` does what `sessions.signIn` does. With one, it goes to `/code`. **Every way in has to go through it**, also a link by mail and the end of "forgot my password". Otherwise the mailbox alone opens the account. Only a passkey is two factors in one. The factor counts only after `confirm`, or somebody whose app never took the secret would be locked out. `confirm` also ends the account's other sessions.

**Half signed in is not signed in.** After the password, the browser gets **a session of nobody**, with a note of who may become its owner: `userId` is nil, and `awaits` holds the account and its seal. So `req.principal` is nil, and each guard that exists today refuses it without knowing of second factors. It may do three things: send a code, send a recovery code, or start again. It ends after ten minutes, and a new password ends it at once. It is always a new session, and nothing it proved is kept if it is left. `finish` then calls `sessions.signIn`, which gives a third id. **Confirming** (`/confirm` of RFC 0009) goes the same way, so whoever leaves the code page then is signed out. That is the safe mistake. A flag `needsCode` on an ordinary session would be simpler, and every handler that forgets to look at it would be open.

**The rules:**

- **SHA-1, six digits, 30 seconds, 160 random bits. No settings.** The apps decide this: Google's [description of the address](https://github.com/google/google-authenticator/wiki/Key-Uri-Format) says that its app ignores `algorithm` and `period`, and on Android `digits` too. The weakness of SHA-1 is about collisions and does not matter for HMAC.
- **One step early or late is accepted.** RFC 6238 recommends at most one step for the network. We also take the next one, for a phone whose clock is ahead. So three codes are right at any moment.
- **The number of the last step is saved, and only a greater one is accepted.** The text of the code is never compared with an older one, so another way of writing it changes nothing.
- **A try is counted before it is judged**, by account and over all sessions. RFC 4226 says that it ["MUST be across login sessions"](https://www.rfc-editor.org/rfc/rfc4226.txt). Microsoft allowed ten tries a session and any number of sessions, and codes that were three minutes old. [Researchers were in after about an hour](https://cloudsecurityalliance.org/blog/2025/01/28/oasis-security-research-team-discovers-microsoft-azure-mfa-bypass), and the owner heard nothing.
- **After 100 failures in a row, only a recovery code helps, and it starts the count afresh.** This is the [limit of NIST](https://pages.nist.gov/800-63-4/sp800-63b.html), section 3.2.2.

**A limit by time alone is not enough.** Five tries in 15 minutes, for ever, find a right code within a year with a chance of 41 %. A hundred in a row have 0.03 %. If the owner signs in every day and so starts the count afresh, it is still 10 % in a year. So the owner has to hear of it: whoever fails here **knows the password**. `failuresBefore` lets the page say so, and a letter is the application's to send. Strangers without the password do not get this far, so they cannot lock anybody out.

**Recovery codes.** Ten codes of 120 random bits, written as `E5DW-BTRS-QWTX-4851-Z0K6-BD6W`. Capitals and hyphens do not matter. Each works once, and tries are not counted, since nobody guesses 120 bits. Only the SHA-256 is saved. NIST wants a slow, salted hash only below 112 bits. The page with them needs `Cache-Control: no-store`. They are **not** tickets of RFC 0010, although it mentions the idea: there, using one ends the owner's others. Who has lost the phone and the codes needs a person who decides. A letter that switches the factor off would make the mailbox the only factor. `wisp` does not offer it.

```finch,ignore
pub trait FactorStore: Send {
    func hasFactor(_ account: String) -> Result<Bool, wisp.Abort>
    func attempt(_ account: String) -> Result<AppSecret?, wisp.Abort>              // counts first. Nil after 100 failures
    func accept(_ account: String, step: Int) -> Result<Bool, wisp.Abort>          // false if a step as late was used
    func useRecovery(_ account: String, hash: String) -> Result<Bool, wisp.Abort>
}                                                                                  // and offer, confirm, remove
```

This is what the store must do. Each is one statement, such as `UPDATE … SET last_step = ? WHERE account = ? AND last_step < ?`, and its count of rows is the answer. A new crate `wisp_factors` has the two tables, as `wisp_sessions` has its own. The secret has to be readable to the server, so it is encrypted with a key derived from the program's ring ([RFC 0015](0015-keys-and-forms.md)). Changing that key means writing the secrets again, which `wisp_factors` has to offer.

**The QR code.** Without one, people type 32 characters. Finch cannot draw it. **Never send the address to a service that draws it**, since it holds the secret. `offer.address` as a link opens the app on a phone. For the rest I propose a small package `qr`, from text to rows of dark and light, with no dependencies. It needs nothing from inside Finch, so it need not be in the standard library.

**It works today.** Finch lacks HMAC with SHA-1 but has SHA-1. With this function, a prototype gives all six SHA-1 values of RFC 6238, appendix B (`94287082`, `07081804`, `14050471`, `89005924`, `69279037`, `65353130`):

```finch
import hash

func hmacSha1(key: [UInt8], data: [UInt8]) -> [UInt8] {
    var block = if key.count > 64 { hash.sha1(key) } else { key }
    while block.count < 64 { block = block.appending(0) }
    let inner = hash.sha1(block.map { byte in byte ^ 0x36 }.appending(contentsOf: data))
    return hash.sha1(block.map { byte in byte ^ 0x5c }.appending(contentsOf: inner))
}
```

## Part 2: Passkeys

The browser or phone makes a pair of keys for our domain and keeps the private one. To sign in, it signs a random challenge after asking for a fingerprint, a face or a PIN. A false site gets nothing, because the browser puts the true origin into what is signed.

```finch,ignore
let passkeys = auth.Passkeys.new(site: "example.org", name: "Birds", origins: ["https://example.org"])
passkeys.offer(req, account)          // the options for navigator.credentials.create(), as JSON
passkeys.register(req, answer)        // -> Passkey, to be saved
passkeys.ask(req)                     // the options for navigator.credentials.get()
passkeys.check(req, answer, find)     // -> the Passkey used, then sessions.signIn
```

A `Passkey` is a value: its id (unique over all accounts), the public key, the counter, whether it can be synchronised, a name for people, and when it was last used. The user handle that the browser gets is 32 random bytes of its own, not a name and not an address. **Registering a passkey is as strong as a password**, so it needs `RequireRecentProof`.

**What must be checked**, from [WebAuthn 3, sections 7.1 and 7.2](https://www.w3.org/TR/webauthn-3/#sctn-rp-operations). Each has an error of its own for the log. The page only learns that it did not work.

1. `type` is `webauthn.create` or `webauthn.get`. The challenge is ours: 32 random bytes, kept in the session, taken out before the check, valid for ten minutes.
2. **The origin equals one of ours, as a whole.** [webauthn-ruby](https://github.com/cedarcode/webauthn-ruby/security/advisories/GHSA-97v8-p42x-qfhv) searched for a part of the text, and [webauthn-rs](https://github.com/kanidm/webauthn-rs/security/advisories/GHSA-22w3-693w-x895) looked at how it ends. Pages in a frame of another site are refused.
3. The first 32 bytes of the authenticator data are the SHA-256 of our domain. Then the flags say that somebody was there (UP) and was verified (UV). BS without BE is refused. BE never changes.
4. The signature over the data and the SHA-256 of the client data is right.
5. When signing in: the user handle names the account that has this passkey. When registering: nobody has this id yet.
6. The counter: if it did not grow, say so in the log and let the person in. The standard calls it "a signal, but not proof". Synchronised passkeys stay at 0 (from memory).

**Attestation is left out.** It proves who made the device. We ask for `none`, which the standard allows, and read nothing from it. A bank or an employer may need it, and should use something else. It is also where mistakes are: SimpleWebAuthn [fetched addresses that an attacker had put into a certificate](https://github.com/MasterKale/SimpleWebAuthn/security/advisories/GHSA-j3h4-m3m2-7p7j), and [did not notice a false root](https://github.com/MasterKale/SimpleWebAuthn/security/advisories/GHSA-6hxq-p678-4hr2).

**What Finch lacks, exactly:** checking ECDSA on P-256 (`-7`) and RSA with PKCS #1 v1.5 and SHA-256 (`-257`). It has JSON, base64url, SHA-256, DER (`asn1.parseDer`) and Ed25519 (`-8`). Of the authenticator data we read 37 bytes at fixed places. CBOR and COSE keys are missing too, and **not needed**.

That is because `toJSON()` in the browser hands over the authenticator data and the key as DER. Browsers [must do so for just these three kinds of key](https://www.w3.org/TR/webauthn-3/#sctn-public-key-easy), and all current ones have `toJSON()` [since March 2025](https://developer.mozilla.org/en-US/docs/Web/API/PublicKeyCredential/toJSON). Older ones are not offered passkeys. The key then comes from the page. Without attestation nobody signs it in the other place either, so nothing is lost. It also avoids a danger: in webauthn-ruby, [strangers could reach the decoder](https://github.com/cedarcode/webauthn-ruby/security/advisories/GHSA-g35w-vq7x-8qcv) before any signature was checked. Extensions stand after byte 37, and we do not read them.

**All three signatures are wanted.** Most devices make P-256 (from memory). RSA is, in [Chrome's words](https://chromium.googlesource.com/chromium/src/+/main/content/browser/webauth/pub_key_cred_params.md), "necessary for compatibility with Microsoft Windows platform authenticators".

**Accounts without a password, and losing the device:**

- **Do not begin with accounts without a password**, although RFC 0009 allows them. First a passkey is one more way into an account that has a password. An account without one comes when people have two ways in. **The last way in cannot be deleted**, and the page should ask for a second passkey if the first cannot be synchronised (BE is 0).
- **Losing it:** a synchronised passkey is on the next device again. Otherwise the way back is a letter (RFC 0010) or a recovery code of part 1. The account is then as safe as that way back. This has to stand in the guide, because "nobody can steal it" is otherwise wrong.
- `ask` sends no list of passkeys for a name that was typed. Such a list tells strangers who has an account.

## Part 3: Signing in with others

OpenID Connect: we send the person to a service that knows them, and they come back with a code that our server exchanges for a statement about them.

```finch,ignore
let id = auth.Outside.new(issuer: "https://id.example", client: "birds", secret: secret, returnTo: "https://birds.example/signin/id")
.post("/signin/id/start") { req in id.start(req, sessions) }     // away
.get("/signin/id") { req in                                      // and back
    let who = id.finish(req, sessions)?                          // issuer, subject, email?, emailVerified, name?
    match people.with(issuer: who.issuer, subject: who.subject)? {
        case let .some(login) => second.signIn(req, login, on: wisp.redirect(to: "/"))
        case .none => meetSomebodyNew(req, who)
    }
}
```

- **Only the code flow, always with PKCE (S256), `state` and `nonce`.** None can be switched off. They are random, stand in the session with the issuer, are taken out before they are looked at, and hold for ten minutes. In Assent `nonce` is [off unless asked for](https://github.com/pow-auth/assent/blob/main/lib/assent/strategies/oidc.ex), and Socialite has [`stateless()`](https://laravel.com/docs/13.x/socialite#stateless-authentication).
- **It begins with a POST** behind the guard against other sites. OmniAuth began with a GET, and other sites could [tie an attacker's account to the victim's](https://github.com/advisories/GHSA-ww4x-rwq6-qpgf).
- **Each service has a path of its own to come back to**, and `iss` in the address is compared if it is there. Otherwise one bad service can make us send it the code of another ([RFC 9700](https://www.rfc-editor.org/rfc/rfc9700.txt), section 4.4).
- In the statement: `iss` is exactly ours, `aud` is us and nobody else, `exp` has not passed, `nonce` is ours, `sub` is not empty. **Nothing but the statement says who it is.** Assent and django-allauth took the address from [an unsigned field that Apple sends along](https://github.com/pow-auth/assent/security/advisories/GHSA-9fr5-g44g-9526).
- **Discovery:** the addresses come from `<issuer>/.well-known/openid-configuration`, over HTTPS only, and its `issuer` must equal ours. Kept for a day. The issuer is a setting and never comes from a visitor, so nobody can choose where our server connects to.
- Answers are limited in size and time, redirects are not followed, and the access token is thrown away. The way back is a link from another site, so `sessions.strictSameSite()` loses the session. `start` refuses to work with it.

### RS256 and keys that change are not needed at first

Statements are signed with RSA by default, and Finch cannot check that. But in the code flow our server fetches the statement itself, over TLS. For this case [the standard](https://openid.net/specs/openid-connect-core-1_0.html#IDTokenValidation) says that "the TLS server validation MAY be used to validate the issuer in place of checking the token signature". The library `openid-client` [does so by default](https://github.com/panva/openid-client/blob/main/docs/functions/enableNonRepudiationChecks.md). Spring Security [checks the signature](https://docs.spring.io/spring-security/reference/servlet/oauth2/login/advanced.html#oauth2login-advanced-idtoken-verify). We recommend the first. It needs no list of keys and no rule for when to fetch it again. **It holds only for a statement that our server fetched**, so no public function takes one as text.

Once a statement comes through the browser or is sent to us, as with signing out from the other side, the signature is a must. `JwtKey.rs256(verifying:)` and `.es256(verifying:)` join today's two in [jwt_keys.finch](../src/auth/jwt_keys.finch). The key goes on fixing the algorithm, and both can only check. Keys come from the `jwks_uri` of the discovery, never from an address in the token. An unknown `kid` fetches the list again, at most once a minute for all visitors together. If that fails, the old list stays.

### Joining it with an account that is there

**The issuer and the subject together are the person, and nothing else.** The standard says that an address "MUST NOT" be used for this. `(issuer, subject)` gets a unique index in the application.

| Who comes back | What happens |
| --- | --- |
| The pair is known | Signed in |
| Unknown, and somebody is signed in here, recently | The pair is added to that account |
| Unknown, and the address is free | A new account. The address counts as confirmed only if `emailVerified` |
| Unknown, and **an account has this address** | **Nothing is joined.** "Sign in as you always do, then connect it in your settings" |

The last row costs people a step, for two reasons. **The service did not check the address:** anybody can give an account in their own Microsoft tenant [any address](https://www.semperis.com/blog/noauth-abuse-alert-full-account-takeover/) ("nOAuth"). **Or the account was planted:** somebody signs up here with the victim's address and a password, and waits. The victim comes with the service, the two are joined, and the first password still works. A study found [at least 35 of 75 large sites](https://www.usenix.org/conference/usenixsecurity22/presentation/sudhodanan) open to this or a relative of it.

**What it does not do.** Being such a service stays out: it is a product of its own. **GitHub** sends no statement when people sign in (from memory), so it would need an adapter. **Apple** comes back with a [form from another site](https://developer.apple.com/forums/thread/121760) if one asks for name or address, and our `SameSite=Lax` cookie is not sent with that.

## The request to Finch: checking RSA and P-256 signatures

*This section can be read alone.* Finch signs and checks with Ed25519 only. Much of the world signs with RSA or P-256: passkeys, JSON Web Tokens of others, webhooks and signed downloads. We ask for **checking only**. Signing with RSA is not needed, and it is the dangerous half.

```finch,ignore
pub func hmacSha1(key: [UInt8], data: [UInt8]) -> [UInt8]                       // in hash, the rest in crypto
pub func verifyHmacSha1(key: [UInt8], data: [UInt8], expectedTag: [UInt8]) -> Bool
impl P256VerifyingKey {                                                         // a struct: Equatable, Debug
    pub static func fromSpki(_ der: [UInt8]) -> Result<P256VerifyingKey, CryptoError>
    pub static func fromBytes(_ point: [UInt8]) -> Result<P256VerifyingKey, CryptoError>   // 04, x, y: 65 bytes
    pub func toBytes() -> [UInt8]
    pub func verifyFixed(message: [UInt8], signature: [UInt8]) -> Bool          // r and s, 32 bytes each, as in JSON Web Tokens
}
impl SignatureVerifier for P256VerifyingKey                                     // ECDSA with SHA-256, r and s as DER
impl RsaVerifyingKey {                                                          // a struct: Equatable, Debug
    pub static func fromSpki(_ der: [UInt8]) -> Result<RsaVerifyingKey, CryptoError>
    pub static func fromComponents(modulus: [UInt8], exponent: [UInt8]) -> Result<RsaVerifyingKey, CryptoError>
}
impl SignatureVerifier for RsaVerifyingKey                                      // PKCS #1 v1.5 with SHA-256
```

- **The two forms of a P-256 signature have two functions.** A function that guesses the form would accept what a protocol forbids.
- **A bad key is refused when it is made**: a point not on the curve, another curve, a compressed point, bytes after the end, an RSA key under 2,048 or over 8,192 bits. `ring` looks at the point only when it checks a signature, so making a key needs a step of its own.
- `verify` answers false for every malformed signature and never traps. **Constant time:** checking a signature uses only public values, so it need not be. `verifyHmacSha1` has to be, like its two neighbours in `mac.finch`.
- **No new dependency.** The runtime already has `ring` 0.17 for TLS. It offers `ECDSA_P256_SHA256_ASN1`, `ECDSA_P256_SHA256_FIXED`, `RSA_PKCS1_2048_8192_SHA256` with `RsaPublicKeyComponents`, and `HMAC_SHA1_FOR_LEGACY_USE_ONLY`. SHA-1 already goes through `ring` (`crates/finch-rt/src/batteries/crypto.rs`). The crates `rsa` and `p256` would be new, and are not needed.

| For | Test vectors |
| --- | --- |
| `hmacSha1` | RFC 2202, RFC 6238 appendix B, [Wycheproof](https://github.com/C2SP/wycheproof/tree/main/testvectors_v1) (Apache 2.0) `hmac_sha1_test.json` |
| P-256 | [WebAuthn 3](https://www.w3.org/TR/webauthn-3/#sctn-test-vectors) 16.2, Wycheproof `ecdsa_secp256r1_sha256_test.json` (DER) and `ecdsa_secp256r1_sha256_p1363_test.json` (fixed) |
| RSA | WebAuthn 3, 16.10, Wycheproof `rsa_signature_2048_sha256_test.json`, and the same for 3072 and 4096 |

**Does it belong there?** By the [three questions](README.md): others want it (tokens, webhooks, updates), a standard sets its behaviour, and only the runtime can do it fast. Written in Finch with `bignum`, one check of P-256 took 23 ms against 0.03 ms in `ring`, and one of RSA with 3,482 bits 0.29 ms against 0.08 ms (release builds, one run, Mac with a load of about 20). RSA would do. With P-256, a stranger could keep a core busy with 43 requests a second.

## Drawbacks

Part 1 adds a crate, a trait and a page, and people who lose their phone. Codes can still be typed into a false page. Only part 2 helps against that. `sessions.signIn` stays public, so an application can go past the second step by mistake. Without signatures, part 3 trusts TLS alone. A company's proxy that opens TLS could then sign in as anybody.

## Rationale and alternatives

- **Do nothing.** Right for now, and wrong once strangers have accounts. **Passkeys first**, since they are better. They cost more, wait for Finch, and need a way back that part 1 supplies.
- **Codes by mail or SMS as a second factor.** With "forgot my password", the mailbox would be both factors. SMS costs money and can be redirected.
- **"Trust this browser for 14 days."** Left out at first. It is a second cookie that lets people in, and has to end with the password.

## Prior art

| System | What it does | What it teaches |
| --- | --- | --- |
| **Laravel** | [Fortify](https://laravel.com/docs/13.x/fortify) has codes that must be confirmed, recovery codes that can be shown again, and passkeys. Socialite has [fakes for tests](https://laravel.com/docs/13.x/socialite#testing) | Confirm first. We show recovery codes once, since we keep only hashes. Our tests need a fake service too |
| **django-allauth** | [Codes, recovery codes and passkeys](https://docs.allauth.org/en/latest/mfa/configuration.html), with some 25 settings. Tolerance 0 by default | Several mistakes above were in one setting among many, such as the tolerance |
| **Rails** | [rotp](https://github.com/mdp/rotp) gives back the time to save and takes `after:`. webauthn-ruby, OmniAuth | The right idea, left to the caller. Forgetting it shows nowhere |
| **Phoenix** | [NimbleTOTP](https://github.com/dashbitco/nimble_totp/blob/master/lib/nimble_totp.ex) with `since:`, and a warning that limits are yours. [Wax](https://github.com/tanguilp/wax) supports all kinds of attestation | A warning in the documentation is what we want to replace |
| **Spring Security** | Each [factor is an authority](https://docs.spring.io/spring-security/reference/servlet/authentication/mfa.html) of a signed-in person, and rules ask for several. [Passkeys](https://docs.spring.io/spring-security/reference/servlet/authentication/passkeys.html) are in memory by default | More flexible, but as I read it, a rule that forgets a factor lets half a sign-in through |
| **Ktor** | [OAuth](https://ktor.io/docs/server-oauth.html), and a newer plugin with discovery and checked statements | Plain OAuth was not enough for signing in |

## Verification

Two requests at once with one code, and with one recovery code: exactly one gets in, on all three databases. A test walks through all routes with a half signed-in session and gets what a stranger gets. Without `last_step < ?`, and without counting first, a test must fail. Each check of part 2 and part 3 has a case that breaks only that check. Chrome has a virtual authenticator for tests, and a small service in the test plays the other side.

## Plan

1. **Now:** hand over the request to Finch. When RFC 0009 is built, let every example sign in through one function of the application.
2. **When a program needs it, part 1:** `AppSecret` with the vectors, then `awaits` and `SecondStep` with a store in memory, then `wisp_factors`, then `qr`.
3. **Part 3 without signatures**, for one service that somebody wants.
4. **Part 2**, after Finch: as one more way in, then accounts without a password. Signatures for part 3 only when a statement comes another way.

## Unresolved questions

1. **Build none of the three now?** Recommended: yes. Only step 1 of the plan.
2. **Is a half signed-in session a session of nobody?** Recommended: yes. Every guard then refuses it without a change.
3. **100 failures in a row, and then only a recovery code?** Recommended: yes, together with telling the owner.
4. **Leave out attestation for good?** Recommended: yes.
5. **Part 3 without checking signatures at first?** Recommended: yes, as the standard allows, as long as no function takes a statement from outside.
6. **Never join accounts by address, not even as a setting?** Recommended: yes.
7. **A package `qr` of our own?** Recommended: yes, but only together with part 1.

## What was checked

- **Run in Finch `925013a7`:** the function above, with the six values. A prototype with today's `Sessions`, where `awaits` stood in the session's data and `finish` answered nil for wrong and locked alike: a half session is nobody, two requests at once with one code let one in, a recovery code works once, 100 failures lock and a recovery code still works. The store was an actor, not a database.
- **Run:** all checks of part 2 for signing in, with an answer from section 16.13 of the standard, and refusals of a wrong challenge, origin and domain. Ed25519 with Finch, P-256 and RSA with about 100 lines of Finch written for the test. The answers of 16.2, 16.10 and 16.11 are rightly refused, since their UV is not set. Their signatures are right. Also `finish` of part 3 against a made-up service: wrong state, issuer, audience, nonce and time, and `"false"` as a text. In Rust, `ring` 0.17.14 accepts the signatures of 16.2, 16.10 and 16.11, and refuses the first after one bit was changed.
- **Read:** the standards, notices and pages linked here, some in part, and the page on Microsoft's codes through a summary. The table of chances is arithmetic: three right codes in a million.
- **Not tried:** real apps, browsers, passkeys or services, registering a passkey, discovery, lists of keys, databases, Wycheproof, the encryption of secrets, `failuresBefore`, a QR code. `StoredLogin` with a seal does not exist yet, so the examples that use it were not compiled.
