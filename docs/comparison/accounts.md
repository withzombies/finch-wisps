# Accounts and security compared with seven frameworks

24 December 2026. Wisps commit 90d5b11, Finch 2704fca6. I read the code of `wisp.auth`, `wisp.security`, `wisp.traffic`, `wisp_sessions`, `wisp_cli`, folio, roost and the starter, and the web pages linked here. Nothing was built, run or tried. The seven are Django, Drupal, Laravel, Rails, Spring Security, Ktor and Phoenix. Folio and roost are evidence only.

How to read the tables: "not looked up" means just that, and not that the framework lacks it.

## PasswordLogin and Throttle

**What it does today.** `PasswordLogin` asks the application for a stored hash and checks it with Argon2id ([auth_passwords.finch:46](../../crates/wisp/src/auth/auth_passwords.finch#L46)). An unknown name is checked against a decoy, so both failures take the same time ([auth_passwords.finch:77](../../crates/wisp/src/auth/auth_passwords.finch#L77)). `throttled(by:)` counts attempts for each name as it was typed ([auth_passwords.finch:68](../../crates/wisp/src/auth/auth_passwords.finch#L68)). `Throttle` is a fixed window in one process ([guards.finch:36](../../crates/wisp/src/traffic/guards.finch#L36)), and `RateLimit` a token bucket used as middleware ([rate_limit.finch:79](../../crates/wisp/src/traffic/rate_limit.finch#L79)).

**How its users use it.**

| User | What it uses |
| --- | --- |
| roost | `PasswordLogin` with a `Throttle` of 10 a minute ([accounts_api.finch:60](../../apps/roost/src/web/accounts_api.finch#L60)), and `RateLimit` of 200 a minute for each address around sign-up and sign-in ([routes.finch:8](../../apps/roost/src/web/routes.finch#L8)) |
| folio | No `PasswordLogin`. `Throttle.new` stands in 11 places: nine in [limits.finch:57](../../apps/folio/src/web/limits.finch#L57) and above it, two in `content_api.finch` |
| starter | None, it has no accounts |

**Their workarounds.**

- Folio counts guesses twice, and says why: "The second is higher than what one visitor may try, or anybody could keep the owner out by guessing." ([limits.finch:32](../../apps/folio/src/web/limits.finch#L32)). It allows 10 in five minutes for one visitor and name, and 100 for a name from everybody. This, `PerClient` and the calls around them take about 45 lines.
- `PerClient` ([limits.finch:13](../../apps/folio/src/web/limits.finch#L13)) exists because the address may be unknown. Those visitors share an allowance that is 20 times as large.
- `now: model.now()` is passed by hand at every call of `use`. A `Throttle` has no clock of its own, though `PasswordLogin`, `Sessions` and the JWT types do.
- Folio wrote the decoy again as a constant ([accounts.finch:26](../../apps/folio/src/storage/accounts.finch#L26)), because it looks up up to five people who share a name and so cannot use `PasswordLogin`.
- The rule for a new password is written twice, differently. Folio wants 10 to 512 **bytes** ([accounts.finch:183](../../apps/folio/src/storage/accounts.finch#L183)) but tells people "at least 10 characters" ([entries.finch:29](../../apps/folio/src/admission/entries.finch#L29)), so five Cyrillic letters pass. Roost wants 10 **characters** and at most 1,024 bytes ([accounts_api.finch:31](../../apps/roost/src/web/accounts_api.finch#L31)). Neither refuses `password123`.
- The rule for a name is written twice too ([accounts.finch:188](../../apps/folio/src/storage/accounts.finch#L188), [accounts_api.finch:42](../../apps/roost/src/web/accounts_api.finch#L42)).

**The same thing in the seven.**

| Framework | How it looks | Better or worse |
| --- | --- | --- |
| Django | `authenticate(request, username=, password=)` | Hashes again at sign-in when the cost changed, and has a list of 20,000 common passwords ([passwords](https://docs.djangoproject.com/en/6.0/topics/auth/passwords/)). Does not limit attempts at all ([security](https://docs.djangoproject.com/en/6.0/topics/security/)) |
| Drupal | `user.flood.yml` | Two counts out of the box: 50 an hour for an address, 5 in six hours for a user and address together ([defaults](https://api.drupal.org/api/drupal/core%21modules%21user%21config%21install%21user.flood.yml/11.x)) |
| Laravel | `Password::min(8)->uncompromised()` | Counts by name and address, hashes again at sign-in ([authentication](https://laravel.com/docs/12.x/authentication)), asks a public service about leaked passwords ([rules](https://laravel.com/docs/13.x/validation/sections/13-validating-passwords.md)) |
| Rails | `rate_limit to: 10, within: 3.minutes, only: :create` | By address unless told otherwise ([rate limiting](https://api.rubyonrails.org/classes/ActionController/RateLimiting/ClassMethods.html)) |
| Spring Security | not looked up | not looked up |
| Ktor | not looked up | not looked up |
| Phoenix | generated code | Generated pages do not try to hide who has an account ([phx.gen.auth](https://phoenix.hexdocs.pm/mix_phx_gen_auth.html)). Limits not looked up |

**What THEIR users work around.**

- Django has no limit, so people install [django-axes](https://django-axes.readthedocs.io/en/latest/4_configuration.html). By default it locks out an address, and a pair of name and address has to be configured. An office behind one address is then locked out together (my reading).
- Rails had none before `rate_limit`, so people use [rack-attack](https://github.com/rack/rack-attack). Its README gives two warnings. Normalise the name "using the same logic as your authentication process, to protect against rate limit bypasses". That is exactly our weakness A below. And counts in memory are of little use with several processes, which is true of `Throttle` as well.
- NIST now asks for 15 characters where a password is the only factor, a comparison with a list of common and leaked ones, no rules on mixing kinds of characters, and at most 100 failures in a row ([SP 800-63B-4](https://pages.nist.gov/800-63-4/sp800-63b.html)). `PasswordLogin` has nothing for any of these.
- [Have I Been Pwned](https://haveibeenpwned.com/API/v3) answers for the first five digits of a SHA-1, needs no key and can be downloaded. Finch has `hash.sha1Hex` and an HTTP client, so an application could do it today.

**Verdict.** Improve, in wisp. Size M. RFC **"Signing in with a password"**. It must solve:

- Two counts: a small one for name and visitor, a larger one for the name. One call sets both, with checked numbers.
- Count by what the lookup found. The application says which account it is, so that no spelling gives a fresh allowance. A name that nobody has still counts.
- Visitors whose address is unknown.
- New hashes at sign-in when the cost changed. `check` can only answer with a `Principal` today, so it needs a way to say "store this hash".
- One rule for new passwords, as a `wisp_input.Rule` that counts characters, has an upper limit in bytes and refuses a short list of common ones. Asking a service about leaks stays an application's choice, since it calls out and can fail.
- A clock in `Throttle`, so `use(key)` is enough.

Counting across several servers is a matter for the cache of RFC 0004 and not for this one.

## Sessions and wisp_sessions

**What it does today.** `Sessions` keeps a hash of a random id, gives a new id at sign-in ([sessions.finch:94](../../crates/wisp/src/auth/sessions.finch#L94)), uses a `__Host-` cookie and ends sessions after two idle hours or seven days ([sessions.finch:34](../../crates/wisp/src/auth/sessions.finch#L34)). It can sign out everywhere or elsewhere ([sessions.finch:120](../../crates/wisp/src/auth/sessions.finch#L120)). A `Session` is a user, a map of text and two times ([session_store.finch:8](../../crates/wisp/src/auth/session_store.finch#L8)). `wisp_sessions` keeps them in a database and deletes old ones with `sweep()` ([lib.finch:31](../../crates/wisp_sessions/src/lib.finch#L31)).

**How its users use it.** Two of three.

- roost: [lib.finch:25](../../apps/roost/src/lib.finch#L25), with 7 and 30 days.
- starter: [lib.finch:31](../../crates/wisp_cli/starter/src/lib.finch#L31), for visitors without accounts, to remember the last place.
- folio: its own, because a session has to be valid on every server of the cluster ([accounts.finch:88](../../apps/folio/src/storage/accounts.finch#L88), [credentials.finch:1](../../apps/folio/src/storage/credentials.finch#L1), about 90 lines).

**Their workarounds.**

- **The seal.** Folio stores with each session a hash of the password's hash and a random value, and compares it at every request ([accounts.finch:111](../../apps/folio/src/storage/accounts.finch#L111)). "Changing either one ends every session the account has [...] Nothing has to be found and deleted for that to work." It covers a race too: "If it is changed in between, the session is worthless from the start" ([accounts.finch:55](../../apps/folio/src/storage/accounts.finch#L55)). `Sessions` has neither.
- **Clearing up.** Roost wrote a loop for `sweep()` of nine lines, with a counter of seconds ([main.finch:71](../../apps/roost/src/main.finch#L71)). It drops the error. The starter needed a job, a timetable entry and an arm of a `match` ([work.finch:43](../../crates/wisp_cli/starter/src/work.finch#L43)). Two users, two ways, about ten lines each.
- **HTTP on one's own machine.** `if overHttps { kept } else { kept.insecureForLocalWork() }` stands in [lib.finch:27](../../apps/roost/src/lib.finch#L27) and [lib.finch:32](../../crates/wisp_cli/starter/src/lib.finch#L32), and the same shape again for headers ([lib.finch:56](../../apps/roost/src/lib.finch#L56), [lib.finch:52](../../apps/folio/src/lib.finch#L52)) and for `Csrf` ([lib.finch:34](../../crates/wisp_cli/starter/src/lib.finch#L34)): five times in three programs.
- **Sockets that outlive a session.** Roost gives each call a closure that looks again every so often ([accounts_api.finch:74](../../apps/roost/src/web/accounts_api.finch#L74), [talk.finch:205](../../apps/roost/src/live/talk.finch#L205)). Folio tells open documents itself through `Library.disconnect` ([library.finch:25](../../apps/folio/src/live/library.finch#L25)), and checks as well ([session.finch:43](../../apps/folio/src/live/session.finch#L43)). `Sessions` offers nothing for it. Its `current` also postpones the idle end each time, so asking keeps a session alive.

**The same thing in the seven.**

| Framework | How it looks | Better or worse |
| --- | --- | --- |
| Django | `update_session_auth_hash(request, user)` | Each session has an HMAC of the password field and is checked at each request ([auth](https://docs.djangoproject.com/en/6.0/topics/auth/default/)). This is folio's seal, built in |
| Drupal | not looked up | not looked up |
| Laravel | `Auth::logoutOtherDevices($password)` | Works only with the `auth.session` middleware ([docs](https://laravel.com/docs/12.x/authentication)) |
| Rails | generated `Session` model | A row with address and browser, so a list can be shown ([security guide](https://guides.rubyonrails.org/security.html)) |
| Spring Security | not looked up | not looked up |
| Ktor | `install(Sessions) { cookie<UserSession>("s") }` | Typed data, which is nicer than our map. In memory "intended for development only", `secure` set by hand ([sessions](https://ktor.io/docs/server-sessions.html)) |
| Phoenix | `renew_session(conn, user)` in your own code | 14 days, a new token after 7, tokens in a table and all deleted when the password changes. Open pages get a "disconnect" broadcast ([template](https://raw.githubusercontent.com/phoenixframework/phoenix/main/priv/templates/phx.gen.auth/auth.ex.eex)) |

**What THEIR users work around.**

- Laravel: people keep asking when to call `logoutOtherDevices` around a change of password ([thread](https://laracasts.com/discuss/channels/laravel/when-should-logoutotherdevices-be-called-when-changing-password)). Something to remember gets forgotten.
- Ktor: sessions kept in the cookie cannot be ended by the server ([older docs](https://ktor.io/docs/old/client-server.html)). I found no advice there on a new id at sign-in. Ours does this without being asked.
- Rails: the gem [authentication-zero](https://github.com/lazaronixon/authentication-zero) generates a list of sessions and a password prompt before sensitive changes, which the built-in generator lacks.
- Phoenix: erasing the session at sign-in loses a visitor's data, and the template explains in a comment how to carry it over. Ours carries it over, unless another account left it.

**Verdict.** Improve, in wisp. Size M. RFC **"Sessions that end with the password"**. It must solve:

- A seal: `signIn` is given text that stands for the current password, and the lookup of the account returns the one that holds now. If they differ, there is no session. `StoredLogin` can carry it from the check to the sign-in, which closes the race.
- When somebody last proved who they are, in the session (see the next section but one).
- A list of a user's sessions, with a name for the browser that the application chooses, and ending one of them. RFC 0001 already names this as later work.
- Whether a session still holds, for sockets, without postponing its end.

Messages shown once and typed data are also named in RFC 0001 and belong there. `sweep()` could run from `signIn`, as folio does in [accounts.finch:99](../../apps/folio/src/storage/accounts.finch#L99). That would remove both loops and needs no RFC (S).

## Tokens and JWT

**What it does today.** `SecretToken` makes 256 random bits and the hash to store ([auth_tokens.finch:16](../../crates/wisp/src/auth/auth_tokens.finch#L16)). `BearerAuth` takes a closure that finds the owner ([auth_tokens.finch:38](../../crates/wisp/src/auth/auth_tokens.finch#L38)). The table, the scopes and the expiry are the application's. JWT knows HS256 and Ed25519. The key fixes the algorithm ([jwt_keys.finch:9](../../crates/wisp/src/auth/jwt_keys.finch#L9)), an expiry is required, and a second key can be accepted.

**How its users use it.** No program here uses `BearerAuth`, `BasicAuth` or JWT. `wisp.auth` uses `SecretToken` for sessions.

**Their workarounds.** Folio writes `tokenHash` ([accounts.finch:185](../../apps/folio/src/storage/accounts.finch#L185)) and `crypto.randomHex(32)` again in [accounts.finch:93](../../apps/folio/src/storage/accounts.finch#L93), [registrar.finch:245](../../apps/folio/src/mail/registrar.finch#L245) and [invitations.finch:90](../../apps/folio/src/mail/invitations.finch#L90). `SecretToken` does precisely this, and folio does not import `wisp.auth`. That is a sign that it is hard to find rather than that it is wrong.

**The same thing in the seven.**

| Framework | How it looks | Better or worse |
| --- | --- | --- |
| Django | not in the core, as far as I know (from memory) | not looked up |
| Drupal | not looked up | not looked up |
| Laravel | `$user->createToken('ci', ['orders:read'])->plainTextToken` | Table, abilities, last use and a clean-up command. Tokens **never expire** by default, and `tokenCan` is always true for the first-party page ([Sanctum](https://laravel.com/docs/12.x/sanctum)) |
| Rails | `generates_token_for :reset, expires_in: 15.minutes` | For links, not for programs ([API](https://api.rubyonrails.org/classes/ActiveRecord/TokenFor/ClassMethods.html)) |
| Spring Security | resource server with a list of public keys | ID tokens are RS256 by default ([advanced login](https://docs.spring.io/spring-security/reference/servlet/oauth2/login/advanced.html)). We cannot check those |
| Ktor | not looked up | not looked up |
| Phoenix | `Phoenix.Token.verify(conn, "user socket", t, max_age: 86400)` | Signed value with a purpose and an age, no table and no way to revoke ([docs](https://phoenix.hexdocs.pm/Phoenix.Token.html)) |

**What THEIR users work around.**

- **Revoking a JWT.** Guardian's own page says that "nothing may happen by default when you `revoke` a token", and sends people to GuardianDb, a table of issued tokens ([readme](https://guardian.hexdocs.pm/readme.html)). Then the table could have held a random token from the start.
- **Too much machinery.** Laravel's page on Passport says to use it only if you "absolutely" need OAuth2, and points to Sanctum otherwise ([Passport](https://laravel.com/docs/13.x/passport)).
- **One package for pages and for programs.** Sanctum serves both. Forums are full of 419 answers from a wrong list of domains, port or cookie domain ([one](https://laracasts.com/discuss/channels/laravel/419-csrf-mismatch-on-sub-domain), [two](https://laracasts.com/discuss/channels/laravel/laravel-sanctum-app-only-working-on-mozilla)). Keep `Sessions` for pages and tokens for programs.

**Verdict.** Leave JWT and `BearerAuth` as they are. Add a table of tokens beside `wisp_sessions`. Size M. RFC **"Tokens for programs"**. It must solve:

- A row with a name, the hash, an owner, scopes, an end that must be given, and the time of last use, written at most once in a while.
- Scopes as an enum of the application, not as text, and a guard for a route that names one.
- A `Principal` that says how the caller came in. Otherwise a token with few scopes passes every guard that only asks for a user. Its three fields are in [request.finch:11](../../crates/wisp/src/request.finch#L11).
- A prefix chosen by the application, so that leaked tokens can be recognised by scanners.

No program here needs it yet, so it comes late in the order.

## Authenticate, RequireUser and roles

**What it does today.** `Authenticate.using(..).or(..)` asks several ways who is calling. `RequireUser` answers 401, or with `redirecting(to:)` sends readers of pages to a sign-in page ([auth.finch:73](../../crates/wisp/src/auth/auth.finch#L73)). `RequireRole` and `RequireAnyRole` compare text ([auth.finch:87](../../crates/wisp/src/auth/auth.finch#L87)).

**How its users use it.** Roost has `Authenticate` with `SessionAuth` ([accounts_api.finch:65](../../apps/roost/src/web/accounts_api.finch#L65)) and `RequireUser` twice ([routes.finch:14](../../apps/roost/src/web/routes.finch#L14), [lib.finch:40](../../apps/roost/src/lib.finch#L40)). Folio has its own `SignedIn` ([doors.finch:66](../../apps/folio/src/admission/doors.finch#L66)). Nobody uses `redirecting`, `RequireRole`, `RequireAnyRole`, `BasicAuth` or `.or`.

**Their workarounds.**

- Folio's middleware (20 lines) exists for one more answer: "this server has not heard of your sign-in yet", which is 503 ([doors.finch:88](../../apps/folio/src/admission/doors.finch#L88)). It also carries the shown name through `withLocal("display", ...)`, because `Principal` has no room for it.
- **The password before a sensitive change.** Folio's `prove` ([account_api.finch:126](../../apps/folio/src/web/account_api.finch#L126), 15 lines) asks for the password again, counts attempts by account and hands a seal through each change. It is used for the password and the address.
- **Signing in within tests.** Each program wrote it: `Visitor` and `somebody` in [app_tests.finch:14](../../apps/roost/src/app_tests.finch#L14) (about 40 lines), `Browser` and `signedIn` in folio's scenarios, and a `send` in [app_tests.finch:12](../../crates/wisp_cli/starter/src/app_tests.finch#L12) that finds the token in the HTML. Outside wisp's own tests, 8 lines set a `Cookie` header by hand.
- **Back to where one was.** `redirecting` drops the page that was wanted, and a test holds it to that ([auth_tests.finch:99](../../crates/wisp/src/auth/auth_tests.finch#L99)). Folio does it in Elm, where the address is taken apart and built afresh, so that it cannot lead to another site.

**The same thing in the seven.**

| Framework | How it looks | Better or worse |
| --- | --- | --- |
| Django | `@login_required` | Adds `?next=`, and checks the host of it ([auth](https://docs.djangoproject.com/en/6.0/topics/auth/default/)) |
| Drupal | not looked up | not looked up |
| Laravel | `redirect()->intended('dashboard')`, `->middleware('password.confirm')` | Wanted page kept in the session, password asked again after three hours ([docs](https://laravel.com/docs/12.x/authentication)) |
| Rails | `redirect_to url_from(params[:next]) \|\| root_path` | `url_from` gives nil for another host, and `redirect_to` refuses one ([redirecting](https://api.rubyonrails.org/classes/ActionController/Redirecting.html)) |
| Spring Security | authorities with a time, `validDuration` | "Proved within ten minutes" is a rule like any other, and what is missing decides where one is sent ([MFA](https://docs.spring.io/spring-security/reference/servlet/authentication/mfa.html)) |
| Ktor | `authenticate("name") { get("/x") { } }` | Close to ours (from memory) |
| Phoenix | `require_sudo_mode` | Ten minutes, then sign in again, and the wanted page is stored for GET only ([template](https://raw.githubusercontent.com/phoenixframework/phoenix/main/priv/templates/phx.gen.auth/auth.ex.eex)) |

**What THEIR users work around.**

- Tests are a solved matter elsewhere: `actingAs` in [Laravel](https://laravel.com/docs/13.x/http-tests), `sign_in` in [Devise](https://github.com/heartcombo/devise), `@WithMockUser` in [Spring](https://docs.spring.io/spring-security/reference/servlet/authorization/method-security.html).
- Changing the user model of a Django project later "can be complex" and is partly done by hand ([docs](https://docs.djangoproject.com/en/6.0/topics/auth/customizing/)). The advice is to make your own on the first day. Wisp has no user model, only `Principal`. Keep it so.
- Devise itself recommends against Devise for a first application ([README](https://github.com/heartcombo/devise)). Generated or inherited accounts are hard to follow.
- Spring with Keycloak: roles come under another name, and people write a converter and stumble over the `ROLE_` prefix ([issue](https://github.com/spring-projects/spring-security/issues/9129), [guide](https://skycloak.io/blog/keycloak-spring-boot-oauth2-complete/)). Text for roles has no compiler to help.

**Verdict.** Improve, in wisp.

- Back to the wanted page: S, no RFC. `RequireUser.redirecting` adds the path of a GET, and a function `localTarget(_:) -> String?` lets only a path of this site through. The function matters more, since people will write the parameter anyway.
- Proved recently: part of **"Sessions that end with the password"**. A guard `RequireRecentProof` with a time, and `sessions.proved(req)`.
- Signing in within tests: S to M, RFC **"A visitor for tests"**. A value that keeps cookies, sends requests to a `Kernel`, adds the CSRF token and can start signed in as a `Principal`. It must not open a way in outside of tests.
- Roles: leave. Nobody uses them, and the policies below say more.

## Policies and permissions

**What it does today.** `Policy` has a typed action and resource, and answers allow, deny or hide ([policy.finch:61](../../crates/wisp/src/auth/policy.finch#L61)). Hide becomes 404, and a stranger gets 401. `RequireAbility` does the same as middleware. Nothing notices when a handler forgets to ask.

**How its users use it.** Nobody. Folio has its own way, roost filters by owner.

**Their workarounds.**

- **Folio's doors** ([doors.finch:37](../../apps/folio/src/admission/doors.finch#L37), 107 lines, with 162 for documents). The API is never given the database. `doors.owner { req, doc in ... }` lets the caller in and hands the handler an `Owned`, whose fields are private and which can do only what an owner may ([documents.finch:122](../../apps/folio/src/admission/documents.finch#L122)). A handler that does not ask has nothing to call, so it does not compile. Strangers get 404 and those with too low a role 403 ([doors.finch:96](../../apps/folio/src/admission/doors.finch#L96)).
- A test walks `kernel.routes()` and wants the least role of each ([access_tests.finch:50](../../apps/folio/src/scenarios/access_tests.finch#L50)). It fails for a route that is not in its list.
- Roost passes the owner into each query, as in `closeRoom(code, of: me.id)` ([rooms.finch:85](../../apps/roost/src/storage/rooms.finch#L85)). Reading a room by its code is open to everybody signed in, on purpose. A forgotten filter would not be noticed.

**The same thing in the seven.**

| Framework | How it looks | Better or worse |
| --- | --- | --- |
| Django | `user.has_perm("app.change_bird")` | Four permissions made for each model. They are text, about kinds of things and not about one thing ([auth](https://docs.djangoproject.com/en/6.0/topics/auth/default/)) |
| Drupal | `$role->grantPermission('access content')` | Text again ([API](https://api.drupal.org/api/drupal/core%21modules%21user%21user.module/function/user_role_grant_permissions/11.x)). Administrators can change them on a page |
| Laravel | `Gate::authorize('update', $post)` | Must be called ([authorization](https://laravel.com/docs/13.x/authorization)) |
| Rails | nothing in the core (from memory) | See Pundit below |
| Spring Security | `@PreAuthorize("hasRole('ADMIN')")` | Rules in text, off by default, and "Unannotated methods are not secured" ([method security](https://docs.spring.io/spring-security/reference/servlet/authorization/method-security.html)) |
| Ktor | not looked up | not looked up |
| Phoenix | `list_posts(scope)` with `where: post.user_id == ^scope.user.id` | The first argument of generated functions says who asks, against broken access control ([scopes](https://phoenix.hexdocs.pm/scopes.html)). Nearest to folio, but forgetting it still compiles |

**What THEIR users work around.**

- **Forgetting to ask.** [Pundit](https://github.com/varvet/pundit) offers `after_action :verify_authorized`, which raises if nobody asked. It runs after the action, so a write has happened by then. This is the best known answer elsewhere, and folio's is better.
- **Permissions as rows, and a cache.** With Spatie's package a change by hand needs `permission:cache-reset`, and so do seeds in tests ([cache](https://spatie.be/docs/laravel-permission/v8/advanced-usage/cache), [tests](https://spatie.be/docs/laravel-permission/v8/advanced-usage/testing), [complaint](https://laracasts.com/discuss/channels/laravel/spatielaravel-permission-clearing-cache-does-not-appear-to-refresh-permissions)). Django's permissions of a loaded user are stale in the same way.
- **Text that no longer means anything.** Drupal roles kept permissions of modules long gone. Since 9.3 this is an error to notice, and since 10 an exception ([change record](https://classic.drupal.org/node/3193348)).
- **Calls from within.** Spring's rules hang on a proxy, so a method that calls another of its own class bypasses them ([proxies](https://docs.spring.io/spring-framework/reference/core/aop/proxying.html)).

**Verdict.** Add a little, in wisp. Size S to M. RFC **"Doors"**. It must solve:

- The one part of folio's doors that is not folio's: turning `(Request) -> Result<Access, Abort>` and a handler that wants an `Access` into a `Handler`. Folio wrote that shape four times ([doors.finch:38](../../apps/folio/src/admission/doors.finch#L38), 46, 52, 58). It is generic over the answer, so that it also fits a socket.
- What `Policy` gives a door: after `authorize` the handler gets the thing itself, and there is no thing without it.
- A test helper that walks the routes and fails for one that nobody has listed. `RouteInfo` has what is needed ([routes.finch:15](../../crates/wisp/src/routes.finch#L15)).
- What stays in the application: `Owned`, `Readable` and which role may do what. The value of the pattern is in private fields and in modules, which a library cannot give. Most of the RFC may be a page of guide.

Do not add permissions as text, nor a table of them.

## Mailed links

Confirming an address, choosing a new password, changing an address, inviting somebody, signing in by mail.

**What it does today.** Nothing. `SignedUrls` ([signed_urls.finch:31](../../crates/wisp/src/security/signed_urls.finch#L31)) is no substitute: such a link works as often as one likes until it ends, and nothing can withdraw it.

**How its users use it.** Folio wrote all of it: [registrar.finch:1](../../apps/folio/src/mail/registrar.finch#L1) (267 lines), `former_addresses.finch` (97), `invitations.finch` (179), `caretaker.finch` (123). Roost and the starter have no way at all to get back into an account.

**Their workarounds.** All of folio's part is one. What it had to learn is worth keeping:

- Only a hash is stored, with an end and the seal of that time: "a new password makes every older link useless" ([registrar.finch:44](../../apps/folio/src/mail/registrar.finch#L44)).
- Five links may be open at once. "Otherwise a stranger could keep somebody from ever using theirs." ([registrar.finch:80](../../apps/folio/src/mail/registrar.finch#L80)).
- The token stands after `#` and is sent in a body, so no log has it ([post.finch:28](../../apps/folio/src/mail/post.finch#L28)).
- Never issued, used, withdrawn and too old give one answer ([registrar.finch:31](../../apps/folio/src/mail/registrar.finch#L31)).
- The letter goes to the address as its owner confirmed it, not as a stranger typed it ([registrar.finch:132](../../apps/folio/src/mail/registrar.finch#L132)).
- The search for the account happens in a job, so the time of the answer tells nothing ([account_api.finch:74](../../apps/folio/src/web/account_api.finch#L74)).
- An actor makes check and change one step, so a link is used once ([registrar.finch:1](../../apps/folio/src/mail/registrar.finch#L1)).

About 60 lines of this are the ticket itself, and they were written **twice**: `issue` and `find` in [registrar.finch:245](../../apps/folio/src/mail/registrar.finch#L245), and again in [invitations.finch:86](../../apps/folio/src/mail/invitations.finch#L86) and 155, with another form of token. The rest is about addresses and clusters and belongs to folio.

**The same thing in the seven.**

| Framework | How it looks | Better or worse |
| --- | --- | --- |
| Django | `PasswordResetView` | Pages ready to use. Says nothing about unknown addresses but warns that the time of sending tells, and advises a mail queue ([auth](https://docs.djangoproject.com/en/6.0/topics/auth/default/)) |
| Drupal | not looked up | not looked up |
| Laravel | `Password::sendResetLink(...)` (from memory) | not looked up |
| Rails | `generates_token_for :password_reset, expires_in: 15.minutes do password_salt&.last(10) end` | No table: the token holds a piece of the password's salt, so it dies with the password ([API](https://api.rubyonrails.org/classes/ActiveRecord/TokenFor/ClassMethods.html)). Short and clever, but only good for things that change something the token holds |
| Spring Security | `http.oneTimeTokenLogin(...)` | Five minutes, a page with a button, kept in memory by default ([one-time tokens](https://docs.spring.io/spring-security/reference/servlet/authentication/onetimetoken.html)) |
| Ktor | not looked up | not looked up |
| Phoenix | `UserToken.build_email_token(user, "login")` | One table for sessions, links to sign in (15 minutes) and changes of address (7 days), each with a context. Only a hash is kept, and a link dies if the address changed ([template](https://raw.githubusercontent.com/phoenixframework/phoenix/main/priv/templates/phx.gen.auth/schema_token.ex.eex)). The best model to follow |

**What THEIR users work around.**

- **Mail scanners open links** and use them up ([Supabase](https://supabase.com/docs/guides/troubleshooting/otp-verification-failures-token-has-expired-or-otp_expired-errors-5ee4d0), [Auth0](https://community.auth0.com/t/enrol-in-multifactor-links-are-consumed-by-mail-scanners/204828.md)). The advice is a page that sends the token by POST, with the token after `#` ([article](https://encore.dev/articles/magic-link-authentication)). Folio does this already.
- **Addresses that look alike.** Django compared without regard to capitals and sent the letter to the typed address, so an attacker's address with a look-alike letter got the reset link of somebody else ([CVE-2019-19844](https://www.djangoproject.com/weblog/2019/dec/18/security-releases/)). Send to the stored one.
- **Mail during the request.** Devise users override a method to send through a queue ([README](https://github.com/heartcombo/devise)).

**Verdict.** Add, in wisp. Size M. RFC **"Links that work once"**. It must solve:

- A ticket with a purpose, a subject, an end, a seal and a payload. Issue, look without using, use. The purpose is an enum of the application.
- Using it once must hold with several processes. That is one conditional `DELETE` or `UPDATE` in a database, not an actor. Whether the change it allows can be in the same transaction is the hard question.
- Several open links for one subject, up to a number, and all of them ended at once.
- One answer for all failures.
- The page and the POST: scanners make GET requests, so a GET must never use a link up. Show this in the starter or a guide.
- Where it lives: beside `wisp_sessions`, which has the same database, clearing up and form of row. Letters stay with `wisp_mail` and `wisp_queue`.

## A second factor, passkeys and signing in with others

**What it does today.** Nothing of the three.

**How its users use it.** Not at all, and nobody has worked around it.

**Their workarounds.** None.

**What Finch's crypto lacks, exactly.** I read `stdlib/crypto`, `stdlib/hash` and `stdlib/asn1`.

| For | Needed | In Finch |
| --- | --- | --- |
| Codes from an app (TOTP) | HMAC-SHA-1, since that is the default and what apps expect ([RFC 6238](https://datatracker.ietf.org/doc/html/rfc6238)) | **Missing.** `hash.sha1` exists, `mac.finch` has only SHA-256 and SHA-512. By hand about ten lines |
| | Base32, random bytes, comparing in constant time | There |
| | A QR code | Missing. The browser can draw it, or a small package |
| Passkeys | Checking ECDSA on P-256 (ES256) | **Missing.** The standard's own example accepts EdDSA, ES256 and RS256 ([WebAuthn 3](https://www.w3.org/TR/webauthn-3/)). Ed25519 alone would shut most people out (guess) |
| | Reading the public key | `asn1.parseDer` can. Browsers give the key as DER through `getPublicKey()` ([MDN](https://developer.mozilla.org/en-US/docs/Web/API/AuthenticatorAttestationResponse/getPublicKey)) |
| | CBOR | Missing, and needed only to check who made the authenticator, which few sites do (my reading, not tried) |
| Signing in with others (OpenID Connect) | Checking RSA with PKCS#1 v1.5 (RS256), the default for ID tokens | **Missing** |
| | Reading a list of public keys (JWKS) | `json` and base64url are there. Turning numbers into a key needs the RSA type above |
| | HTTPS client, SHA-256 for PKCE | There |

So the missing pieces are three: `hmacSha1`, a P-256 verifying key and an RSA verifying key. Signing with either is not needed. The runtime already links `ring` and `rustls` for TLS (`crates/finch-rt/Cargo.toml`), and `ring` can check both kinds of signature (from memory). So exposing them should be small (guess). `crypto.SignatureVerifier` is a trait that both would fit.

**The same thing in the seven.**

| Framework | How it looks | Better or worse |
| --- | --- | --- |
| Django | add-on | See allauth below |
| Drupal | not looked up | not looked up |
| Laravel | Fortify: features for two factors and passkeys; `Socialite::driver('github')->user()` | Recovery codes, and a factor counts only after one right code ([Fortify](https://laravel.com/docs/13.x/fortify)). Socialite checks the state and leaves accounts to you, with a fake for tests ([Socialite](https://laravel.com/docs/13.x/socialite)) |
| Rails | add-on | not looked up |
| Spring Security | `http.webAuthn(...)`, `.oauth2Login()` | All built in. Passkeys are in memory by default ([passkeys](https://docs.spring.io/spring-security/reference/servlet/authentication/passkeys.html), [login](https://docs.spring.io/spring-security/reference/servlet/oauth2/login/core.html)) |
| Ktor | `oauth("google") { ... }` | Code flow only. A separate plugin checks ID tokens ([OAuth](https://ktor.io/docs/server-oauth.html)) |
| Phoenix | add-on | Ueberauth gives "only the initial authentication challenge"; sessions and accounts are yours ([readme](https://ueberauth.hexdocs.pm/readme.html)). A good border |

**What THEIR users work around.**

- **Joining accounts by address is where takeovers come from.** django-allauth fixed in version 65.23.0 that the text "false" was read as a confirmed address ([notes](https://docs.allauth.org/en/dev/release-notes/recent.html)), after earlier cases of providers whose addresses were not confirmed ([report](https://zeropath.com/blog/django-allauth-account-takeover-vulnerabilities)). python-social-auth had the same kind of flaw ([CVE-2025-61783](https://www.wiz.io/vulnerability-database/cve/cve-2025-61783)). An account of a provider is its issuer and subject, never its address.
- django-allauth has codes, recovery codes and passkeys, one add-on for all ([MFA](https://docs.allauth.org/en/latest/mfa/introduction.html)). Those who began with another package had to move the secrets by script ([upgrade](https://django-allauth.readthedocs.io/en/latest/mfa/django-allauth-2fa.html)).
- A code must not be accepted twice (RFC 6238), so the last accepted step has to be stored. Easy to forget when writing it by hand (guess).

**Verdict.** First Finch, size S: an RFC there, **"Checking RSA and P-256 signatures"**, with `hmacSha1` beside it. By the usual three questions this belongs in the standard library: a wrong version is dangerous, and it cannot be written well in Finch.

Then wisp, one RFC for each, since they share little code:

- **"A second factor"** (M): codes, with the last step remembered, recovery codes as links that work once, and a session that says which factors were shown. It builds on "Sessions that end with the password".
- **"Signing in with others"** (M to L): the code flow with PKCE, state and nonce, one list of keys that is fetched again. It ends in issuer, subject and claims. It says loudly that it does not join accounts by address.
- **"Passkeys"** (L), last.

Being an OAuth server is out of scope.

## KeyRing, signed and encrypted cookies and addresses, encrypted columns

**What it does today.** A `KeyRing` holds keys, newest first. The first signs and all are accepted ([keyring.finch:35](../../crates/wisp/src/security/keyring.finch#L35)). `SignedCookies`, `EncryptedCookies` and `SignedUrls` take one. Each use has its own derived key, but the three uses are fixed ([keyring.finch:43](../../crates/wisp/src/security/keyring.finch#L43)). `Csrf` does not take a ring but raw bytes ([csrf.finch:41](../../crates/wisp/src/security/csrf.finch#L41)). `SecretColumn` keeps a value out of logs and JSON and does not encrypt it.

**How its users use it.** Nobody uses `KeyRing`, the cookies or the addresses. The starter has a secret, for `Csrf` ([main.finch:29](../../crates/wisp_cli/starter/src/main.finch#L29)). Folio's cluster has another ([serving.finch:34](../../apps/folio/src/serving.finch#L34)).

**Their workarounds.**

- Folio signs its session tokens itself, so that any server can tell that one of them made it: `random + hash.hmacSha256Hex(key: self.keys[0], data: sessionData(random))` ([accounts.finch:94](../../apps/folio/src/storage/accounts.finch#L94)). It keeps a list of keys, newest first, and tries all ([accounts.finch:152](../../apps/folio/src/storage/accounts.finch#L152)). It does the same for the identities of pages ([store.finch:126](../../apps/folio/src/storage/store.finch#L126) and 135). That is a `KeyRing` written again, since the real one has no use called "session".
- `wisp_cluster` derives its key with its own `hkdfSha256` and a name ([handshake.finch:43](../../crates/wisp_cluster/src/handshake.finch#L43)). It is meant to work without the framework, so this is right.
- The starter reads `APP_SECRET` as the bytes of its text ([main.finch:30](../../crates/wisp_cli/starter/src/main.finch#L30)), so 32 letters pass as 32 random bytes. `KeyRing.parse` wants base64 and has no such trap. Without `APP_SECRET` it prints a line and makes one up, also where it matters.

**The same thing in the seven.**

| Framework | How it looks | Better or worse |
| --- | --- | --- |
| Django | `SECRET_KEY_FALLBACKS = [...]` | One key for sessions, links and signing, with older ones ([auth](https://docs.djangoproject.com/en/6.0/topics/auth/default/)) |
| Drupal | not looked up | not looked up |
| Laravel | `APP_PREVIOUS_KEYS`, `'ssn' => 'encrypted'` (the second from memory) | Older keys for all of it ([encryption](https://laravel.com/docs/13.x/encryption)) |
| Rails | `encrypts :email, deterministic: true` | Encrypted columns with a list of keys. "Rotating keys is not supported for deterministic encryption" ([guide](https://guides.rubyonrails.org/active_record_encryption.html)) |
| Spring Security | not looked up | not looked up |
| Ktor | `SessionTransportTransformerEncrypt` (from memory) | not looked up |
| Phoenix | `Phoenix.Token.sign(conn, "purpose", value)` | Any value, a purpose and an age, in one line ([docs](https://phoenix.hexdocs.pm/Phoenix.Token.html)). We lack this |

**What THEIR users work around.**

- Changing the one Rails secret ends every session ([guide](https://guides.rubyonrails.org/security.html)). Ours does not, except for `Csrf`.
- Encrypted columns: [Lockbox](https://github.com/ankane/lockbox) for Ruby has rotation for rows and files, and points to a second gem, a keyed hash in another column, for searching. Searching is the hard part, and encryption that always gives the same result is the shortcut that cannot be undone.
- **Webhooks.** Each provider signs in its own way. [Standard Webhooks](https://github.com/standard-webhooks/standard-webhooks/blob/main/spec/standard-webhooks.md) signs id, time and body with HMAC-SHA-256, and allows several signatures while a key changes. Of the seven I know of none that has it in the core (not looked up). `hash.verifyHmacSha256` is enough to build it.

**Verdict.** Improve, in wisp. Size S to M. RFC **"One set of keys"**. It must solve:

- `ring.key(for: "session")`, or better a `Signer` for a purpose, so that names of an application never meet those of wisp.
- A signed value with a purpose, an end and a type, as `Phoenix.Token` has. The text must say that it cannot be withdrawn and point to "Links that work once".
- `Csrf` with a ring, so there is one secret and it can be changed. This breaks its `new`, which is fine now.
- Reading the ring from the environment, with an error instead of a made-up key unless one says so.
- Webhooks, sending and checking, as the first user of it.

Encrypted columns: later, and not in this RFC. A codec `Sealed<T>` in `wisp_orm` with a ring would do for what is never searched (M). Never the kind that always gives the same result.

## Csrf, SameOrigin and Cors

**What it does today.** `Csrf` binds a token to the session cookie or a visitor's cookie ([csrf.finch:60](../../crates/wisp/src/security/csrf.finch#L60)) and looks in a header or a form field. `SameOrigin` compares `Origin` with `Host` for anything but GET and HEAD ([guards.finch:16](../../crates/wisp/src/traffic/guards.finch#L16)). A request without `Origin` passes. `Cors` refuses bad settings when it is made ([cors.finch:70](../../crates/wisp/src/security/cors.finch#L70)).

**How its users use it.** `Csrf`: the starter ([lib.finch:33](../../crates/wisp_cli/starter/src/lib.finch#L33)), one form. `SameOrigin`: roost twice ([lib.finch:37](../../apps/roost/src/lib.finch#L37), [lib.finch:40](../../apps/roost/src/lib.finch#L40)) and folio twice ([lib.finch:88](../../apps/folio/src/lib.finch#L88), [lib.finch:94](../../apps/folio/src/lib.finch#L94)). `Cors`: nobody.

**Their workarounds.**

- Roost puts `SameOrigin` before its socket ([lib.finch:40](../../apps/roost/src/lib.finch#L40)). It does nothing there, since a socket opens with GET. No harm follows: `websocket.accept` in Finch refuses other origins by itself (its `accept_tests.finch:317`). But nothing tells the author.
- The starter writes the hidden field by hand (`html.hidden("_csrf", req.csrfToken())` in `pages.finch`), and its test reads the token out of the page.

**The same thing in the seven.**

| Framework | How it looks | Better or worse |
| --- | --- | --- |
| Django | `{% csrf_token %}` | Token for everything, plus a check of `Referer` and a list of trusted origins |
| Drupal | not looked up | not looked up |
| Laravel | `@csrf` (from memory) | A stale one gives the well-known 419 |
| Rails | `protect_from_forgery using: :header_only` | **No token any more** in new applications: `Sec-Fetch-Site` decides, with `:header_or_legacy_token` for older browsers and `trusted_origins` ([API of the coming version](https://edgeapi.rubyonrails.org/classes/ActionController/RequestForgeryProtection/ClassMethods.html)) |
| Spring Security | on by default (from memory) | not looked up |
| Ktor | not looked up | not looked up |
| Phoenix | `protect_from_forgery` (from memory) | Token, deleted at sign-in |

**What THEIR users work around.**

- **Stale tokens.** Cached pages, the back button and a page left open break Rails forms ([AppSignal](https://www.appsignal.com/for/invalid_authenticity_token), [thread](https://discuss.rubyonrails.org/t/csrf-tokens-to-not-match-what-is-in-session-rails-4-1/72659)), and there is a gem only to rescue from that ([gem](https://rubygems.org/gems/invalid_authenticity_token_rescue)). Rails' answer was to drop the token.
- **Two lists of origins.** With [django-cors-headers](https://github.com/adamchainz/django-cors-headers) a site that may write has to be in the CORS list and in Django's list of trusted origins. The README also warns that the order of middleware matters and that allowing all origins is dangerous. Our `Cors` has the same need for the right place, and a preflight inside a group needs an OPTIONS route ([cors.finch:58](../../crates/wisp/src/security/cors.finch#L58)).

**Verdict.** Improve, in wisp. Size S to M. RFC **"Forms without tokens"**. It must solve:

- One guard that reads `Sec-Fetch-Site`, then `Origin` with its scheme, and takes a list of trusted origins. This is what `SameOrigin` should become.
- What to do when both are missing: a program (let through, as now) or an old browser. The header is also not sent over plain HTTP, apart from one's own machine.
- Whether `Csrf` is still needed then. I would keep it for one version as the choice for old browsers, and use the guard in the starter. That removes a secret, a cookie, the field and the scraping in the test.
- The same guard for sockets, or a clear statement that it does nothing on GET.

`Cors`: leave. Nobody here uses it, and it is stricter than the add-ons.

## SecurityHeaders and the content policy

**What it does today.** Safe headers without any setting ([security_headers.finch:72](../../crates/wisp/src/security/security_headers.finch#L72)). `ContentSecurityPolicy.baseline()` is the default and `strict()` allows scripts only with a nonce ([content_security_policy.finch:37](../../crates/wisp/src/security/content_security_policy.finch#L37)). `reportOnly()` tries a policy out ([content_security_policy.finch:57](../../crates/wisp/src/security/content_security_policy.finch#L57)). HSTS comes with `servedOverHttps()`.

**How its users use it.** All three programs. Roost: strict, plus pictures as `data:`, camera, microphone and screen ([lib.finch:47](../../apps/roost/src/lib.finch#L47)). Folio: the baseline ([lib.finch:49](../../apps/folio/src/lib.finch#L49)), with a stricter policy in a `<meta>` tag of its page. Starter: the default ([lib.finch:44](../../crates/wisp_cli/starter/src/lib.finch#L44)).

**Their workarounds.**

- Folio's two policies are in two places, and both hold. Its page is a fixed file, so a `<meta>` was probably the simplest place (guess).
- The starter gives `overHttps` to `Sessions` and to `Csrf` and forgets the headers, so a program made from it never sends HSTS. The switch has to be thrown in three places, and the example shows how that goes wrong.

**The same thing in the seven.**

| Framework | How it looks | Better or worse |
| --- | --- | --- |
| Django | `SECURE_HSTS_SECONDS`, `SECURE_CSP` (the second from memory) | Many settings, and a command that checks them |
| Drupal | not looked up | not looked up |
| Laravel | none in the core, as far as I know | See Spatie below |
| Rails | `config.content_security_policy { \|p\| p.default_src :self }` (from memory) | not looked up |
| Spring Security | headers on by default (from memory) | not looked up |
| Ktor | not looked up | not looked up |
| Phoenix | `put_secure_browser_headers` (from memory) | not looked up |

**What THEIR users work around.** [laravel-csp](https://github.com/spatie/laravel-csp) ships a long list of presets for outside services, a nonce, a report-only list with its own address for reports, and warns that a very long policy can be larger than a header may be. People need two things then: a policy to try, and somewhere to read what it would have stopped. We have the first and not the second. `report-uri` can be given through `allow` (my reading).

**Verdict.** Leave. Two small things without an RFC: the starter should send HSTS (a bug), and a middleware or route that takes reports and logs them through `printable` (S), once somebody asks. Do not ship presets for services, since they age.

One thing for "Checks before going live": a single value, "browsers reach us over HTTPS", which sessions, headers, `Csrf` and `HttpsRedirect` all read.

## Hosts and proxies, redirects

**What it does today.** `TrustedProxies` believes networks, a shared secret or, if one says so, everybody ([trusted_proxies.finch:41](../../crates/wisp/src/security/trusted_proxies.finch#L41), 55, 71). It is the only source of `req.clientIp()`. `TrustedHosts` and `HttpsRedirect` do what they say. `wisp.redirect(to:)` accepts any text ([response.finch:34](../../crates/wisp/src/response.finch#L34)).

**How its users use it.** Roost and folio use `TrustedProxies.networks`. Nobody uses the other two.

**Their workarounds.**

- Both programs wrote the same function `proxies(_ list:)` of five lines to read the option ([main.finch:47](../../apps/roost/src/main.finch#L47), [main.finch:94](../../apps/folio/src/main.finch#L94)). They differ: roost skips empty parts, so `10.0.0.1,` works there. In folio the empty part is refused as a bad network.
- Both write `if let proxies { x.use(proxies) } else { x }` ([lib.finch:54](../../apps/roost/src/lib.finch#L54)), because `use` takes no optional.
- Folio must be told its public address for the links in letters: "never taken from a request, whose `Host` header anybody can choose" ([post.finch:10](../../apps/folio/src/mail/post.finch#L10)).

**The same thing in the seven.**

| Framework | How it looks | Better or worse |
| --- | --- | --- |
| Django | `ALLOWED_HOSTS` | Must be set, but holds only through `get_host()` ([security](https://docs.djangoproject.com/en/6.0/topics/security/)) |
| Drupal | not looked up | not looked up |
| Laravel | `trustProxies(at: '*')` | One star, and a visitor may be able to choose the address ([write-up](https://hackmd.io/@haind03/speedtest-tracker-trust-proxies-allowlist-bypass), not checked) |
| Rails | `redirect_to` refuses other hosts | Better than ours, see above |
| Spring Security | forwarded headers are a setting | [docs](https://docs.spring.io/spring-security/reference/features/exploits/http.html) |
| Ktor | not looked up | not looked up |
| Phoenix | not looked up | not looked up |

**What THEIR users work around.**

- Spring behind a proxy sends people to `http://` during sign-in, reported for years ([issue](https://github.com/spring-projects/spring-security/issues/5535), [forum](https://forum.keycloak.org/t/springboot-application-with-keycloak-adapter-not-working-behind-an-https-proxy/15845)).
- django-axes takes the leftmost address by default when it is told to read the header ([configuration](https://django-axes.readthedocs.io/en/latest/4_configuration.html)). That is the one a visitor can write. Ours counts from the other end or by known networks.

**Verdict.** Leave the design, which is better than what I found elsewhere. Too small for an RFC: `TrustedProxies.networks(listed: String)` for an option, a `use` for an optional layer, and `localTarget` from above. All S.

## Checks before going live

**What it does today.** Settings that contradict themselves are errors when a part is made (`SecurityConfigError`). `Console` has `serve`, `routes`, `migrate` and `jobs` commands and nothing that looks at a program as a whole. `kernel.routes()` lists each route with its layers ([routes.finch:15](../../crates/wisp/src/routes.finch#L15)).

**How its users use it.** `Console`: the starter ([main.finch:11](../../crates/wisp_cli/starter/src/main.finch#L11)) and folio (`commands.finch`). `kernel.routes()`: folio's command `routes` and its access test ([access_tests.finch:50](../../apps/folio/src/scenarios/access_tests.finch#L50)).

**Their workarounds.** The access test is one: a check of the whole table that wisp could offer. Mistakes that a check would have found in our own code:

- the starter without HSTS over HTTPS;
- a secret made up at start in production;
- a secret of 32 letters;
- `SameOrigin` on a route with only GET.

**The same thing in the seven.**

| Framework | How it looks | Better or worse |
| --- | --- | --- |
| Django | `manage.py check --deploy` | 25 numbered security warnings: HSTS, a weak key, cookies, debug, hosts. Each can be silenced by number ([checks](https://docs.djangoproject.com/en/6.0/ref/checks/)) |
| Drupal | status page (from memory) | not looked up |
| Laravel, Rails, Spring Security, Ktor, Phoenix | not looked up | not looked up |

**What THEIR users work around.** Django's list only looks at settings. It cannot see that a view lacks a permission. Pundit's `verify_authorized` and folio's test fill that gap, each in its own way. I did not look up scanners such as Brakeman.

**Verdict.** Add, in `wisp_cli` with something small in `wisp`. Size M. RFC **"Checks before going live"**. It must solve:

- `console check`, which exits with an error, so that a deployment can stop.
- Where the facts come from. A `Kernel` knows the names of its layers and not their settings. A method on `Middleware` that returns findings, empty by default, would let each part speak for itself, also those of an application. This is the part to prototype.
- Checks of the route table: writes without a guard against other sites, routes without a guard for the user that are not on a list of open ones.
- One value for "over HTTPS" and one for "on my own machine", instead of the five `if`s.
- Findings as an enum with a reason to accept one, not numbers to silence.

## Records of who did what

This was on my list of things left out. No module covers it, so it is short.

**Today.** `AccessLog` writes requests. Nothing writes events such as a changed password. Folio keeps `events` for each document by hand (`note` in [documents.finch:144](../../apps/folio/src/admission/documents.finch#L144)). For accounts it sends a letter to the old address instead.

**Elsewhere.** Add-ons again: [PaperTrail and Audited](https://blog.appsignal.com/2023/04/12/audit-logging-in-ruby-and-rails.html) for Rails, [several for Laravel](https://laraveldaily.com/post/filament-activity-logs-three-packages-comparison-review), and Drupal's [Admin Audit Trail](https://classic.drupal.org/project/admin_audit_trail) on 10,547 sites, with sign-ins, password requests and changes of role.

**Verdict.** Leave rows about models to the application. Sign-ins, failures and ended sessions could be reported by `PasswordLogin` and `Sessions` to a closure (S). It belongs in "Signing in with a password" as an open question.

## Weaknesses found

From reading. None was tried.

**A. On MySQL, spelling a name differently gives fresh guesses. A bug.** `check` counts under the typed name, only trimmed and in lower case ([auth_passwords.finch:68](../../crates/wisp/src/auth/auth_passwords.finch#L68)), and looks up the account afterwards. MySQL compares text without regard to accents (`crates/wisp_orm/README.md`, line 66). If `find` compares names in the database, `admin`, `ádmin` and `àdmin` find one account but have three allowances. Each accented letter multiplies the number, so the limit hardly holds. Who is affected: applications with `PasswordLogin.throttled` on MySQL that do not limit names to plain letters before the check. Folio and roost use SQLite and are not. To fix: count by the account found as well. Until then a note in the doc comment.

**B. A sign-in can outlive a change of password.** `check` verifies the old password, then the password is changed and `signOutEverywhere` runs, then `signIn` makes the session ([sessions.finch:94](../../crates/wisp/src/auth/sessions.finch#L94)). That session stays for up to seven days. Whoever knows the old password has to send a sign-in at the moment of the change, and can keep sending them, since each success starts the count afresh. No program here that uses `Sessions` lets people change passwords, so nobody is affected today. To fix: the seal.

**C. Strangers can lock somebody out.** With `throttled(by:)` ten wrong guesses a minute for a name keep its owner out ([auth_passwords.finch:58](../../crates/wisp/src/auth/auth_passwords.finch#L58) says so). Names are often known. Roost is set up this way ([accounts_api.finch:61](../../apps/roost/src/web/accounts_api.finch#L61)). To fix: two counts.

**D. `SameOrigin` ignores the scheme** ([guards.finch:19](../../crates/wisp/src/traffic/guards.finch#L19)). A page at `http://site` may write to `https://site`. Somebody who controls the network can make such a page if the browser never saw HSTS. Small. To fix: compare the scheme when `req.isSecure()` is known, or read `Sec-Fetch-Site`.

## Gaps, in order

| | RFC | Holds | Size | Why here |
| --- | --- | --- | --- | --- |
| 1 | Signing in with a password | Two counts, count by account, new hashes, a rule for new passwords, a clock in `Throttle` | M | Weaknesses A and C, and two programs wrote parts of it |
| 2 | Sessions that end with the password | Seal, proved recently, list of sessions, asking without postponing | M | Weakness B. Needed before anybody can change a password safely |
| 3 | Links that work once | Tickets for resets, addresses, invitations, sign-in by mail | M | Largest piece written by hand, and two of three programs cannot restore an account. Needs the seal of 2 |
| 4 | One set of keys | Uses named by the application, signed values, `Csrf` with a ring, webhooks | S to M | Folio rebuilt the ring |
| 5 | Forms without tokens | `Sec-Fetch-Site`, trusted origins, `SameOrigin` and `Csrf` as one | S to M | Weakness D. Makes the starter simpler. If accepted first, `Csrf` drops out of 4 |
| 6 | Doors | Gate and handler as one, a test that walks the routes | S to M | The best idea in folio. Shows the language off |
| 7 | Checks before going live | `check`, findings from layers, one value for HTTPS | M | Would have found three mistakes in the starter |
| 8 | A visitor for tests | Cookies, CSRF, signed in as | S to M | Written three times |
| 9 | Checking RSA and P-256 signatures (Finch) | Two verifying keys, `hmacSha1` | S | Everything in 11 waits for it |
| 10 | Tokens for programs | Table, scopes as an enum, an end | M | No user yet |
| 11 | A second factor; Signing in with others; Passkeys | Three RFCs, in this order | M, L, L | No user yet. Need 2, 3 and 9 |

**Together.** 1 and 2 share `StoredLogin` and should be designed at the same time, but can be two texts. Proving again, the list of sessions and the seal are one RFC. Resets, confirmations, invitations and links to sign in are one RFC. Webhooks go with the keys.

**Too small for an RFC.** `localTarget` and the wanted page after sign-in. `TrustedProxies` from an option. `use` for an optional layer. `sweep()` at sign-in. Taking reports of a content policy.

**Simply bugs.** Weakness A. The starter without HSTS, and its `APP_SECRET` read as letters.

**Not to copy.** Permissions as text or rows. Accounts joined by address. Tokens that never end. A user model of the framework. Generated accounts that every program then owns. An OAuth server. Encryption that always gives the same result. A switch that must be remembered at each change of password.

## Not verified

- Nothing was run. The four weaknesses are conclusions from the code. A has to be shown on a MySQL server first.
- That `ring` checks RSA and P-256 signatures, and that exposing them is small, is from memory.
- That passkeys need no CBOR without attestation is my reading of the interface, not tried.
- The Rails pages on `Sec-Fetch-Site` are those of the development version. I did not confirm that 8.2 is released.
- The Laravel star for proxies rests on one write-up.
- Web pages were read through a tool that sums them up. Quotes from them should be compared with the page before they go into an RFC.
- The add-on for Django's codes other than allauth, scanners for Rails and most cells for Drupal and Ktor were not looked up. Cells marked "from memory" were not checked.
- Finch moved on while I read. Its standard library was last looked at in 925013a7, a little after 2704fca6.
- Counts of lines "by hand" are rounded.
