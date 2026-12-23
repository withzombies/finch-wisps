# RFC 0003: Reading and checking input

**Status:** Implemented in December 2026, except step 4, which waits for the standard library. The [README of `wisp_input`](../../wisp_input/README.md) describes how it is. *Today* means `4ab1e50`, before it.

These things came out otherwise than proposed:

- **`wisp_orm` depends on `wisp_input`** and answers with the same errors. So `orAbort` works for both, although `wisp` and `wisp_orm` do not know each other. `wisp.FieldError` is the type of `wisp_input`.
- **`check` takes `with:`**, the other fields it looks at. Otherwise a stand-in in one field could put a wrong message on another.
- **`readForm` answers with two results in one another**, since a body can also be no form at all.
- Modules cannot be renamed when they are imported, so it is `wisp_input.length` and not `input.length`. The rule for web addresses is called `webAddress`.

## Summary

Today a handler decodes JSON into a struct, which reports one problem at a time and only about types. Forms are a dictionary of strings, checked by hand. This proposes one way to read both. It checks each field while reading it, and reports **every** problem at once:

```finch,ignore
let entry = req.read { f in
    NewSighting(
        bird: f.text("bird", input.length(from: 1, to: 100)),
        count: f.int("count", from: 1, to: 10_000),
        place: f.optional("place") { f.text("place", input.length(from: 1, to: 100)) }
    )
}?
```

The rules are plain functions, in a new crate `wisp_input`. The standard library should do one thing: say where in the JSON an error was.

## Motivation

**A wrong type is reported under a wrong name.** This is a bug in `wisp` today. For `{"name":"a","age":"x",…}` it answers:

```text
422  fields: [FieldError(field: "Int", message: "has the wrong type")]
```

There is no field `Int`. `JsonError.invalidValue` holds the expected type, as Finch's guide says, and `abort.finch:98` takes it for the name of the field. The standard library does not say which field it was, so `wisp` cannot either. This is [issue 14](../../../finch-issues/README.md).

**Only the first problem is reported.** `{}` for a struct with three fields gives "name is required". Whoever fills in the form learns of the next one after sending it again.

**Checks are written by hand, and the checked value is not the saved one.** The starter of `wisp new` shows it. `problems` trims the text to check it, and `store` has to trim it once more. If that is forgotten, `"  Wren "` is saved. The limit of 100 stands there and in the migration.

**Rules on a finished struct come too late.** `wisp_orm.Input` says "Rules such as a greatest length are yours, on the finished record".

## Guide-level explanation

### One form

```finch,ignore
.post("/sightings") { req in
    let read = req.readForm { f in
        NewSighting(bird: f.text("bird", input.length(from: 1, to: 100)), place: f.text("place", input.length(from: 1, to: 100)))
    }
    match read {
        case let .ok(entry) => { … }
        case let .err(refused) => { return list(db, req, html.Form.new(values: refused.values, errors: refused.errors), status: 422) }
    }
}
```

`refused` holds what was entered and what was wrong, by name, which is what `html.Form` takes. Use `req.read` for JSON. It answers with an `Abort`, so `?` turns it into a 422 with all fields.

The struct needs neither `Decode` nor anything else. It can be a tuple or a row of `wisp_orm`. A name stands once, beside its rule.

### Rules

A rule takes a value and answers with the value to use, or with what is wrong:

```finch,ignore
typealias Rule<T> = (T) -> Result<T, input.Problem>

func postcode(_ text: String) -> Result<String, input.Problem> {
    let tidy = text.trimmed().uppercased()
    return if isPostcode(tidy) { .ok(tidy) } else { .err(input.Problem.of("postcode", "is not a postcode")) }
}

f.text("postcode", postcode)
```

What a rule answers is what you get. So trimming is part of the rule, and the value that was checked is the value that is saved.

There are few built in: `length`, `email`, `address` (http or https), `matching`, `oneOf` and `both`. `length` trims, and counts characters as people see them.

### Rules between fields

```finch,ignore
let stay = req.read { f in
    let stay = Stay(from: f.date("from"), to: f.date("to"))
    f.check("to", stay.to > stay.from, "must be after the first day")
    return stay
}?
```

### Is this name taken?

Do not ask the database first. Somebody can take the name between the question and the insert. Let the insert tell you:

```finch,ignore
let isNew = account.insertUnlessTaken(db, conflict: Account.byName()).orAbort()?
if !isNew { return .err(wisp.Abort.field("name", "is taken")) }
```

`insertUnlessTaken` exists. Only `Abort.field` is new.

### Rows

`wisp_orm.Input` takes the same rules, and reports all problems too:

```finch,ignore
let changes = wisp_orm.Input<Bird>.read(req.text()?)
    .take(Bird.name(), input.length(from: 1, to: 100))
    .take(Bird.weight())
    .changes().orAbort()?
```

## Reference-level explanation

### How all problems are found

The closure always runs to its end. A field that is missing or wrong is noted, and `f.text` answers `""`, `f.int` answers its lower bound, and so on. After the closure, `read` looks at what was noted. If there is anything, it throws the value away and answers with the problems. **So a value made of stand-ins never gets out.**

The closure must therefore only build the value. It runs even if the input is wrong, so nothing in it may write or send. It cannot use `?` to leave early either, because it returns a `T` and not a `Result`.

- A type without a natural stand-in needs one: `f.value("role", standIn: Role.viewer) { text in Role.named(text) }`.
- For an optional field, `f.optional(name)` answers nil if the field was not sent. In a form, an empty text counts as not sent.
- `f.check` notes a problem only if there is none yet for that field. Otherwise a stand-in would cause a second, senseless message.
- **A field that was sent and not read is a problem**, as in `json.decode` and `wisp_orm.Input`. `_csrf` and `_method` are not. `ignoringUnknownKeys: true` allows others.
- Fields that repeat: `f.list("tags", atMost: 20) { item in item.text(…) }`. The bound is required.
- An object inside another: `f.object("address") { a in Address(city: a.text("city", …)) }`. The problem is then named `address.city`.
- A form sends only text, so `f.int` reads `"12"`. In JSON the text `"12"` is no number, and is refused.

### What a client gets

`FieldError` gets a `code`, so that a program need not compare sentences, and so that messages can be translated later:

```json
{"error":{"status":422,"reason":"validation failed","fields":[
  {"field":"bird","code":"length","message":"needs 1 to 100 characters"},
  {"field":"address.zip","code":"type","message":"must be a whole number"}]}}
```

The message never repeats what was sent.

### Where the code goes

| | |
| --- | --- |
| `wisp_input` | `Fields`, `Problem` and the rules. Depends on nothing, so a command line program can use it |
| `wisp` | `req.read`, `req.readForm`, `Abort.field`, `FieldError.code`. It depends on `wisp_input` |
| `wisp_orm` | `take(column, rule)`. A rule is a plain function, so it does not need `wisp_input` |

`req.json<T>()` stays, for programs that talk to each other and send whole structs. **It has to stop naming the type as the field.** Until the standard library gives the path, it answers "a value has the wrong type, an `Int` was expected" without a field. (Since 2026-12-23 it does, and `req.json` names the field.)

### What the standard library should do

`JsonError` should say where: `path()` answering `["address", "zip"]`. That serves everybody who decodes JSON. The rest should not go there. Which rules there are and how they are worded is taste, and changes more often than a language should.

It would also help if a range told its bounds. `f.int("age", 13...150)` would read better than `from:` and `to:`, but nothing public answers with the bounds of a `ClosedRange`.

## Drawbacks

- Names are strings, and stand in the page too. A misspelt one shows at the first try, since the field is then missing and the other one unknown.
- `wisp` gets its first dependency. Until now it has none.
- A closure that must have no effects is a rule that the compiler does not check.
- There are two ways to read JSON. The guide has to say when to use which: `json` for programs, `read` for people.

## Rationale and alternatives

- **Do nothing**, except for the wrong name. Every application writes `problems` for itself.
- **Check a finished struct**, as in `func check(_ c: Checks)` with `c.field("name", self.name, …)`. Every name stands twice, a missing field hides all other problems, and a rule cannot trim, because the struct is finished.
- **Types that check themselves**, such as `struct Email` with its own `Decode`. This is good, works today and stays possible: `f.value("email", …)` reads one. But decoding ends at the first problem, and a type for each length is too much.
- **Rules written at the field**, as with Rust's `derive` or Java's annotations. It reads best. Finch has neither, and a library cannot add them.
- **Return a `Result` for each field and combine them.** Safe without stand-ins, but Finch would need a function for each number of fields, and structs would be built by position.

## Prior art

| System | What it does | What it teaches |
| --- | --- | --- |
| **Django** | A form has [`errors` for all fields](https://docs.djangoproject.com/en/5.2/ref/forms/api/#using-forms-to-validate-data), and [`cleaned_data`](https://docs.djangoproject.com/en/5.2/ref/forms/api/#accessing-clean-data) with the tidied values | A rule that may change the value. There you can read the old one by mistake, and here there is only one |
| **Vapor** | [Rules by name and type](https://docs.vapor.codes/basics/validation/), then decoding as a second step | Whoever forgets the first line checks nothing. Here reading and checking are one step |
| **Ecto** (Elixir) | [Checks run before the database, constraints in it](https://ecto.hexdocs.pm/Ecto.Changeset.html#module-validations-and-constraints). The check for uniqueness is called `unsafe_validate_unique` | Only an index knows whether a name is taken. We leave out the unsafe one |
| **Rails** | [`params.expect`](https://api.rubyonrails.org/v8.1/classes/ActionController/StrongParameters.html) lists the fields that may be sent | Fields must be named. `wisp_orm.Input` does that already |
| **Laravel** | `'name' => 'required\|max:100'` *(from memory)* | Short, but a mistake in the text shows only when it runs |

## Verification

- For each kind of field: missing, null, wrong type, out of bounds, right. In JSON and in a form.
- Several wrong fields give one problem each, in the order in which they were read.
- With random input, `read` never answers `.ok` if anything was noted. That is the promise that stand-ins depend on.
- The starter is rewritten with it and gets shorter, or the design is wrong.
- `req.json` with a wrong type names no field, or the right one.

## Plan

1. Stop `req.json` from naming the type as the field. *Done.*
2. `wisp_input`, `req.read` and `req.readForm`, and the starter. *Done.*
3. Rules and all problems in `wisp_orm.Input`. *Done.*
4. *Standard library:* `path()`. Then `req.json` names the field.

## Unresolved questions

1. **Stand-ins, or a `Result` for each field?** Recommended: stand-ins. It is the only form in Finch that reads like the struct it builds and still finds everything.
2. **Is a field that nobody asked for an error in forms too?** Recommended: yes. It finds misspelt names.
3. **May `wisp` depend on `wisp_input`?** Recommended: yes. Otherwise `req.read` cannot exist, and everybody passes the body by hand.

## Future possibilities

- Messages in other languages, by `code`.
- A description of the fields, taken from the same closure, for OpenAPI or for `maxlength` in the page.

## What was checked

- **Run:** the wrong name and the single problem, on the current code. A prototype of `Fields` with `text`, `int` and `value`: it compiles, builds a struct in this form, tidies the text, and reports four problems at once, one of them a field that was not asked for.
- **Read:** the linked pages, some only as search results.
- **Not tried:** `f.object`, `f.list`, `f.optional` and `f.date`.
