# RFC 0006: Forms that lose nothing

**Status:** Accepted on 24 December 2026 and **implemented**, see [What was built](#what-was-built). *Today* means `90d5b11` (December 2026). Code marked `ignore` shows the proposal. It was compiled and run against changed copies of the packages, see [What was checked](#what-was-checked).

## Summary

`html.Form` draws a form again after a mistake. It loses things on the way: errors that no field shows, all but the last of several ticked boxes, and the whole page if a name turns out to be taken. This proposes three small changes:

- **`html.Form` has a name, and `post` begins with a list of everything that was wrong.** An error cannot stay hidden, because nobody has to remember to draw it.
- **`form.field` takes the input itself** as a value, `as: html.input().kind("email")`. So every attribute works, and `area`, `choice` and `tick` go away.
- **`req.sentForm()?` answers with the form as it was sent.** It can be read, and still be refused after that.

```finch,ignore
let sent = req.sentForm()?
let entered = match sent.read(account) {
    case let .ok(entered) => entered
    case let .err(refused) => { return again(refused) }
}
if !entered.insertUnlessTaken(db, conflict: Account.byName()).orAbort()? { return again(sent.refused("name", "is taken", code: "taken")) }
```

## Motivation

All of these were run on `90d5b11`. The [comparison](../../../docs/comparison/pages.md) found them by reading.

| What | What came out |
| --- | --- |
| `form.field("email", label: "Email").attr("autocomplete", "email")` | `<div class="field" autocomplete="email">`. The attribute is on the wrong element |
| An error about `tags.0`, and no field of that name | The page has no trace of it |
| `tick("rare", …)` with the value `"false"` | `checked`. A form for editing a saved row ticks every box ([form.finch:61](../../html/src/form.finch)) |
| `choice` with nothing chosen | No option is `selected`, so a browser takes the first one, and nobody chose it |
| `tag=a&tag=b` in a refused form | `"tag": "b"` ([lib.finch:95](../../wisp_input/src/lib.finch)) |
| `f"{refused!r}"` | `"password": "hunter2"`. A log line would have it |
| `Abort.field("name", "is taken")` in a browser | A page with "422 validation failed". It does not say what, and what was typed is gone |

The last one is what the README of `wisp_input` advises. The starter does not meet it, since nobody can take a sighting.

**Two forms on a page have the same ids**, because each is `field-<name>` ([form.finch:81](../../html/src/form.finch)). A label then points into the other form.

**Both apps wrote this module again** in Elm. Folio's account page has several forms. It calls one field `address-password` by hand ([Account.elm:227](../../../apps/folio/client/src/Page/Account.elm)), and keeps the errors of the forms apart with `fieldsOf`, `wrong` and `outcome` (from `:264`). Its place for other errors is empty as soon as one field shows its own ([Field.elm:76](../../../apps/folio/client/src/Field.elm)), so a second error can vanish there as well. Roost blames the password for an error of the whole form ([accounts_api.finch:94](../../../apps/roost/src/web/accounts_api.finch)).

## Guide-level explanation

### A form and its page

```finch,ignore
func signUpForm(_ req: wisp.Request) -> html.Form {
    html.Form.new("sign-up").carrying("_csrf", req.csrfToken()).filling("news", true)
}

form.post("/accounts", [
    form.field("name", label: "Name", as: html.input().attr("autocomplete", "username"), hint: "You sign in with this."),
    form.field("password", label: "Password", as: html.input().kind("password").attr("autocomplete", "new-password")),
    form.field("news", label: "Send me news", as: html.input().kind("checkbox")),
    html.button("Sign up")
])
```

- **The name** begins every id. Two forms of a page need two names.
- **`carrying`** is only for as long as there is `Csrf`. **If [RFC 0015](0015-keys-and-forms.md) comes first, as recommended, it is not built**, and `carrying("_csrf", …)` is left out of every example here. It adds a hidden field to every `post`. `html` does not know what it is for. It is left out if the form goes to another site.
- **`filling`** says what a field shows before anybody typed. It takes text, whole numbers, `Bool`, `[String]` and optional ones of these.
- **`as:`** is any `input`, `select` or `textarea`. Without it, it is a text field. The form sets `id`, `name`, `value`, `checked` and `selected`, and leaves the rest alone.

### It comes back

`again` in the summary is `page(signUpForm(req).refused(values: refused.values, errors: refused.errors()))`. After `insertUnlessTaken` answered no, the prototype sent this, with the status 422 (shortened, with line breaks added):

```html
<form method="post" action="/accounts"><input type="hidden" name="_csrf" value="…">
<div class="problems" role="alert" aria-labelledby="sign-up-problems" tabindex="-1" autofocus>
  <strong id="sign-up-problems">There is a problem</strong><ul><li><a href="#sign-up-name">Name is taken</a></li></ul></div>
<div class="field"><label for="sign-up-name">Name</label>
  <input autocomplete="username" value="wren" id="sign-up-name" name="name" aria-describedby="sign-up-name-hint sign-up-name-error" aria-invalid="true">
  <p id="sign-up-name-hint" class="hint">You sign in with this.</p><p id="sign-up-name-error" class="error">Name is taken</p></div>
<div class="field"><label for="sign-up-password">Password</label><input type="password" autocomplete="new-password" id="sign-up-password" name="password"></div>
<div class="field"><input type="checkbox" id="sign-up-news" name="news"><label for="sign-up-news">Send me news</label></div>
```

The box for news began ticked and the visitor had cleared it, so it stays clear. The password is empty.

**The whole form can be wrong.** `sent.refused("This name and password do not belong together")` has no field. In a closure that reads, `f.check("", a == b, "The two numbers differ", with: ["a", "b"])` does the same, and does so today. The empty name stands for the whole form, and the message is then a sentence of its own.

### Choices

```finch,ignore
let places = html.options([("bath", "Bath"), ("york", "York")], prompt: "Choose a place")
form.field("place", label: "Place", as: html.select(places))
form.radios("size", label: "Size", [("s", "Small"), ("m", "Medium")], hint: "Roughly")
form.boxes("seasons", label: "Seasons", [("spring", "Spring"), ("autumn", "Autumn")])      // read with f.list
```

`prompt` has no default. It sends an empty text, which `f.value` calls "is required" and `f.optional` takes for nil. `radios` and `boxes` are a `fieldset` with a `legend`.

### Editing a saved row

```finch,ignore
func birdForm(_ req: wisp.Request, _ saved: Bird) -> html.Form {
    html.Form.new("bird").carrying("_csrf", req.csrfToken())
        .filling("name", saved.name).filling("rare", saved.rare).filling("seasons", saved.seasons)
}
```

If it is refused, `birdForm(req, saved).refused(…)` shows only what was sent. **What was sent replaces the saved values as a whole and never one by one.** A cleared box is not sent, and must not be ticked again from the row.

### The starter, before and after

```finch
form.post("/sightings", [
    html.hidden("_csrf", req.csrfToken()),
    form.field("bird", label: "Bird"), form.field("place", label: "Place"), html.button("Add")
])
let sighting = match req.readForm(entered)? {
    case let .ok(sighting) => sighting
    case let .err(refused) => { return list(db, req, html.Form.new(values: refused.values, errors: refused.errors()), status: 422) }
}
```

```finch,ignore
func sightingForm(_ req: wisp.Request) -> html.Form { html.Form.new("sighting").carrying("_csrf", req.csrfToken()) }

form.post("/sightings", [form.field("bird", label: "Bird"), form.field("place", label: "Place"), html.button("Add")])
let sighting = match (req.sentForm()?).read(entered) {
    case let .ok(sighting) => sighting
    case let .err(refused) => { return list(db, sightingForm(req).refused(values: refused.values, errors: refused.errors())) }
}
```

`list` no longer needs the request or a status, since `form.isRefused()` tells it. The file has 46 lines and had 45. So this is not shorter. It gains the list of problems, and a token that stands in one place.

**The two apps** draw in Elm, so nothing changes there. If the server drew folio's account page, `html.Form.new("email")` and `html.Form.new("password")` could both have a field called `password`, and the three functions that keep them apart would go. Roost's wrong login would be `Abort.status(422, "This name and password do not belong together")`, which works today.

## Reference-level explanation

### `html`

```finch,ignore
pub trait Entry { func entered() -> [String] }        // String, Int, Bool, [String], and T? of these

impl Form {
    pub static func new(_ name: String) -> Form
    pub func filling<V: Entry>(_ field: String, _ value: V) -> Form
    pub func carrying(_ name: String, _ value: String) -> Form
    pub func refused(values: [String: [String]], errors: [(String, String)]) -> Form
    pub func isRefused() -> Bool
    pub func post<C: Content>(_ action: String, _ content: C, problems title: String = "There is a problem") -> Html    // and `send`
    pub func field(_ name: String, label words: String, as control: Html, hint: String = "") -> Html                   // and without `as`
    pub func radios(_ name: String, label words: String, _ options: [(String, String)], hint: String = "") -> Html      // and `boxes`
}
pub func options(_ choices: [(String, String)], prompt: String) -> Html
```

**The list has every error, always.** `post` gets the finished fields as a value, so it can look for the element `<form>-<field>-error` in them. If it is there, the line has the same words and links to the field. If not, the line is the name and the message, without a link. The search only decides about the link, never about whether an error is shown. Markup from `raw` cannot be searched, so its errors have no link.

- `tags.0` belongs to the field `tags`. A group is linked to its first box.
- A message stands after its label, "Name is taken", in both places. [Problem](../../wisp_input/src/problem.finch) already says that a message follows the name.
- **What was typed into a password field is never written back.** The form looks at the `type` of the input that it is given, in upper or lower case, and drops a `value` from the page as well. The same goes for `file`. A field that the page draws as text is filled, whatever its name.
- A box is ticked for `on`, `true` and `1`, the texts that `f.flag` takes for yes.
- An action is on another site if it begins with `//`, or has a `:` before the first `/`, `?` or `#`. Backslashes count as slashes, and spaces and line breaks as nothing, as in a browser. A full address of the own site gets no token either. That is a 403 at the first try, and not a leak.
- `aria-invalid` stands on the input, on each box of a group, and on the `radiogroup`. Hint and error are both in `aria-describedby`, after anything the page put there. `autofocus` puts the reader on the list without a script.

### `wisp_input`

```finch,ignore
impl SentForm {
    pub func read<T>(ignoringUnknownKeys: Bool = false, _ build: (Fields) -> T) -> Result<T, RefusedForm>
    pub func refused(_ field: String, _ message: String, code: String = "invalid") -> RefusedForm
    pub func refused(_ message: String, code: String = "invalid") -> RefusedForm
}
```

`RefusedForm.values` becomes `[String: [String]]`, and `errors()` becomes pairs in the order of reading. `SentForm` replaces the function `readForm`. **The `Debug` of `SentForm`, `RefusedForm` and `html.Form` prints the names of fields and not what was typed.** `FieldError` about the whole form prints its message alone.

### `wisp`

`req.sentForm() -> Result<wisp_input.SentForm, Abort>` replaces `req.readForm`. It fails with 400 or 415, as now. Two results in one another are gone. A field that nobody reads was a 422 of its own, because "the page has no place to show it". Now it has one, so this special case goes.

**The error page lists the fields** of an `Abort`, escaped, below its reason. A server fault lists none. That is for requests without a form of ours.

### The message after a redirect stays separate

"Saved" is no part of a form. The form is a value in one reply, and nothing of it is kept. The message has to survive a redirect, so it needs the session, a store that reads and deletes in one step, and an answer to what a second tab sees. The comparison plans it as `sessions.leave` and a `take`, in `wisp.auth`. The page draws it with `html.p(message).role("status")`.

### What stays in the application

The page's title, which should say that something is wrong. The look, by the classes `field`, `hint`, `error` and `problems`. Any other markup, made with `html` alone. `required` and `maxlength`, since a rule is a closure and cannot be asked. And one line that turns `RefusedForm` into `refused(values:errors:)`, because neither package knows the other.

**The standard library needs nothing.** It has `encoding.decodeFormQuery`. By the [three questions](README.md), the rest is only for pages, is partly taste, and is possible here.

## Drawbacks

- Everything that uses `html.Form` or `readForm` changes: the starter, two READMEs and a few tests.
- The names of fields still stand twice, in the reader and in the page. A wrong one shows in the list at the first try. A wrong name in `filling` shows nothing.
- A label that is a question gives "What did you see? is required". Such a page has to word its label otherwise.
- `as: html.input().kind("email")` is longer than `kind: "email"`, and `form.finch` grows from 84 to 246 lines in the prototype.

## Rationale and alternatives

- **Do nothing.** Errors that nobody sees are the worst kind, since the visitor sends the same thing again.
- **`form.problems()`, to be put in by the page.** The comparison sketched that. Whoever forgets it is back at the start. Django's templates and Spring leave it to the page as well.
- **A closure for attributes**, `{ box in box.attr(…) }`. It works. But a value can be named and shared, needs no second overload for each kind of field, and lets one `field` draw all of them.
- **`field` answers with a `Field`** that has `.hint` and `.attr`. It reads best, but a list of content is `[Html]`, so each would need `.html()` at its end.
- **`html` depends on `wisp_input`**, so that `refused(refused)` is enough. That saves one line in each program, and `html` would depend on something.
- **Redirect and keep the input in the session**, as Laravel does. Passwords then have to be kept out by hand, and a second tab gets the wrong form.
- **Turn the database's error into an error of the field**, as Phoenix does. `insertUnlessTaken` already says which index it was asked about, without reading names of constraints.

## Prior art

| System | What it does | What it teaches |
| --- | --- | --- |
| **Django** | [`add_error`](https://docs.djangoproject.com/en/6.0/ref/forms/api/) works "from outside the form altogether", and `None` is the whole form. Errors of hidden fields join those of the form. `prefix` tells forms apart. `aria-describedby` came only with 5.2 | `sent.refused` is the same idea. Initial values are "not used as fallback values", which is our rule for a refused form |
| **Django**, secrets | [`render_value`](https://docs.djangoproject.com/en/6.0/ref/forms/widgets/) can fill a password in again, and is off. The token [must not go to other sites](https://docs.djangoproject.com/en/6.0/howto/csrf/), "since that would cause the CSRF token to be leaked" | We leave the switch out. The second is a rule for people, and `carrying` can check it |
| **crispy-forms** | A field that the layout forgets [is not drawn](https://django-crispy-forms.readthedocs.io/en/latest/form_helper.html), unless `render_unmentioned_fields` is set | The list must not depend on what is drawn |
| **Rails** | [A hidden field](https://guides.rubyonrails.org/form_helpers.html) before each box, so that a cleared one is sent. The token by itself, off with `authenticity_token: false`. Wrong fields get a [`div` around them](https://discuss.rubyonrails.org/t/errors-on-a-form-field-helper-change-the-layout/75144) | We need no hidden field, since `flag` reads a missing one as no. People turn the `div` off because it breaks layouts, so an error must not change the elements around an input |
| **simple_form**, **widget-tweaks** | [`hint:` and `input_html:`](https://github.com/heartcombo/simple_form) in one call. [Attributes in the template](https://github.com/jazzband/django-widget-tweaks), "not in python-level form definitions" | The two things that our `field` lacks. They belong where the field is drawn |
| **Phoenix** | [`to_form`](https://phoenix-live-view.hexdocs.pm/Phoenix.Component.html) gives a form its id, and `form` adds the token and `_method`. [`core_components`](https://github.com/phoenixframework/phoenix/blob/main/installer/templates/phx_web/components/core_components.ex.eex) is copied into each project. Its `input` has no radio buttons, hint, `aria-invalid` or `aria-describedby` | A copy can be changed freely, but every project has to repair it alone. Ours stays in the package, and a program can still write its own |
| **Laravel** | Input goes [through the session](https://laravel.com/docs/12.x/requests), `except('password')` by hand. `old('member', $user->member)` [ticks a cleared box again](https://laracasts.com/discuss/channels/laravel/handling-unchecked-checkbox-with-old) | One value at a time cannot tell "cleared" from "never asked". Replace all of them |
| **Drupal** | [`setErrorByName`](https://api.drupal.org/api/drupal/core!lib!Drupal!Core!Form!FormState.php/function/FormState::setErrorByName/11.x) also covers everything inside a field. Errors beside fields were [taken out of the default](https://classic.drupal.org/project/drupal/issues/2578561) shortly before 8.0, as unfinished. A link from the list "would not function" for a field in a closed `details` | The list must say enough without its links |
| **Spring, Thymeleaf** | [`#fields.globalErrors()`](https://www.thymeleaf.org/doc/tutorials/3.1/thymeleafspring.html), and a hidden `_features` for boxes. Ids of a group need `#ids.next` and `#ids.prev` for their labels | Errors of the whole form are a kind of their own. Whoever makes the input should make its label too |
| **W3C, GOV.UK** | [A list before the form, with links and labels](https://www.w3.org/WAI/tutorials/forms/notifications/). [The same words as beside the field, focus on the list, a link to the first box](https://design-system.service.gov.uk/components/error-summary/). A `fieldset` [may be a `radiogroup`](https://www.w3.org/TR/html-aria/) | Followed, except that our list is inside the `form`. So `post` still answers with one element |

## Verification

- For random errors and random fields, each message is in the list. That is the promise.
- No text typed into a password field is in the page or in any `Debug`, also with `type="PassWord"`.
- A refused form shows exactly what was sent, whatever it was filled with.
- Forms called `email` and `password` with the same fields have no id in common, and the token is in no form for `https://x`, `//x`, `/\x` or a `/`, a tab and `/x`.
- Chrome and WebKit tell a screen reader the label, the hint and the error.

## Plan

1. **The error page lists the fields**, and `tick` leaves a box with `"false"` alone. Both are bugs and break nobody.
2. **`SentForm`**, several values, `Debug` without values, and `req.sentForm`. `html.Form.new` takes the lists and pairs from then on. *After it, "is taken" keeps the page.*
3. **`Form.new(name)`, `field(as:hint:)`, `filling`, `refused`** and the list in `post`. The starter and the READMEs move along.
4. `radios`, `boxes` and `options`, and by itself `carrying`, unless RFC 0015 made it unnecessary.

## Unresolved questions

1. **Does `post` put in the list by itself?** Recommended: yes. It is the only way that nobody can forget it.
2. **Should `sentForm` replace `readForm`?** Recommended: yes. Two ways to read a form would be one too many.
3. **Is a field that nobody reads shown in the list, instead of ending the request?** Recommended: yes. A programmer sees it just as soon, and there is one case less.
4. **Does the label stand before each message?** Recommended: yes, as in folio. Add another word for questions only when a program needs it.
5. **Should the list take the focus?** Recommended: yes, as GOV.UK does, but with `autofocus` instead of a script.

## Future possibilities

Repeated groups such as `people.0.name`, and `form.get` for a search, when a program needs them. `f.secret("password", rule)`, which answers with a `mem.Secret` and keeps the value out of `RefusedForm` altogether. Once a default can be a struct or an enum, one `field` can take the place of two. Messages in the visitor's language are an RFC of their own.

## What was checked

- **Run on `90d5b11`:** every line of the table in *Motivation*, and `f.check` with an empty name.
- **Run as a prototype**, in copies of `html`, `wisp_input` and `wisp`: everything in the two lists of signatures. `insertUnlessTaken` on SQLite with the page above. Passwords, files, cleared boxes, `tags.0`, hidden and unknown fields, and the actions for other sites. 379 tests of `wisp`, without the two for `readForm`, 30 of `wisp_input` after changing one, 31 of `html`, one rewritten and two new, and the 4 of the starter unchanged.
- **Run in Chrome 159, headless:** the page above. The focus is on the list, its link leads into the field, and the field's description is "You sign in with this. Name is taken".
- **Not tried:** other browsers and real screen readers. Whether one reads the list twice, for `role="alert"` and for the focus, is open. `carrying` was not run against the real `Csrf` with an address of another site, only its output was looked at.
- **Read:** the linked pages, through summaries. The thread on Rails only as a search result. The row on widget-tweaks was taken from the comparison.

## What was built

Everything above without `carrying`, since `Csrf` went away with RFC 0015. A test draws 400 random forms with random errors and finds each message in the list. The page of the starter was refused by its running server and looked at in Chrome, Firefox and WebKit, all without a window: the focus is on the list, its link leads into the field, and the field is named as invalid. Still not tried with a real screen reader.
