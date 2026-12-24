# wisp_input

Reads what somebody sent and checks each field while reading it. Every problem is reported at once. It works with JSON and with forms, with or without the `wisp` framework.

```finch
import wisp_input

struct Sighting: Debug {
    let bird: String
    let count: Int
    let place: String?
}

func sighting(_ f: wisp_input.Fields) -> Sighting {
    let name = wisp_input.length(from: 1, to: 100)
    return Sighting(
        bird: f.text("bird", name),
        count: f.int("count", from: 1, to: 10_000),
        place: f.optional("place") { f.text("place", name) }
    )
}

func main() {
    // bird is required, count must be from 1 to 10000, cuont is not a known field
    match wisp_input.readJson(#"{"count": 0, "cuont": 3}"#, sighting) {
        case let .ok(found) => print(f"{found!r}")
        case let .err(refused) => print(f"{refused}")
    }
}
```

The struct needs neither `Decode` nor anything else, and can be a row of `wisp_orm`. A name stands once, beside its rule.

## The closure only builds the value

It always runs to its end. If a field is wrong or was not sent, that is noted, and something harmless stands in for it, such as an empty text. If anything was noted, the value is thrown away, so one with stand-ins in it never gets out.

**So never save, send or log anything in the closure.** It runs for wrong input too, and the compiler does not check this.

## In a handler

```finch,ignore
.post("/api/sightings") { req in
    let found = req.read(sighting)?                         // or a 422 with every problem
    return wisp.json(found.insert(db).orAbort()?, status: 201)
}

.post("/sightings") { req in
    let sent = req.sentForm()?
    let found = match sent.read(sighting) {
        case let .ok(found) => found
        case let .err(refused) => { return again(refused) }
    }
    // What only the program can find out sends the form back as well, with all that was typed.
    let saved = found.insert(db).unlessTaken([Sighting.byRing().taken()]).orAbort()?
    if case let .err(refused) = saved { return again(sent.refused(by: refused)) }
    return wisp.redirect(to: "/sightings")
}
```

`again` draws the page with `form.refused(values: refused.values, errors: refused.errors())` of `html.Form` and the status 422. `sent.refused("ring", problem)` names a field that the program itself found wrong, and `sent.refused(problem)` without a field is about the whole form, as when a name and a password do not belong together. `sent.noting("photo", problem)` adds something that is known to be wrong before the form is read, and `read` then reports it with the rest.

A client gets a code for programs and a message for people. Neither repeats what was sent:

```json
{"error":{"status":422,"reason":"validation failed","fields":[
  {"field":"bird","code":"length.most","message":"must have at most 100 characters","least":null,"most":100},
  {"field":"address.zip","code":"type.whole","message":"must be a whole number","least":null,"most":null}]}}
```

## Other languages

**Each sentence has a code of its own, and its bounds go along as numbers**, so a client can write `length.most` in its own words and put in the 100. If it does not know a code, it can take the part before the dot, or show `message`, which is always English. A rule of yours needs a code for each of its sentences too.

| Code | |
| --- | --- |
| `required`, `repeated`, `unknown`, `choice`, `date`, `email`, `address` | |
| `length`, `length.least`, `length.most` | In characters. The first has both bounds |
| `length.bytes` | Too long in bytes. The message does not say how long, since a number of bytes tells people nothing |
| `entries.most` | Of a list |
| `range`, `range.least`, `range.most` | |
| `type.text`, `type.whole`, `type.number`, `type.flag`, `type.list`, `type.object` | `type` alone if nobody knows what was expected |

On the server, implement `Sentences`, which has a function for each of them, and ask for `refused.errors(in: words)`. A language that lacks one does not compile. `other` is for codes of your own. [A site in two languages](../wisp/tests/two_languages.finch) shows the whole of it.

Use `req.json<T>()` where programs send each other whole structs. It stops at the first problem.

## Fields

| | Reads |
| --- | --- |
| `text(name)`, `text(name, rule)` | Text |
| `int(name, from:, to:)`, `number(name, from:, to:)` | A number. Either bound can be left out |
| `flag(name)` | Yes or no |
| `date(name)` | A day, `2026-12-31` |
| `value(name, standIn:) { text in … }` | Anything else that is written as text. Nil from the closure means that it is none. `orSay:` gives another problem than "is not one of the choices" |
| `optional(name) { … }` | Nil if the field was not sent, is null, or is empty in a form |
| `list(name, atMost:) { item in item.text(…) }` | A list. An item can be read as all of these |
| `object(name) { a in … }` | Fields inside a field. Problems are named `address.city` |
| `check(name, isRight, problem, with:)` | Nothing. It is a rule about several fields |

- A field that was sent and not read is a problem, so a misspelt name is noticed. `ignoringUnknownKeys: true` passes over those.
- **In a form everything is text.** `int` reads `"12"` there, while in JSON the text `"12"` is no number. A box that is not ticked is not sent, so `flag` takes that for no. A list is one name sent several times. A field of an object is called `address.city`.
- `check` needs `with:` for every other field that it looks at: `f.check("to", to > from, wisp_input.Problem.of("before-start", "must be after the first day"), with: ["from"])`. If one of them is wrong already, it says nothing. Without `with:`, a stand-in could be compared and the wrong field blamed.

## Rules

A rule takes a value and answers with the one to use, or with what is wrong. What it answers is what gets saved, so tidying up is part of the rule:

```finch,ignore
func postcode(_ text: String) -> Result<String, wisp_input.Problem> {
    let tidy = text.trimmed().uppercased()
    return if isPostcode(tidy) { .ok(tidy) } else { .err(wisp_input.Problem.of("postcode", "is not a postcode")) }
}

f.text("postcode", postcode)
```

These are there already: `length` (which trims, and counts characters as people do), `email`, `webAddress` (http or https), `matching` (a regular expression for the whole text), `oneOf` and `both`.

**Do not ask the database whether a name is taken.** Somebody can take it between the question and the insert. Let the insert tell you:

```finch,ignore
let isNew = account.insertUnlessTaken(db, conflict: Account.byName()).orAbort()?
if !isNew { return .err(wisp.Abort.field("name", "is taken")) }
```
