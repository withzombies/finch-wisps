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
    print(html.page(title: "Birds", head: [html.stylesheet("/app.css")], body: list).render())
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

`html.Form` remembers what someone entered and what was wrong with it. Each field gets a label, and an error is tied to its field for screen readers. A password is never filled in again.

```finch,ignore
let form = html.Form.new(values: entered, errors: ["email": "is not an address"])
form.post("/people", [
    html.hidden("_csrf", req.csrfToken()),
    form.field("email", label: "Email", kind: "email"),
    html.button("Save")
])
```

`form.send("DELETE", ...)` adds the `_method` field that `wisp.MethodOverride` reads.
