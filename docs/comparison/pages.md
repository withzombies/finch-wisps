# Input, forms and pages compared with seven frameworks

24 December 2026. Wisps commit `90d5b11`. Finch was read at `925013a7`, whose `fmt`, `datetime` and `fs` are the same as at `2704fca6`. Everything here was read, and nothing was built or run. Finch code marked *sketch* was not compiled.

The seven are Django, Drupal, Laravel, Rails, Spring Boot, Ktor and Phoenix. *From memory* marks what no page fetched today confirms.

**Who uses these parts**

| User | Reads input with | Makes pages with |
| --- | --- | --- |
| starter | `readForm`, once | `html` and `html.Form` |
| folio | `req.read` 14 times, `req.json` 3 times | Elm. `html` for letters and for one export |
| roost | `req.read` 3 times | Elm |

So **`html.Form` and `readForm` have one real user, the starter with two text fields**. The two apps show what a form needs, because each wrote its own in Elm. They do not show how `html.Form` feels.

## Rules of `wisp_input`

**What it does today.** A rule is a function from a value to the value to keep, or to a `Problem` ([rules.finch](../../crates/wisp_input/src/rules.finch)). There are `length`, `email`, `webAddress`, `matching`, `oneOf` and `both`. `length` trims first and counts characters as people do.

**How its users use it.** Outside tests and doc comments:

| Rule | Uses |
| --- | --- |
| `length` | 1, in the starter (`sighting.finch:46`) |
| `email`, `webAddress`, `matching`, `oneOf`, `both` | 0 |
| Rules written by the app | 5: `folio/src/admission/entries.finch:11` and `:16`, `roost/src/web/accounts_api.finch:31` and `:42`, `roost/src/web/words.finch:8` |

**Their workarounds.** Both apps wrote a rule for new passwords, because `length` trims and spaces count in a password. Roost:

```finch
password: f.text("password") { text in
    if text.utf8.count > 1024 { return .err(wisp_input.Problem.of("length", "is too long")) }
    return if text.count >= 10 { .ok(text) } else { .err(wisp_input.Problem.of("password", "must have at least 10 characters")) }
}
```

- **There is a mistake in one of them.** Folio also says "at least 10 characters", but `isStrong` counts bytes (`folio/src/storage/accounts.finch:183`). Six letters `é` pass.
- Roost's `shownWords` (`words.finch:8`) repeats the trimming and both messages of `length`, to add a limit in bytes and to refuse invisible signs. `both(length(from: 1, to: most), visible)` could have done most of it.
- Folio cuts a title without a word: `title.trimmed().prefix(200)` (`web/api.finch:44`).

**The same thing in the seven**

| | How it looks | Better or worse |
| --- | --- | --- |
| Django | `CharField(max_length=100)` | The tidied value is separate, in `cleaned_data` |
| Drupal | `#required`, and a validate function | No more was looked up |
| Laravel | `'password' => ['required', Password::min(10)]` | Has [a rule for passwords](https://laravel.com/docs/12.x/validation). Rules in strings fail only when they run |
| Rails | `validates :name, length: { maximum: 100 }` | On the model, so every form shares it |
| Spring | [`@NotNull @Size(max=64)`](https://docs.spring.io/spring-framework/reference/core/validation/beanvalidation.html) | Reads best. A rule of your own takes two parts, an annotation and a validator class |
| Ktor | [`validate<Customer> { … Invalid("…") }`](https://ktor.io/docs/server-request-validation.html) | Only messages, no fields |
| Phoenix | `validate_length(:name, max: 100)` | Counts can be [characters, code points or bytes](https://ecto.hexdocs.pm/Ecto.Changeset.html) |

**What THEIR users work around**

- **Ktor:** people add [Konform](https://github.com/konform-kt/konform), whose errors have the path of the field. The built-in one stops before that.
- **Rails:** [dry-validation](https://hanakai.org/learn/dry/dry-validation/) checks the shape first and the rules afterwards. A rule runs only when the values it needs passed. Our `check(with:)` is the same idea.
- **Spring:** rules sit on the class. When one class serves two forms, groups say which rules run ([specification](https://jakarta.ee/specifications/bean-validation/3.1/jakarta-validation-spec-3.1.html)). A function for each form avoids this.

**Verdict.** Improve, in `wisp`. **S.** Keep rules as functions. Add a rule for passwords that keeps spaces, counts characters, and has a limit in bytes so that hashing stays cheap. No rules about capitals or digits. Say in the README that `both` is how to add to `length`. No RFC.

## Fields, lists and objects

**What it does today.** `Fields` reads each field inside a closure that builds the value ([fields.finch](../../crates/wisp_input/src/fields.finch)). A wrong field is noted and a stand-in takes its place. Objects are named `address.city`, and lists have an upper bound. In a form, a list holds single values and not objects ([item.finch:138](../../crates/wisp_input/src/item.finch)).

**How its users use it.** The apps use `text` everywhere, `flag` once, and `optional`, `object` and `value` in `folio/src/web/forms.finch`. Nobody outside tests uses `int`, `number`, `date`, `list` or `check`.

**Their workarounds.** Folio needs an address that may be empty. In a form, `optional` takes an empty text for "not sent". In JSON it does not, and a page written in Elm sends `""`. So folio wrote this ([forms.finch:95](../../apps/folio/src/web/forms.finch)):

```finch
func addressOrNone(_ f: wisp_input.Fields, _ name: String) -> wisp_mail.Address? {
    let none: wisp_mail.Address? = nil
    return f.value(name, standIn: none, orSay: unmailable()) { text in
        if text.trimmed().isEmpty { return .some(none) }
        return wisp_mail.Address.new(text.trimmed()).ok().map { address in .some(address) }
    }
}
```

and calls it as `f.optional("email") { addressOrNone(f, "email") } ?? nil` (`:24`). One optional inside another stands for "may be empty". It also invents a stand-in, `nobody@example.com` (`:91`), for a value that can never get out.

**The same thing in the seven**

| | How it looks | Better or worse |
| --- | --- | --- |
| Django | [Formsets](https://docs.djangoproject.com/en/6.0/topics/forms/formsets/) | Repeated groups work, with hidden counters |
| Drupal | A tree of `#type` elements | Nesting is natural |
| Laravel | `'people.*.email' => 'required'` | Short |
| Rails | [`fields_for`, `accepts_nested_attributes_for`](https://guides.rubyonrails.org/form_helpers.html) | Repeated groups, tied to the model |
| Spring | `@Valid` on a nested object | Forgetting `@Valid` checks nothing inside *(from memory)* |
| Ktor | By hand | |
| Phoenix | `cast_embed` and `inputs_for` *(from memory)* | Good, but only with a changeset |

**What THEIR users work around**

- **Django:** a formset is invalid if its [hidden management form](https://docs.djangoproject.com/en/6.0/topics/forms/formsets/) is missing. A page that adds rows has to raise `TOTAL_FORMS` from its own script. The documentation prints that script.
- **Rails:** a common complaint is that nested attributes tie the page [to the database's tables](https://matthewrobertson.github.io/blog/2012/09/20/decoupling-rails-forms-from-the-database). People write [form objects](https://medium.com/@choonggg/anatomy-of-a-form-object-rails-f7349c0f5347) instead. One team asks: ["why should a model care about forms?"](https://liefery-it-legacy.github.io/blog/2019/07/03/form-objects-and-active-admin.html)
- **Laravel:** [laravel-data](https://spatie.be/docs/laravel-data/v4/introduction) exists so that nobody has to "write the same properties three times". Our closure already is the form object and the data object.
- **Phoenix:** changesets are used [without a database](https://ecto.hexdocs.pm/data-mapping-and-validation.html) too. But the `action` then has to be set by hand, or the page shows no errors.

**Verdict.** Improve, in `wisp`. **S.** Let `optional` say that an empty text means none in JSON as well, as in `f.optional("email", orEmpty: true) { … }` *(sketch)*. Leave objects in lists of a form out until somebody needs them. If they come, index the names (`people.0.name`) and derive the count from them, without a hidden counter.

## Problems, messages and their translation

**What it does today.** A [`Problem`](../../crates/wisp_input/src/problem.finch) has a `code` for programs and a `message` that follows the name of the field, as in "must be a date". `FieldError` adds the field.

**How its users use it.** Folio makes a `Problem` of its own in 5 places and roost in 6. Folio's page puts the label before the message (`client/src/Field.elm:60`). Roost shows the message alone (`client/src/Form.elm:33`).

**Their workarounds**

- **A mistake that belongs to no field has no place.** For a wrong name or password, folio answers 401 with a reason and no field (`admission/errors.finch:24`). Roost blames `password` with a whole sentence (`accounts_api.finch:94`). That breaks the rule that a message follows a name. In folio's page it would read "Password This name and password do not belong together."
- **The code does not carry a translation.** Its comment says it is "to find a translation by". But the 100 of "must have at most 100 characters" is only in the English text. `length` stands for 3 different sentences and `range` for 4. A client that translates by code has to leave the number out.

**The same thing in the seven**

| | How it looks | Better or worse |
| --- | --- | --- |
| Django | `ValidationError(msg, code=…, params={…})` *(from memory)* | Message, code and values |
| Drupal | `$form_state->setErrorByName()` with `t()` *(from memory)* | Already translated |
| Laravel | [`'The :attribute must be exactly :size.'`](https://laravel.com/docs/12.x/validation/sections/4-manually-creating-validators.md) | Names and values are filled in |
| Rails | [`:too_long` with `count`](https://guides.rubyonrails.org/i18n.html) | Looked up for model and field first, then in general. `count` picks the plural |
| Spring | [`Size.person.name`, `Size.name`, …, `Size`](https://docs.spring.io/spring-framework/reference/core/validation/beanvalidation.html) | The same, from special to general. Values are `{1}` and `{2}` by place |
| Ktor | A string | Nothing |
| Phoenix | [`{"should be at least %{count} characters", [count: 3, …]}`](https://ecto.hexdocs.pm/Ecto.Changeset.html) | A sentence with gaps, and the values beside it |

**What THEIR users work around**

- **Spring:** in a message with values an apostrophe has to be doubled, and in one without it must not be. The [documentation](https://docs.spring.io/spring-framework/docs/6.2.x/javadoc-api/org/springframework/context/support/MessageSourceSupport.html) offers a switch, `alwaysUseMessageFormat`. The JDK has had [reports of this](https://bugs.openjdk.org/browse/JDK-4839037) for many years.
- **Phoenix:** the error text is itself the key of its translation. As these texts are not literals in the program, the generated project carries a function [`translate_error`](https://github.com/phoenixframework/phoenix/blob/main/installer/templates/phx_web/components/core_components.ex.eex) for them.

**Verdict.** Improve, in `wisp`. **S** now, and dear later, because `FieldError` is what clients see. Give a problem its numbers (`least`, `most`), and give each sentence its own code. Allow a problem about the whole form. The first belongs to the RFC *The visitor's language*, the second to *Forms that lose nothing*.

## `req.read`, `req.readForm` and the answers

**What it does today.** `req.read` answers with a 422 that names every wrong field. `req.readForm` gives back what was entered, so that the page can be shown again ([request.finch:135 and :151](../../crates/wisp/src/request.finch)). `Abort.field` blames one field from the program.

**How its users use it.** 17 calls of `req.read` in the apps, one of `readForm`, and 5 of `Abort.field`.

**Their workarounds.** With JSON there are hardly any. The calls are one line each, and that is the best sign in this whole part. With a form, one case is not solved:

- **"Is taken" loses the page.** The README of `wisp_input` advises `return .err(wisp.Abort.field("name", "is taken"))`. Somebody with a browser then gets [`errorPage`](../../crates/wisp/src/abort.finch) (`abort.finch:224`), which prints "validation failed" and leaves the fields out. What they typed is gone. `readForm` answered `.ok`, so no `RefusedForm` exists either. The way out is `html.Form.new(values: req.form()?, errors: ["name": "is taken"])`, which nothing mentions.
- The starter does not show this case, since a sighting is never taken.
- The error page has a `style` attribute. `ContentSecurityPolicy.strict()` allows styles only from this site or with a nonce, so under it `wisp`'s own page should lose its look.

**The same thing in the seven**

| | How it looks | Better or worse |
| --- | --- | --- |
| Django | [`form.add_error("name", "is taken")`](https://docs.djangoproject.com/en/6.0/ref/forms/api/) | Works after the check, from anywhere. `None` means the whole form |
| Drupal | `setErrorByName` in a validate function | Before saving |
| Laravel | [`$validator->after(…)`](https://laravel.com/docs/12.x/validation/sections/4-manually-creating-validators.md), `withErrors` | Redirects, with errors and input in the session |
| Rails | `render :new, status: :unprocessable_entity` | As ours. A database error has to be caught by hand *(from memory)* |
| Spring | `BindingResult.rejectValue` *(from memory)* | |
| Ktor | Catch `RequestValidationException` | |
| Phoenix | [`unique_constraint(:name)`](https://ecto.hexdocs.pm/Ecto.Changeset.html) | **Best.** The database's error becomes an error of the field |

**What THEIR users work around**

- **Laravel:** redirecting with old input means calling `old()` for each field. [Inertia](https://laravel.com/inertia/docs/2.x/validation) keeps the page and its fields instead, so there is nothing to fill in again. In Livewire, [`old()` does not reach the component](https://laracasts.com/discuss/channels/livewire/how-to-repopulate-fields-in-form-from-old-within-livewire-components).
- Answering 422 with the page is what [Turbo expects](https://turbo.hotwired.dev/handbook/drive), so ours is the better default.

**Verdict.** Improve, in `wisp`. **S**, as part of *Forms that lose nothing*. `readForm` should make it easy to refuse a form after it was read. The error page should list the fields, at least as text.

## Nodes and escaping of `html`

**What it does today.** A page is a value of the enum `Html` ([node.finch](../../crates/html/src/node.finch)). Text and attributes are escaped, `javascript:` addresses become `about:invalid`, and `on…` attributes are dropped. Only `raw` passes markup through.

**How its users use it.** Three files: the starter's `pages.finch`, folio's `mail/post.finch:35` for letters, and folio's `exports/export_html.finch` where 59 of 263 lines use it. `raw` is used once, for a constant style sheet (`:31`).

**Their workarounds.** Few and small:

- `html.element("meta", html.nothing()).attr("http-equiv", …)` (`export_html.finch:25`), since there is no `meta`.
- Folio adds `html.text("\n")` between paragraphs, so that the source of an exported file can be read (`:72`).
- **`wisp` and `wisp_mail` have their own copies of `escapeHtml`** (`abort.finch:237`, `message.finch:84`), and `html` has a third (`node.finch:220`). Both are public. So `req.csrfField()` answers with a `String` that fits into `html` only through `raw`.

**The same thing in the seven**

| | How it looks | Better or worse |
| --- | --- | --- |
| Django | `{{ name }}` | Escaped. Built-in rules know text, not addresses *(from memory)* |
| Drupal | [Render arrays](https://classic.drupal.org/docs/drupal-apis/render-api/render-arrays): `['#type' => …, '#plain_text' => …]` | Also a value, changeable until the last moment. Keys are strings, so a misspelt one is silent |
| Laravel | `{{ $name }}`, `{!! $raw !!}` | |
| Rails | `<%= name %>`, `html_safe` | |
| Spring | Thymeleaf `th:text`, `th:utext` | |
| Ktor | kotlinx.html, `h1 { +name }` | The nearest to ours. It writes as it goes and gives no value |
| Phoenix | HEEx | Checks tags and [attributes](https://phoenix-live-view.hexdocs.pm/Phoenix.Component.html) when compiling, as warnings |

**What THEIR users work around**

- **kotlinx.html cannot make [several elements without one around them](https://github.com/Kotlin/kotlinx.html/issues/228)**, open since July 2023. That hurts for htmx. People join strings or filter out a fake tag. Our `group` does it.
- Others of its [most discussed open issues](https://github.com/Kotlin/kotlinx.html/issues?q=is%3Aissue+is%3Aopen+sort%3Acomments-desc) are raw content with `&` (2018) and a `meta` tag forced into `head` (2017).
- **Drupal:** a render array carries its rules for caching (`#cache`), and the documentation stresses how important it is to get them right. Do not put caching into nodes.
- **Spring:** [jte](https://jte.gg/) offers typed parameters and escaping by context, which plain templates lack.

**Verdict.** Leave the design. It is one of the best parts. **S** repairs: add `html.meta(name, content)`, and say in `wisp` that `csrfField` is for pages made of strings.

## `html.Form`

**What it does today.** [`Form`](../../crates/html/src/form.finch) holds values and errors by name. `field`, `area`, `choice` and `tick` draw a label, the input and its error, tied together for screen readers.

**How its users use it.** The starter, twice: `form.field("bird", label: "Bird")` and the same for the place (`pages.finch:20`).

**Their workarounds.** Both apps wrote this module again in Elm, without knowing of each other: folio's [`Field.elm`](../../apps/folio/client/src/Field.elm) in 87 lines and roost's [`Form.elm`](../../apps/roost/client/src/Form.elm) in 49. What both have and `html.Form` lacks:

| | folio | roost | `html.Form` |
| --- | --- | --- | --- |
| Hint, tied by `aria-describedby` | yes | yes | no |
| `autocomplete` | yes | yes | no, `field` answers with the `div` around the input, so `.attr` lands there |
| Attributes of your own | yes (`more`) | no | no |
| `required` | yes | no | no |
| A place for errors of no field | `trouble` | `problem` | no |
| The label before the message | yes | no | no, it prints "is required" |

- **Two forms on a page.** Folio's account page has four forms, two of them with a field called `password`. As names are also ids, the second is called `address-password` by hand (`Page/Account.elm:227`). `fieldsOf`, `wrong` and `outcome` there keep the errors of the forms apart, in some 50 lines. `html.Form` always makes the id `field-<name>` (`form.finch:81`), so two forms would have the same ids, and a label would point into the other form.
- **There is a mistake in folio's workaround.** `trouble` says nothing as soon as one field shows its error (`Field.elm:76`). A second error, about a field that is not on the page, is then hidden.
- **`html.Form` hides it always.** An error about `tags.0`, or about a hidden field, is drawn nowhere. The page comes back with a 422 and looks fine.

Three more faults, found by reading:

- `tick` is ticked if there is any value, also `"false"` (`form.finch:61`). A form for editing a saved row would tick every box.
- `RefusedForm.values` keeps the last of several values (`wisp_input/src/lib.finch:95`). A group of boxes read with `f.list` cannot be shown again.
- The token against forged forms is a line of its own (`pages.finch:19`). If it is forgotten, nothing says so until somebody gets a 403.

**The same thing in the seven**

| | How it looks | Better or worse |
| --- | --- | --- |
| Django | `{{ form.email.as_field_group }}` | Label, [help text](https://docs.djangoproject.com/en/6.0/ref/forms/fields/), errors, `maxlength`. `prefix` for two forms |
| Drupal | `['#type' => 'email', '#title' => …, '#description' => …]` | Everything, and the token by itself *(from memory)* |
| Laravel | `@csrf`, `@error('email')`, `old('email')` | Four pieces by hand. [Named bags](https://laravel.com/docs/12.x/validation/sections/4-manually-creating-validators.md) for two forms |
| Rails | `form.text_field :email`, [`collection_checkboxes`](https://guides.rubyonrails.org/form_helpers.html) | Good groups, and the token by itself. Errors by hand |
| Spring | [`th:field="*{email}"`](https://www.thymeleaf.org/doc/tutorials/3.1/thymeleafspring.html), `#fields.globalErrors()` | Has errors of the whole form |
| Ktor | By hand | |
| Phoenix | `<.input field={@form[:email]} label="Email">` | `to_form` gives [each form its id](https://phoenix-live-view.hexdocs.pm/Phoenix.Component.html). The component is in your own project |

**What THEIR users work around**

- **Django:** two packages exist to say in the page what the form class decided. [widget-tweaks](https://github.com/jazzband/django-widget-tweaks): "Tweak the form field rendering in templates, not in python-level form definitions." [crispy-forms](https://django-crispy-forms.readthedocs.io/en/latest/) gives control over the markup. **Lesson: attributes belong to the place where the field is drawn.**
- **Django** tied errors to their fields only in January 2025, after [a ticket from 2021](https://code.djangoproject.com/ticket/32819).
- **Rails:** [simple_form](https://github.com/heartcombo/simple_form) adds label, hint and error in one call, and `input_html` for attributes of the input. **That is our `field`, plus the two things it lacks.**
- **Phoenix** gave up on one markup for all. It writes [`core_components.ex`](https://github.com/phoenixframework/phoenix/blob/main/installer/templates/phx_web/components/core_components.ex.eex) into your project, to be changed freely. It shows errors only for fields that were [used](https://phoenix-live-view.hexdocs.pm/Phoenix.Component.html).
- **Drupal:** 380,922 sites report using [Webform](https://classic.drupal.org/project/webform), which builds forms without code. That is for editors of a site and no model for us.
- Drupal's `#states`, for fields that depend on others, is [for show only](https://api.drupal.org/api/drupal/core%21lib%21Drupal%21Core%21Form%21FormHelper.php/function/FormHelper%3A%3AprocessStates/11.x). The server has to check the same rule again.
- The W3C advises [a list of errors above the form](https://www.w3.org/WAI/tutorials/forms/notifications/), with links to the fields, and errors beside the fields as well.

**Verdict.** Improve, in `wisp`. **M. The largest gap of this part.**

> **RFC: Forms that lose nothing**
> - A field takes a hint, and attributes for the input itself.
> - Each form on a page has a name, which goes into the ids.
> - Whatever is wrong is shown: beside its field, or in a list above the form that links to it. Errors of no field, of a hidden one and of `tags.0` included.
> - A form that was read can still be refused, with what was entered.
> - Groups of boxes, radio buttons, and a select without a silent first choice. Several values under one name survive.
> - The token is given to the form once and is in every `post`. `html` still knows nothing of `wisp`.

*Sketch:*

```finch
let form = html.Form.new(values: refused.values, errors: refused.errors()).named("email").guarded(by: req.csrfToken())
form.post("/account/email", [
    form.problems(),
    form.field("password", label: "Current password", kind: "password", hint: "At least 10 characters.") { box in
        box.attr("autocomplete", "current-password")
    },
    html.button("Save")
])
```

Do not derive `maxlength` or `required` from the rules. Rules are closures and cannot be asked.

## Layouts, components and partial pages

**What it does today.** A component is a function, and so is a layout. [`html.page`](../../crates/html/src/page.finch) adds `head`, the character set and the language. A part of a page is `wisp.html(list.render())`.

**How its users use it.** The starter has one page and one component, `row`. Folio's letters share the layout `write` (`post.finch:32`). Both apps send one fixed `index.html` for all addresses: 8 routes in folio (`lib.finch:73` to `:80`) and 2 in roost.

**Their workarounds**

- **Files under a changing name.** Folio puts a digest of its files into its worker by hand (`lib.finch:69`). Roost serves `elm.js` and `call.js`, which must fit together, without a policy for caches (`lib.finch:24`). [`StaticFiles`](../../crates/wisp/src/delivery/static_files.finch) reads and hashes each file again for every request (`:23`). `CacheControl.immutable()` is "for files whose name changes when their content does", and nothing makes such names.
- No one sends partial pages, so there is no evidence about them.

**The same thing in the seven**

| | Layouts and parts | Files with a digest |
| --- | --- | --- |
| Django | `extends`, and since 6.0 [`render(…, "authors.html#user-info")`](https://docs.djangoproject.com/en/6.0/ref/templates/language/) | [Manifest](https://docs.djangoproject.com/en/6.0/ref/contrib/staticfiles/). An unknown name is an error |
| Drupal | Render arrays and Twig | Not looked up |
| Laravel | `<x-layout>`, [`@fragment`](https://laravel.com/docs/12.x/blade/sections/11-rendering-blade-fragments.md) | Vite *(from memory)* |
| Rails | `yield`, partials, Turbo | [Propshaft and import maps](https://guides.rubyonrails.org/asset_pipeline.html) |
| Spring | Fragments, `"index :: content"` | [Version by content](https://docs.spring.io/spring-framework/reference/web/webmvc/mvc-config/static-resources.html), except for scripts used by a module loader |
| Ktor | [`Template` with `Placeholder`](https://ktor.io/docs/server-html-dsl.html), `respondHtmlPartial`, [`hx.get`](https://ktor.io/docs/htmx-integration.html) (experimental) | Not looked up |
| Phoenix | Function components, slots | `mix phx.digest` *(from memory)* |

**What THEIR users work around**

- **Rails:** [ViewComponent](https://viewcomponent.org/) exists because what a partial needs is not written down. It has a constructor instead, and can be tested without a request. A function in Finch has both.
- **Django:** partials came into 6.0 after a package for them. [django-htmx](https://django-htmx.readthedocs.io/en/latest/tips.html) still recommends that package, or changing the base template for each request.
- **Spring:** layouts with inheritance are [a separate project](https://ultraq.github.io/thymeleaf-layout-dialect/getting-started).
- **Laravel:** Spatie calls Blade ["still a great place to start"](https://spatie.be/blog/livewire-and-inertia-how-we-love-and-use-both), and takes Livewire for pages that change without JavaScript, or Inertia for React with types. We have Elm for that, and should not build a third way.
- Whoever answers `HX-Request` with a part has to send `Vary: HX-Request`, or a cache can show the part as a page *(from memory)*. `wisp` has a function for that, but it is private (`header_lists.finch:16`).

**Search engines and Markdown**

- **Tags in `head`:** Rails people add [meta-tags](https://github.com/kpumuk/meta-tags). 411,799 Drupal sites report using [Metatag](https://classic.drupal.org/project/metatag). Django has [sitemaps](https://docs.djangoproject.com/en/6.0/ref/contrib/sitemaps/) built in. For us a title, a description and a canonical address are three elements, so `html.meta` is enough.
- **Markdown:** Laravel has [`Str::markdown`](https://laravel.com/docs/12.x/strings), and warns that raw HTML passes through unless told otherwise. No package here and nothing in Finch's library reads Markdown on the server. Folio writes it (`export_markdown.finch`) and reads it in the browser. A reader that answers with `html.Html` would be safe by its type. Nobody needs it yet.

**Verdict.** Leave components and partial pages. Add files with a digest, in `wisp`. **M.**

> **RFC: Files that may be kept for ever**
> - At the start, read a folder once, and give each file an address with a digest of its content.
> - An unknown name is an error at the start and not a 404 later.
> - The address with the digest is kept for a year. The plain one still works and is asked about each time, so `url()` in a style sheet and imports in scripts need no rewriting.
> - One digest over all files, for a worker or a notice that there is a new version.
> - Two versions of the program may run side by side during an update. Say what an old address answers then.

## Pagination and links

**What it does today.** `wisp_orm` has [`Page`](../../crates/wisp_orm/src/ask.finch) with a total, and [`Part`](../../crates/wisp_orm/src/part.finch) with a cursor. Neither knows of addresses. `kernel.url(for:with:)` makes the path of a named route.

**How its users use it.** No app calls `page` or `part`. The starter shows the newest 50 (`sighting.finch:39`) and names two routes, but writes `/sightings` as text (`pages.finch:18`).

**Their workarounds.** None yet. Two things would be in the way:

- A link to the next page has to keep `?q=wren`. The decoded query is private (`request.finch:38`), and there is no function that changes one value.
- `kernel.url` belongs to the kernel. The kernel is made from the routes, so a handler inside them does not have it.

**The same thing in the seven**

| | How it looks | Better or worse |
| --- | --- | --- |
| Django | [`{% querystring page=page.next_page_number %}`](https://docs.djangoproject.com/en/6.0/ref/templates/builtins/) | **Best.** Keeps the rest, and `None` removes a value |
| Drupal | A pager element *(from memory)* | |
| Laravel | [`$users->withQueryString()->links()`](https://laravel.com/docs/12.x/pagination) | Drawn for Tailwind. Cursors do not support columns with null, ours do |
| Rails | Nothing built in *(from memory)* | |
| Spring | [`Pageable` from the address](https://docs.spring.io/spring-data/commons/reference/repositories/core-extensions.html) | Sorts by whatever name the client sends, unchecked |
| Ktor | Nothing found | |
| Phoenix | Nothing built in *(from memory)* | |

**What THEIR users work around**

- **Rails:** [Pagy](https://github.com/ddnexus/pagy), Kaminari or will_paginate. Pagy advertises that it is lighter than the others.
- **Phoenix:** [Flop](https://flop.hexdocs.pm/readme.html) reads filter, order and page from the address, and Flop Phoenix draws the links.
- **Spring** now [advises against](https://docs.spring.io/spring-data/commons/reference/repositories/core-extensions.html) sending its `Page` as JSON, since that shape was never meant for clients. Our `Page` and `Part` are sent as they are, so their fields are a promise.

**Verdict.** Add one function, in `wisp`. **S**, no RFC: `req.linkWith(["page": "3"])` *(sketch)*, which keeps the rest of the query and removes what is nil. Write no pager with numbers. An example of eight lines in the README of `html` does it, and markup is taste.

## Flash, and what lives for one request

**What it does today.** `req.withLocal` and `req.local` carry text between layers. `Sessions.put` and `forget` keep text between requests ([sessions.finch:133](../../crates/wisp/src/auth/sessions.finch)). There is no flash.

**How its users use it.** The starter keeps the last place in the session (`pages.finch:44`). Some tests of `wisp` use a session value called `flash` (`auth_edge_tests.finch:18` and `:145`), so the idea was there.

**Their workarounds.** After a sighting is saved, the starter goes back to the list and says nothing. An app that wanted a message would write `put`, then `current`, then `forget`. Between the last two, a second tab reads the same message.

**The same thing in the seven**

| | How it looks | Better or worse |
| --- | --- | --- |
| Django | [`messages.success(request, "…")`](https://docs.djangoproject.com/en/6.0/ref/contrib/messages/) | Levels, in a cookie or the session. Gone once it was read |
| Drupal | `messenger()->addStatus()` *(from memory)* | |
| Laravel | `redirect()->with('status', '…')` *(from memory)* | |
| Rails | [`redirect_to root_url, notice: "…"`](https://guides.rubyonrails.org/action_controller_overview.html) | **Best.** One line. `flash.now` for this reply |
| Spring | `RedirectAttributes.addFlashAttribute` *(from memory)* | |
| Ktor | Not looked up | |
| Phoenix | `put_flash(conn, :info, "…")` *(from memory)* | |

**What THEIR users work around**

- **Django** says that with several requests at once the behaviour is [undefined](https://docs.djangoproject.com/en/6.0/ref/contrib/messages/): a message can come up in another tab or not at all. One has to read all of them, or they come back.
- **Rails with Turbo:** a reply that changes part of a page does not follow a redirect, so the message does not show. People [ask about it](https://discuss.hotwired.dev/t/flash-messages-with-turbo/2345) (seen only as a search result), and there are gems such as [turbo_flash](https://github.com/joshmn/turbo_flash).

**Verdict.** Add, in `wisp.auth`. **S**, no RFC: `sessions.leave(req, "Saved", on: reply)`, and a `take` that reads and deletes in one step *(sketch)*. The stores need a small change for that. `SessionStore.change` answers only whether the session was there, and its closure may run twice and may not write to a variable outside (`session_store.finch:31`). So it has to answer with the data from before the change. For the same reply no call is needed, since the page is a function and takes the message as an argument. The starter should use it.

## Languages, dates and numbers

**What it does today.** Nothing. The messages of `wisp_input`, the reasons of `Abort` and the error page (`lang="en"`, `abort.finch:231`) are English. `html.page` takes a language and has `"en"` as its default.

**How its users use it.** Both apps are English only. Folio's letters are whole sentences with gaps for names (`post.finch:42` to `:90`).

**Their workarounds**

- **Plurals by adding an s**, three times in folio: `Suggestions.elm:135`, `Past.elm:180`, and "1 minute ago" beside "minutes ago" in `When.elm:27`.
- **Names of months** by hand, `When.elm:98`, since Elm has none.
- **Half a sentence in a variable:** `f"{who} invites you to {may} {what} in Folio."` (`post.finch:68`), with `may` being "read and comment on". That cannot be translated piece by piece.

**What Finch can carry**

| Needed | In Finch | Enough? |
| --- | --- | --- |
| Time zones | `datetime.TimeZone.iana` | Yes |
| Parts of a date | Day, `monthOfYear().number()`, `weekday().isoNumber()` | Yes, to put a date together |
| Names of months and days | `Month`, `Weekday`, English only, as `month.finch` says | No |
| Dates by a pattern | None. `formatIso` and the forms of headers | No |
| Groups of digits | `f"{n:,d}"` and `fmt.intWithCommas`, only commas and only threes | Not for `1.234,5`, nor for Indian groups |
| Plurals, sorting by language | None found | No |
| Reading `Accept-Language` | A reader of weighted lists, private in `wisp.delivery` (`header_lists.finch:30`) | Yes, if shared |

**The same thing in the seven**

| | How it looks | Better or worse |
| --- | --- | --- |
| Django | [`_("…")`, `ngettext`](https://docs.djangoproject.com/en/6.0/topics/i18n/translation/) | Language from the address, then a cookie, then the header |
| Drupal | [`t('…', ['@name' => …])`](https://api.drupal.org/api/drupal/core%21includes%21bootstrap.inc/function/t/11.x), [`formatPlural`](https://api.drupal.org/api/drupal/core%21lib%21Drupal%21Core%21StringTranslation%21PluralTranslatableMarkup.php/class/PluralTranslatableMarkup/11.x) | The first sign of a name says how to escape it |
| Laravel | [`trans_choice('…', 10)`](https://laravel.com/docs/12.x/localization) | A missing text shows its key. Ranges are written into the text |
| Rails | [`t(".title", count: 2)`](https://guides.rubyonrails.org/i18n.html) | Missing texts raise an error only if switched on |
| Spring | `MessageSource`, `#{…}` | Files of properties |
| Ktor | Not found in the pages read | |
| Phoenix | [`gettext("…")`, `ngettext`](https://gettext.hexdocs.pm/Gettext.html) | Texts are collected when compiling. A missing one shows the original |

**What THEIR users work around**

- **Rails:** [i18n-tasks](https://github.com/glebm/i18n-tasks) looks for missing and unused keys. It cannot see keys that are put together at run time. **Keys as text are the cause.**
- **Django:** a text in a variable or an f-string is [never collected](https://docs.djangoproject.com/en/6.0/topics/i18n/translation/). Lazy texts exist because modules load before the language is known, and they are not quite strings.
- **Phoenix:** Gettext translates words only. Numbers and dates need [ex_cldr](https://github.com/elixir-cldr/cldr) and its sister packages, whose plurals can differ from Gettext's.
- **Content is another matter.** [django-modeltranslation](https://django-modeltranslation.readthedocs.io/en/latest/) adds a column for each language. That belongs to an app.
- One form for one and one for many is not enough. The Unicode rules have [up to six](https://unicode.org/reports/tr35/tr35-numbers.html), and Russian needs three. Django's advice: "Don't try to implement your own singular-or-plural logic; it won't be correct."

**Verdict.** Add, but only the first two steps now. **S** for those, **L** for all.

> **RFC: The visitor's language**
> 1. **First, problems with their numbers and one code for each sentence.** Later this would break clients.
> 2. **Which language:** what the visitor chose, then the address, then the header, only among those the program has. In `req`, and with `Vary`.
> 3. **Texts are functions of a trait**, one type for each language: `func seen(birds: Int) -> String`. A missing text does not compile, and values have types. No keys, and nothing to collect. The price is that translators work in Finch files. Say so and decide.
> 4. **Plurals** as one function for each language, from the Unicode tables, in Finch's library: right answers are fixed there, and mail and command lines need them too.
> 5. **Dates and numbers** later. A pattern for `datetime` with names passed in belongs in Finch. All the Unicode data does not. In a browser, `Intl` has it.

## Gaps, in order

| | Gap | Where | Size | RFC |
| --- | --- | --- | --- | --- |
| 1 | Forms: hints, attributes, names, errors that vanish, refusing after reading, choices, token | `html`, `wisp_input`, `wisp` | M | *Forms that lose nothing* |
| 2 | Files with a digest | `wisp.delivery` | M | *Files that may be kept for ever* |
| 3 | Numbers and codes in problems, then the choice of a language | `wisp_input`, `wisp`, later Finch | S, then L | *The visitor's language* |
| 4 | A message after a redirect | `wisp.auth` | S | none |
| 5 | A link that keeps the query | `wisp` | S | none |
| 6 | A rule for passwords, and empty text as none in JSON | `wisp_input` | S | none |
| 7 | `html.meta` | `html` | S | none |

**Bugs**, to be repaired without a proposal:

- `tick` ticks a box whose value is `"false"`.
- `RefusedForm.values` loses all but the last of several values. The repair changes a public type, so do it together with 1.
- The error page for a browser leaves out which fields were wrong, though the README of `wisp_input` leads there.
- The error page uses a `style` attribute that `wisp`'s own strict policy forbids.

**Not to be built:** a template language, a pager with markup, a second way to live pages, rules derived into attributes, a unique check before the insert, Markdown and sitemaps before somebody needs them.

## Not verified

- Nothing was run. The bugs follow from reading the code, and each needs a test first. That the strict policy blocks the style of the error page was not seen in a browser.
- `html.Form` has one small user, so its faults were found by comparing and not from complaints.
- What is marked *from memory* was not looked up. For Bean Validation, only Spring's page and the beginning of the specification were read. For kotlinx.html, the wiki page on extending it and the issues.
- Drupal: Twig, its files with digests and its pager were not looked up. Ktor: whether it has something for translations is open.
- Some complaints come from blogs and forums, which show that they exist but not how common they are. The search results of those pages were read, and not always the page itself.
- Laravel's pages are those of version 12, and 13 is current.
- What it costs `StaticFiles` to hash each time was not measured.
- How translators would like Finch files is a guess.
