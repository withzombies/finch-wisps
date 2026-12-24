# RFC 0007: The visitor's language

**Status:** Accepted on 24 December 2026 and **implemented**, except step 2, which [RFC 0013](0013-routes-and-links.md) made needless. See [What was built](#what-was-built), which differs from the proposal in some names. Step 5 is now an RFC of its own, [0020](0020-localization.md), since the standard library should have a proper localization library. *Today* means `90d5b11` (December 2026). Code marked `ignore` shows the proposal. Most of it was compiled and run against a changed copy of `wisp`, see [What was checked](#what-was-checked).

## Summary

No application here is translated yet. So this proposes little to build now, and a direction for the rest:

1. **Now: a `Problem` carries its limits as data, and each sentence has a code of its own.** Clients see this JSON. A code that is split later breaks them.
2. **Now, because it is useful without any translation: `req.url(for:)`.** A handler cannot make the address of a route today.
3. **With the first site in two languages: `Routes.each`.** It registers the routes once for each language, as `/en/birds` and `/de/voegel`, and `Kernel.new` refuses a table that does not fit together. It works with any texts, also with ones chosen by hand.
4. **With the first translated texts: a trait with one function for each sentence.** A missing translation does not compile.
5. **Not yet:** plurals, names of months and money as a library.

```finch,ignore
let languages = wisp.Languages<Words>.of("en", English()).and("de", German())

let routes = wisp.Routes.new()
    .get("/", languages.redirect(to: "home"))
    .each(languages) { site, words in
        site.get("/") { req in home(req, words) }.named("home")
            .get(words.birdsPath()) { req in birds(req, words) }.named("birds")
    }
```

**Nothing is global.** The words reach a handler as an argument, because the closure that registers it has them.

## Motivation

### A code does not say which sentence

A client that translates finds the text by `code`. These came out of `wisp_input`:

| Code | Message | Missing |
| --- | --- | --- |
| `length` | must have at most 3 characters | the 3 |
| `length` | must have 2 to 3 characters | the 2 and the 3 |
| `length` | must have at most 1 entries | that it is about entries |
| `range` | must be from 1 to 5 | both numbers |
| `range` | must be at most 5 | the 5 |

`type` stands for at least seven sentences. The numbers are only in the English text ([rules.finch:23](../../wisp_input/src/rules.finch), [item.finch:159](../../wisp_input/src/item.finch)). `check`, `matching` and `Abort.field` take any sentence, and give them all the code `invalid` or `format`. Roost's "is taken" is therefore `invalid` ([accounts_api.finch:85](../../../apps/roost/src/web/accounts_api.finch)), and folio's is `taken` ([errors.finch:21](../../../apps/folio/src/admission/errors.finch)).

The same sentences are written three times: in `wisp_input`, in [abort.finch:102](../src/abort.finch) and in [`wisp_orm`](../../wisp_orm/src/input.finch).

### Languages in the address go wrong silently

Two groups by hand look right:

```finch
let routes = wisp.Routes.new()
    .group("/de") { r in r.get("/birds") { _ in wisp.text("Vögel") }.named("birds") }
    .group("/en") { r in r.get("/birds") { _ in wisp.text("Birds") }.named("birds") }
    .get("/{user}/settings") { req in wisp.text("settings of " + (req.param("user") ?? "")) }
```

| Request | Answer |
| --- | --- |
| `/de/birds` | Vögel |
| `/de/settings` | **settings of de**. The router tries the word first and then the parameter ([signpost.finch:81](../src/signpost.finch)) |
| `kernel.url(for: "birds")` | `/de/birds`, always. The first of the name wins |

With `/{language}` as a group instead, `/login/birds` answers in the language `login`. And if a page is forgotten in one language, a visitor finds out.

**A handler has no way to make an address.** `url` belongs to the kernel ([kernel.finch:66](../src/kernel.finch)), and the kernel is made from the routes. So addresses are written as text, and a language switch cannot be written at all.

### Texts

`wisp` speaks English only, and its error page says `lang="en"` ([abort.finch:231](../src/abort.finch)). Folio's letters show what a naive translation would meet: `f"{who} invites you to {may} {what} in Folio."`, with "read and comment on" in a variable ([post.finch:68](../../../apps/folio/src/mail/post.finch)). No other language can fill these gaps one by one.

## Guide-level explanation

### Problems

```json
{"field":"bird","code":"length.most","message":"must have at most 100 characters","least":null,"most":100}
```

A client has `length.most` in its texts and puts in the 100. If it does not know a code, it can take the part before the dot, or show `message`, which stays English.

A rule of your own gives a code with each sentence, wherever it says one:

```finch,ignore
f.check("to", to > from, wisp_input.Problem.of("before-start", "must be after the first day"), with: ["from"])
return .err(wisp.Abort.field("name", wisp_input.Problem.of("taken", "is taken")))
```

Folio has the second line already, as a function of its own called `about` ([entries.finch:31](../../../apps/folio/src/admission/entries.finch)).

### A site in several languages

`each` calls its closure once for each language. The example above gives these routes:

```text
GET /   GET /en   GET /en/birds   GET /de   GET /de/voegel
```

**`Kernel.new` refuses three mistakes, so the program does not start:**

```text
invalid HTTP route /{user}/settings, conflicts with /en
invalid HTTP route /{page}, conflicts with /de/{page}
invalid HTTP route /en/birds, conflicts with a language that lacks it
```

A page that exists in one language only, such as a German imprint, is registered outside `each`, as `/de/impressum`.

**The words can be anything.** Without a trait, `Languages<String>.of("en", "en").and("de", "de")` hands on the tag, and the page chooses its text by hand.

### Addresses

```finch,ignore
req.url(for: "bird", with: ["id": "7"])?                       // /de/voegel/7 on a German page
req.url(for: "bird", with: ["id": "7"], in: english)?          // /en/birds/7
req.inEachLanguage(keepingQuery: true)                         // on /de/voegel?q=wren:
                                                               //   en /en/birds?q=wren, de /de/voegel?q=wren
```

The last one is the language switch. It is a row of ordinary links, needs no cookie and no `POST`, and leads to the same page. The same list makes the links for search engines, with `html.alternate(language.tag, origin + path)` for each. `origin` is configured and never read from `Host`, which anybody can choose. `req.url` fails with a 500 if no route has the name. The compiler does not find that, but the first test of the page does.

### An address without a language

`languages.redirect(to: "home")` at `/` sends a visitor to their language. It works for any named route and keeps parameters and query, so `/b/{id}` can be the short address of a bird:

```text
GET /b/7?x=1    Accept-Language: de
302 Location: /de/voegel/7?x=1    Cache-Control: no-store    Vary: Accept-Language, Cookie
```

A page that has no language in its address, such as an account page, uses `answer`. It adds `Vary` and `Content-Language`, so nobody can forget them:

```finch,ignore
.get("/account") { req in languages.answer(req, account: person.language) { words in account(req, words) } }
```

### Texts

```finch
trait Texts: Send {
    func birdsPath() -> String
    func day(_ date: datetime.CivilDate) -> String
    func seen(_ birds: Int) -> String
}

struct German {}

impl Texts for German {
    func birdsPath() -> String { "/voegel" }
    func day(_ date: datetime.CivilDate) -> String { f"{date.day}. {months.split(separator: " ")[date.month - 1]} {date.year}" }
    func seen(_ birds: Int) -> String { if birds == 1 { "1 Vogel" } else { f"{birds} Vögel" } }
}
```

Without `seen`, the compiler says ``missing required method `seen(_:)` in `impl Texts for German` ``. A date and a number are sentences like any other. A function may also answer with `html.Html`, so a link can stand where the language wants it. `any Texts & Send` is the type `Words` above. `de-AT` can be the same struct with another value, `German(region: "AT")`.

## Reference-level explanation

### Step 1: problems

```finch,ignore
pub enum Limit: Encode, Decode, Equatable, Debug { case whole(Int)  case real(Float64) }    // a bare number in JSON

pub struct Problem { pub let code: String  pub let message: String  pub let least: Limit? = nil  pub let most: Limit? = nil }
pub struct FieldError { /* field, code, message, least, most */ }
```

| Now | Then |
| --- | --- |
| `length` | `length` with both limits, `length.most` |
| `length` of a list | `entries.most` |
| `range` | `range` with both limits, `range.least`, `range.most` |
| `type` | `type.text`, `type.whole`, `type.number`, `type.flag`, `type.list`, `type.object`. `type` alone when it is not known what was expected |
| `required`, `repeated`, `unknown`, `choice`, `date`, `email`, `address` | The same |
| `format`, `invalid` | Gone. The caller gives a `Problem`. "Cannot be set in a new record" of `wisp_orm` becomes `fixed` |

- "Is out of range", said of a number that is not finite, becomes `type.number`.
- These sentences are functions in `problem.finch`, and `wisp` and `wisp_orm` use them. `blaming` in [input.finch:72](../../wisp_orm/src/input.finch) takes a `Problem`, or the limits would be lost there.
- A new limit or a new code for a new rule breaks nobody. **Splitting a code does**, so this comes first. [RFC 0006](0006-forms.md) adds `refused(_:_:code:)`, which should take a `Problem` too.

### Which language

The order is fixed: **the address, the account, the cookie `language`, `Accept-Language`, the first of the program.** The address is first, so that a link shows everybody the same page. The account is an argument, since only the program can look it up. A wish that the program does not have is passed over.

A wish is shortened from its end, as [RFC 4647](https://www.rfc-editor.org/rfc/rfc4647.txt) says: `de-AT`, then `de`. A bare `pt` also finds `pt-BR`. This does not know that `zh-TW` is written in `zh-Hant`. The table for that has 7,868 entries (222 KB of JSON). A program with both Chinese scripts names `zh-TW` itself.

Weights are read by the function that `Compress` uses ([header_lists.finch:30](../src/delivery/header_lists.finch)), which moves into the core.

### Path, host or nowhere

| | Costs | Good for |
| --- | --- | --- |
| **Path**, `/de/birds` | Each route once for each language. No `/{name}` beside it | **The default advice for public pages** |
| **Host**, `de.example.org`, `example.de` | Certificates and names. Cookies do not cross: `__Host-` cookies ([csrf.finch:57](../src/security/csrf.finch)) and sessions belong to one host, so people sign in again | Separate businesses in each country |
| **Nowhere** | `Vary` on each page, so shared caches keep few copies. Search engines [see one language](https://developers.google.com/search/docs/specialty/international/managing-multi-regional-sites) | Pages behind a sign-in |

`wisp` gets the path and `answer`. Hosts need no part of their own: the closure of `each` is an ordinary function of `(Routes, Words)`, so a program can make one kernel for each host with it. Choosing the kernel by host is a few lines there.

**The tag stands in the path in lower case**, `/pt-br/birds`. `/PT-BR/birds` is a 404, as with every other word. `hreflang` and `lang` have the usual form, `pt-BR`.

**The first language without a prefix** is possible, with `languages.withoutPrefixForTheFirst()`. It is for a site that has addresses already, since they stay as they are. A new site should give every language its prefix. Without one, no route in `each` may begin with a parameter, and `/` cannot send anybody to their language.

### How `each` fits `Routes`

- It runs the closure with the prefix of each language, and notes for each route its language and its position. It works inside `group` as well: `/shop/de/voegel`.
- **`Kernel.new` compares the languages by position.** Method, name and the names of the parameters must agree. The words of the paths may differ.
- **A parameter may not stand where a language does**, in any route with the same beginning. Otherwise `/de/settings` belongs to the user `de`, or that user's page is never found.
- `HttpError.invalidRoute` holds two patterns and no reason. `Kernel.new` should answer with an error of `wisp` that says what to do.

**Translated segments cost nothing extra**, since the path is a text like the others: `words.birdsPath()`. Whether they are worth it is up to the site. They read well in search results, and every later change of a word breaks links. My advice is to translate the few pages that people search for. A name that itself depends on the language, `/de/voegel/zaunkoenig`, stays in the program: it knows the bird, and gives `with:` for each language.

### What a request knows

```finch,ignore
impl Request {
    pub func language() -> Language?          // that of the address, or nil
    pub func url(for name: String, with params: [String: String] = [:]) -> Result<String, Abort>
    pub func url(for name: String, with params: [String: String] = [:], in language: Language) -> Result<String, Abort>
    pub func inEachLanguage(keepingQuery: Bool = false) -> [(Language, String)]
}
```

The kernel puts a list of its routes into each request, as it does with the `Trail`. The list is one shared value and is not copied. The kernel also reads the language from the address **before** any middleware and before routing. So a 404 below `/de` still knows that it is German, and `AccessLog` can say so.

Letters are sent without a request. They use `kernel.url(for:with:in:)`, which gets the language as well.

### The rest of the framework

| | |
| --- | --- |
| Redirects | **Never away from an address that names a language**, whatever the browser prefers. Else a link shows two people different pages, and nobody can read the other language. 302 and `no-store`, never 301 |
| `POST` | An address without a language has no route for it, so it is a 404 or 405. A redirect would turn it into a `GET` and lose the form. Forms take their action from `req.url` |
| Caches, `ETag` | A path with a language needs no `Vary`. `ETag` is made from the body, so it needs no change |
| Session and CSRF cookies | `Path=/`, so they serve all languages. Do not narrow them with `Sessions.under("/de")` |
| Sign-in | `RequireUser.redirecting(to:)` has one fixed path ([auth.finch:79](../src/auth/auth.finch)). It should take the name of a route |
| Metrics | **One series for a page, not one for each language**: `/{language}/birds`, with the words of the first language. The access log has the path |
| `StaticFiles` | Stands outside `each`. Pages must name files from the root, `/public/app.css` |
| `html.page` | Loses its default `"en"` ([page.finch:4](../../html/src/page.finch)), so that no German page claims to be English. It also takes `isRightToLeft` for `dir`, which `Language` has |
| Search engines | `html.alternate` for each language, the page itself included, [with whole addresses](https://developers.google.com/search/docs/specialty/international/localized-versions). `x-default` is the address that redirects. The canonical address of a page is its own, never that of another language |

### `wisp`'s own texts

- **Problems:** a trait `Sentences` in `wisp_input` has a function for each code above. `refused.errors(in: words)` uses it. A code it does not know keeps its message, and a rule of your own takes the words as an argument: `f.text("postcode", postcode(words))`. If `trait Texts: wisp_input.Sentences`, the compiler asks for these too. In JSON, `message` stays English.
- **Error pages:** the kernel takes a function `(Request, Abort) -> html` that draws them. Most sites want that for their looks anyway. The reasons `wisp` gives itself, such as "request body is empty", are for programmers and stay English.
- **`html.Form`** has no words today. RFC 0006 brings one heading, which is an argument.

### Letters and jobs

A job has no request, so its language is data. For somebody with an account, read the account when the letter is sent. For a stranger, such as somebody invited, put the tag into the job. `languages.words(for: tag)` gives the first language if the tag is gone by then.

### Plurals, dates, numbers, money

| | In Finch today | Size of the Unicode data (CLDR 49.1) | Proposal |
| --- | --- | --- | --- |
| Plurals | Nothing | 225 languages share 39 sets of rules. The conditions are 2,000 bytes | **Standard library**, later |
| Dates | English names, no patterns ([month.finch](../../../../finch-lang/stdlib/datetime/month.finch)) | 20 KB of JSON for German alone, 88 MB unpacked for all | A pattern with names passed in belongs in the standard library. The names do not |
| Numbers | Commas, in threes | 7 KB for German | `fmt` could take the separator |
| Money | `bignum.BigDecimal`, no currencies | 64 KB for the German names | Nothing |

By the [three questions](README.md): a command line program wants plurals too, and Unicode fixes the right answer. A package could do it, but the table is small and seldom changes. The data for dates and money is another matter. ICU's is a file of 13 MB, zipped, and would be in every program. In a browser, `Intl` has all of it.

Until then, a language writes its own rule, once. English and German need one `if`. For Russian it was six lines, and gave 1 птица, 2 птицы, 5 птиц, 21 птица.

**Enough for a first version** is steps 1 to 4 of the plan, with dates and plurals written by hand in the two or three languages of that site.

## Drawbacks

- **Translators work in Finch files.** They cannot see their mistakes without the compiler, and Weblate or Poedit cannot open the files.
- A new sentence stops the build until every language has it. `func seen(_ n: Int) -> String { English().seen(n) }` is the way out, and is easy to search for.
- A closure in `each` that captures the words exists once for each language. Five languages and 100 pages are 500 routes. The check compares each with each, once, when the program starts.
- `req.url` finds a wrong name only when it runs.

## Rationale and alternatives

- **Do nothing.** Right for everything but step 1, until a site needs it.
- **Catalogues, such as PO files.** Translators and their tools expect them, they show the original beside the translation, and a translation can be replaced without a build. The price is keys or sentences as text, a tool that collects them, and gaps without types. For a site with two languages and a developer who speaks both, the trait is better. For twelve languages and hired translators, a catalogue is. **The trait does not decide against them:** a tool can write `impl Texts for German` from a catalogue, as Paraglide does. The handlers would not change. Build that when a translator asks.
- **`/{language}` as a parameter.** One route instead of several. It takes every word for a language, cannot translate segments, and has to be read again in each handler.
- **A language in `req.local`, or in the task.** Whoever forgets the layer gets English without a word.

## Prior art

| System | What it does | What it teaches |
| --- | --- | --- |
| **Django**, routes | [`i18n_patterns`](https://docs.djangoproject.com/en/6.0/topics/i18n/translation/) at the root only. It warns of patterns "that might collide" with a prefix. `set_language` translates the last address, and [quietly does not](https://code.djangoproject.com/ticket/37086) if cookie and prefix differ. The first such ticket is [nine years old](https://code.djangoproject.com/ticket/28567) | A warning can be a check. Make the switch from the matched route, never by reading an address again |
| **Django**, texts | gettext. "Don't try to implement your own singular-or-plural logic" | Right for a program in many languages. A rule for one known language is no guess |
| **Rails** | [`scope "(:locale)"` and `default_url_options`](https://guides.rubyonrails.org/i18n.html). `I18n.locale` "can leak into subsequent requests served by the same thread". A missing text is shown as "Translation missing" unless a setting raises | Nothing global. A missing text must not be a setting |
| **route_translator** | [Translated segments](https://github.com/enriclluelles/route_translator), hosts too. With an optional scope the language [falls out of the addresses](https://github.com/enriclluelles/route_translator/issues/208), closed as "not planned" | A language that may be missing in the address makes two of every rule |
| **Laravel** | Nothing for routes. A missing text [shows its key](https://laravel.com/docs/12.x/localization). People add [laravel-localization](https://github.com/mcamara/laravel-localization): with `route:cache` its routes were 404, and a form sent to an address without a language turns into a `GET` | Routes made when the program starts need no second cache. Never redirect a `POST` |
| **Phoenix** | [`path_prefixes`](https://phoenix.hexdocs.pm/Phoenix.VerifiedRoutes.html) puts the language before each `~p`, which the compiler checks. It reads it from the process. [Routex](https://routex.hexdocs.pm/readme.html) adds translated segments and the other languages of a page. [Gettext](https://gettext.hexdocs.pm/Gettext.html) falls back to the original | Checked addresses are better than ours. A new process has no language, and says nothing |
| **Drupal** | An ordered list of ways to choose, set by the site. If the browser comes before the address, ["you may get different language negotiated for the same path"](https://classic.drupal.org/node/2430335). `t()` marks how each gap is escaped *(from memory)* | The order is fixed here, with the address first |
| **Spring** | [`LocaleChangeInterceptor`](https://docs.spring.io/spring-framework/reference/web/webmvc/mvc-servlet/localeresolver.html) changes the language by a parameter such as `?siteLanguage=nl`. `MessageSource` takes the language as an argument, and [a missing text is an exception](https://docs.spring.io/spring-framework/docs/current/javadoc-api/org/springframework/context/support/AbstractMessageSource.html) | The argument is right. A `GET` that changes a setting is not |
| **Ktor** | [`call.i18n(key)`](https://api.ktor.io/ktor-server-i18n/io.ktor.i18n/index.html) by `Accept-Language`. No routes found | |
| **next-intl** | [`always`, `as-needed` or `never`](https://next-intl.dev/docs/routing/configuration), hosts, translated paths. Its links for search engines trust `x-forwarded-host` | The same three choices. Our origin is configured |
| **ICU MessageFormat** | [Whole sentences inside `plural` and `select`](https://unicode-org.github.io/icu/userguide/format_parse/messages/). Apostrophes quote, and the rules for that had to change | A small language in strings needs rules of its own. Finch has `match` |
| **Fluent** | [A simple English text may be a complex one elsewhere](https://projectfluent.org/), and the original does not know | The trait gives the same: each language has its own code |
| **Paraglide, typesafe-i18n** | [Typed functions made from files](https://paraglidejs.com/). typesafe-i18n [reports a forgotten translation](https://github.com/ivanhofer/typesafe-i18n) as an error | Functions for the program, files for translators. The way out if we need it |
| **Elm** | [Travelm-Agency](https://github.com/minibill/travelm-agency) makes functions from JSON or Fluent | The clients of folio and roost could use the same files |

## Verification

- Each code has one sentence, with other words for other limits only. A test goes through all rules, and through `wisp` and `wisp_orm`.
- For random tables with `each`: every address that `req.url` makes leads back to the same route, language and parameters.
- For random paths below `/de`, no route outside `each` answers with `de` as a parameter.
- `inEachLanguage` on each of its own results gives the same list, as search engines demand.
- No reply at an address with a language has a `Location` in another one.

## Plan

1. **Limits and codes** in `wisp_input`, and `Problem` in `check`, `matching` and `Abort.field`. **S. Now.**
2. **`req.url(for:with:)`.** **S. Now.** The starter then stops writing `/sightings` as text. *If [RFC 0013](0013-routes-and-links.md) is accepted, as recommended, this step is not built:* its `Path` makes the links, and the words of each language hold the paths.
3. **`Languages`, `Routes.each`, `redirect`, `req.language`, `inEachLanguage`**, the checks, `html.alternate`, `lang` and `dir`, and names for the sign-in page. **M.** Lands alone and needs no translated texts.
4. **`answer`, `Sentences` and the function for error pages.** **S.** With the first translated site.
5. *Standard library:* plurals, then patterns for dates. When a site has a language whose rule nobody here can write.

**Should anything after step 2 be built now?** By need, no: nobody would use it, and its faults would stay hidden. The one good reason is that this workspace is also a showpiece, and step 3 shows Finch well. If it is built for that, the starter or a third demo has to use it in two languages.

## Unresolved questions

1. **Limits and one code for each sentence, now?** Recommended: yes.
2. **Do codes have a dot, as in `length.most`?** Recommended: yes. A client can treat a family alike.
3. **Does step 3 wait for a site that needs it?** Recommended: yes, unless you want it as a showpiece.
4. **Is every language in the path the advice for new sites?** Recommended: yes. The first one without a prefix is for sites that have addresses already.
5. **Is a trait enough, without catalogues?** Recommended: yes, until a translator who does not write Finch asks.
6. **Do metrics count a page once for all languages?** Recommended: yes.

## Future possibilities

A tool that writes the trait's implementations from Fluent or PO files. Choosing a kernel by host, if a second program needs it. `static let` would let a language keep its names of months in its type.

## What was checked

- **Run on `90d5b11`:** both tables in *Motivation* and `/login/birds`.
- **Run as a prototype**, in a copy of `wisp`: `Languages` with a trait and with plain tags, `each` with three languages, the three refusals and `each` below `/shop`, `req.url`, `inEachLanguage`, `redirect`, `answer`, `req.language`, and the metrics. All 381 tests of `wisp` in the copy still pass.
- **Run alone:** `Limit` and `FieldError` to JSON and back, a `Sentences` with three functions, the German and the Russian texts, and the error for a missing one.
- **Only simplified:** the prototype ignores weights in `Accept-Language`, `answer` leaves errors without `Vary`, and the refusals use `HttpError`.
- **Not tried:** all of step 1 inside the three packages, `Limit` in `wisp_orm`, `html.alternate`, `dir`, pages for errors, the sign-in by name, one kernel for each host, jobs, texts as `html.Html`, and what `each` costs with hundreds of routes.
- **Measured:** the files of CLDR 49.1 as published for npm, and the data of ICU 79.1.
- **Read:** the linked pages, mostly through summaries. Travelm-Agency only as search results. That translators would dislike Finch files is a guess.

## What was built

| Proposed | Built |
| --- | --- |
| Codes and limits | As proposed. Also `length.least`, and `length.bytes` for "is too long", whose limit is in bytes. `Problem.length(atMost:)` and others make them, so the packages share their sentences |
| `f.check(…, code:)`, `matching(…, message)`, `Abort.field(…, code:)`, `sent.refused(…, code:)` | Each takes a `Problem`, `Problem.of("taken", "is taken")` |
| `Sentences` | One function may serve several codes: `range(from:to:)` has optional bounds. `other` translates codes of your own and of other packages |
| Step 2, `req.url(for:)` | Not built. The words hold `Path`s: `words.bird().link(7)` |
| `languages.redirect(to: "home")` | `languages.redirect(req) { words in words.home().link() }`. The compiler checks it, and a page with a parameter needs nothing special |
| `languages.answer(req) { words in … }` | `{ req, words in … }`. That `req` knows the language that was chosen, so `req.language()` is right in every page. An error has `Vary` as well |
| The kernel puts a list of all routes into each request | Each route has the patterns of its translations, and a request gets them with its parameters. So `inEachLanguage` is empty in a layer outside the routes and on a page for errors |
| The sign-in by the name of a route | Nothing new. A guard added inside `each` has the words: `RequireUser.new().redirecting(to: words.signIn().link())` |
| A function for error pages in the kernel | `errorPage` of RFC 0013. `req.language()` is known there, also where no page is |
| `kernel.url(for:with:in:)` for letters | `languages.words(for: tag).bird().link(7)` |
| Refusals | A `RouteError` with a reason: `/{user}/settings takes the language en for a value`, `/en/b has no page in the language de`, `de has no pages`, `/en differs from /de in more than its words`, `/en/en has two languages`, `d/e is no language` |

`{path...}` needed no rule. Each language owns what is below it, as a group does, so a rest outside does not answer there.

`crates/wisp/tests/two_languages.finch` is a site in English and German with a form, a page for members, error pages and links for search engines. It uses only what is public. No real application is translated yet, so expect faults there.

- **Tests:** 150 random tables. Each address from `inEachLanguage` leads to the same page and value in the other language and names the same addresses. The test fails if parameters may stand where a language does.
- **Cost:** 100 pages in five languages take 20 ms when the program starts, and 9 ms as groups by hand. 400 pages take 0.23 s. A request takes 4.7 µs and not 3.5, since the language is read from its address.
- **Not built:** choosing a kernel by host, and the language in the access log, which has the path.
