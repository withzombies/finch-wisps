# html

Pages as typed values, without template files. It depends on nothing, and `wisp` takes its result with `wisp.html(page.render())`.

```finch
import html

func card(_ name: String, seen: Int) -> html.Html {
    html.article([
        html.h2(name),
        html.p([html.text("Seen "), html.strong(seen), html.text(" times")]),
        html.a("Read more").href("/birds/" + name)
    ]).classes("card").classes("rare", when: seen < 3)
}

func main() {
    let birds = [("Wren", 12), ("Kite", 1)]
    let list = html.main(birds.map { bird in card(bird.0, seen: bird.1) })
    print(html.page(title: "Birds", language: "en", head: [html.stylesheet("/app.css")], body: list).render())
}
```

- **A component is a function.** Its parameters are checked where it is used, and there is nothing to register.
- **Each element is a function** that takes text, a number, one part of a page, several, or an optional one. `html.element("my-element", ...)` makes any other.
- **Attributes follow** as methods: `.id`, `.classes`, `.href`, `.aria("label", ...)`, `.flag("disabled", isBusy)`, or `.attr(name, value)`. Setting one again replaces it.

## What it keeps out

- All text and every attribute value is escaped. `html.raw` is the only exception.
- An address that could run a script, such as `javascript:`, becomes `about:invalid`.
- `on...` attributes and `srcdoc` are left out, and so is a name with characters that do not belong in one.
- A `script` or `style` element holds only what came from `raw`. Pass data to a script with `html.json(id:_:)`, and keep the script itself in a file with `html.script(_:)`.

It does not check CSS in a `style` attribute.

## Forms

`html.Form` has a name, what is in its fields, and what was wrong. A refused form comes back with everything that was typed.

```finch,ignore
func signUpForm() -> html.Form { html.Form.new("sign-up").filling("news", true) }

func signUpPage(_ form: html.Form) -> html.Html {
    form.post("/accounts", [
        form.field("name", label: "Name", as: html.input().attr("autocomplete", "username"), hint: "You sign in with this."),
        form.field("password", label: "Password", as: html.input().kind("password").attr("autocomplete", "new-password")),
        form.field("place", label: "Place", as: html.select(html.options([("bath", "Bath"), ("york", "York")], prompt: "Choose a place"))),
        form.boxes("seasons", label: "Seasons", [("spring", "Spring"), ("autumn", "Autumn")]),
        form.field("news", label: "Send me news", as: html.input().kind("checkbox")),
        html.button("Sign up")
    ])
}

// After a mistake, with the status 422:
signUpPage(signUpForm().refused(values: refused.values, errors: refused.errors()))
```

- **`post` begins with a list of everything that was wrong**, with links to the fields. An error of a field that the page does not draw stands there too, so none can stay hidden. An error of the field `""` is about the whole form.
- **A refused form shows only what was sent**, never what it was filled with. A box that was cleared stays clear.
- **What was typed as a password is never filled in again**, and what was typed is in no `Debug` text.
- `as:` takes any `input`, `select` or `textarea`, with every attribute you like. The form sets the id, the name and the value.
- Two forms on a page need two names, since every id begins with it.
- A message stands after its label, "Name is taken". So a label should be a name and not a question.
- For the look there are the classes `field`, `hint`, `error` and `problems`.

`form.send("DELETE", ...)` adds the `_method` field that `wisp.MethodOverride` reads.
