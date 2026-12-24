# RFC 0001: Letters written once

**Status:** Accepted as a whole on 24 December 2026, with the recommended answers. Implemented the same day. *Today* means `90d5b11`. Examples marked `ignore` do not compile on it. Those under *Guide-level explanation* compiled against a prototype, except where it says otherwise.

**Built otherwise than written here:** `quotable` is nil for text that hides something or is turned around, instead of dropping those characters. The type of an attachment may not be `message/…`, which has rules of its own.

## Summary

A letter needs a text and an HTML form. Today a program writes both, and nothing makes them agree. This proposes a `Letter`: a list of a few parts, from which `wisp_mail` makes both.

```finch,ignore
let letter = wisp_mail.Letter.new([
    .words("Someone, probably you, wants to use this address for Birds."),
    .action("Confirm this address", f"https://birds.example/confirm#{token}"),
    .words("If this was not you, ignore this letter."),
])
let message = wisp_mail.Message.new(from: birds, to: [reader], subject: "Confirm your address", letter: letter)
```

With it come attachments and pictures, `quotable` for words that strangers chose, a page to look at a letter in development, a test mailer that fails when told to, and the headers for unsubscribing. `MailQueue` goes, because nothing uses it.

## Motivation

**The two forms can differ, and nobody notices.** This runs today and sends two different links:

```finch
let m = wisp_mail.Message.new(from: a, to: [a], subject: "x", text: "Confirm: https://a.example/1")
    .withHtml("<p><a href=\"https://a.example/2\">Confirm</a></p>")
```

Folio therefore wrote a small language for letters: `LetterPart` with `plain()` and `shown()` ([post.finch:93](../../../apps/folio/src/mail/post.finch#L93)), and `write`, which joins the parts (`:32`). The next program would write it again.

**Strangers write in our letters.** Whoever names a document "Your account is locked, see evil.example" and invites people gets that sentence into a letter that we sign. This is a [known kind of attack](https://blog.talosintelligence.com/weaponizing-saas-notification-pipelines/) on services that send invitations. Folio's `quotable` (`post.finch:116`) drops such names. It is a rule that every program needs and few would think of. It has a gap, too: a title with U+202E, which turns the text after it around, passes. We ran a copy of it to be sure. `oneLine` in [mime.finch:8](../src/mime.finch#L8) removes that character, but only from headers.

**There are no attachments and no pictures.** A receipt as PDF cannot be sent.

**A letter in development is a file to find and open by hand.** In tests, folio wrote a mailer that fails (`Flaky`, [chores_tests.finch:16](../../../apps/folio/src/scenarios/chores_tests.finch#L16)) and cuts links out of the text (`tokenIn`, [account_tests.finch:76](../../../apps/folio/src/scenarios/account_tests.finch#L76)).

**There are two queues.** `MailQueue` keeps letters in memory and loses them when the program ends. Folio sends letters as jobs of `wisp_queue`, which survive that. We searched all sources: only the tests of `wisp_mail` use `MailQueue`. With its log and its tests it has 405 lines, and it occupies the name `Letter`.

## Guide-level explanation

### Parts

| Part | In HTML | In text |
| --- | --- | --- |
| `.words("…")` | A paragraph | The same words |
| `.action("Open", link)` | A button | The label, and the link on the next line |
| `.points(["…", "…"])` | A list | Lines that begin with `- ` |
| `.rows([("Wrens", "2")])` | A table with two columns, as on a receipt | `Wrens: 2` |
| `.picture(file, alt: "…")` | The picture, which travels with the letter | What `alt` says |

Words are never markup, so there is nothing to escape. There is no bold and no link inside a sentence, since text could not show either. The library adds no words of its own, such as "Hello!" or "Regards", so there are none to translate or remove.

All letters of a program share one look, `Look.new("Birds").accent("#1a56db").logo(logo)`, which `letter.with(look)` puts on.

A letter that needs more can still bring its own page, from MJML for example: `Message.new(…, text: text).withHtml(html.raw(page))`. `withHtml` now takes `html.Html` instead of a `String`. So a page made with `html` is escaped, and any other needs a visible `raw`.

### Words from strangers

```finch,ignore
let who = wisp_mail.quotable(name) ?? "Someone"
let what = wisp_mail.quotable(title).map { name in f"the list “{name}”" } ?? "a list"
let letter = wisp_mail.Letter.new([.words(f"{who} invites you to {what}."), .action("Open the invitation", link)])
```

`quotable` answers with one line of at most 60 characters, or with nil if a mail program could make a link of it. With the name `evil.example` and the title `Plan 1.2` this gives: *Someone invites you to the list “Plan 1.2”.* Use it for the subject as well.

**Attachments:** `message.attaching(file)` adds a file, made by `Attachment.new(name: "Rechnung für Zoë.pdf", type: "application/pdf", bytes: pdf)?`.

### Seeing a letter

`withPages()` on a `FolderMailer` makes it write a page beside each `.eml`. Open it in a browser. It shows sender, subject, the letter, its text and the names of attached files, and its links work.

`message.page()` gives the same page as a string. A test can save it to look at a letter with made-up data. A program that runs on another machine can answer with it from a route of its own. **Such a route shows links that sign people in**, so it has to be guarded, and `wisp_mail` does not come with one.

### Tests

```finch,ignore
let mail = wisp_mail.MemoryMailer.new()
mail.failNext(1, with: .timedOut)               // the server cannot be reached
mail.failNext(1, with: .timedOut, taken: true)  // it took the letter, and the answer was lost
let link = mail.latest(to: "ada@example.com")?.links().first
```

The second kind of failure is what `Flaky` does. It finds programs that send a letter twice.

**For mail that people subscribed to** there is one more call. After `message.unsubscribing(at: "https://birds.example/unsubscribe?…")`, Gmail and others can show a button of their own. It sends a POST to that address, without cookies. Letters that somebody asked for, such as a new password, do not need it.

## Reference-level explanation

### On top of `html`

`wisp_mail` gets one dependency, the crate `html`. That depends on nothing, so `wisp_mail` still works without the framework. Its escaping replaces `escapeHtml` in [message.finch:84](../src/message.finch#L84). The parts do not go into `html` itself, because a page has no text form.

`html` needs one change. For the address of a picture it accepts `cid:`, which names a part of the same letter. Today it turns that into `about:invalid` ([node.finch:202](../../html/src/node.finch#L202)).

### What a mail program shows

From the [data of Can I email](https://www.caniemail.com/), read on 24 December 2026. Most entries are some years old:

| | Apple Mail | Gmail | Outlook on Windows (2019) | Outlook.com |
| --- | --- | --- | --- | --- |
| [`<style>`](https://www.caniemail.com/features/html-style/) | Yes | In part, and not in its apps with other accounts | Buggy | Yes |
| [Padding](https://www.caniemail.com/features/css-padding/) | Yes | Yes | Only in table cells | Yes |
| [`max-width`](https://www.caniemail.com/features/css-max-width/) | Yes | Yes | Only on tables | Yes |
| [Dark by media query](https://www.caniemail.com/features/css-at-media-prefers-color-scheme/) | Yes | No | No | Yes |
| [`color-scheme`](https://www.caniemail.com/features/html-meta-color-scheme/) in the head | On a Mac | Only `light only`, in its apps | No | No |

So a letter is one table of at most 560 pixels, with styles in its elements and no style sheet. The button is a table cell with a colour. No columns, no web fonts.

**Dark mode is left to the mail program.** The letter names no colour except that of the button, and says `color-scheme: light dark`. The words on the button are black or white, by the brightness of `accent`. A logo has to work on both backgrounds, which the documentation must say.

### The bytes

The parts nest as `mixed(related(alternative(text, HTML), pictures), attachments)`. A layer with one member is left out. This is the attachment of a letter from the prototype, with the boundary shortened:

```text
--ad35…m
Content-Type: text/csv; charset=utf-8
Content-Transfer-Encoding: base64
Content-Disposition: attachment;
 filename*=UTF-8''Z%C3%A4hlung.csv

WmF1bmvDtm5pZzsyCg==
--ad35…m--
```

Python's `email` package, versions 3.9 and 3.14, reads it back without a defect. The numbers are bytes:

```text
multipart/mixed
  multipart/related
    multipart/alternative
      text/plain    112
      text/html    1211
    image/png inline wren.png <968d890b36f9d04991132f311aaac26b@inline> 83
  text/csv attachment Zählung.csv  13
```

- A name outside ASCII is written as [RFC 2231](https://www.rfc-editor.org/rfc/rfc2231) says, and a long one in several pieces. Folders in front of a name are dropped.
- A picture is named by the hash of its bytes, so one that is used twice is sent once. Only PNG, JPEG and GIF are accepted.
- Text files are marked as UTF-8 if they are. Otherwise the reader guesses.

### Size

There is no limit of our own. A server says in its greeting how much it takes (`SIZE`, [RFC 1870](https://www.rfc-editor.org/rfc/rfc1870)). `SmtpMailer` compares, and answers `.tooLarge(limit:)` before it sends anything. Gmail allows [25 MB](https://support.google.com/mail/answer/6584), and base64 makes a file 37% larger. The guide should advise a link instead of a large file.

**One limit of today has to change.** The whole letter is written in one step ([smtp_talk.finch:52](../src/smtp_talk.finch#L52)), which has 30 seconds. A slow connection could not send 25 MB. The time has to count for each piece of 64 KiB, and the 120 seconds for a whole message must grow with its size.

### Mistakes

`render()` finds them, and so does `MemoryMailer`, because it renders. Two cases are added to `MailError`, both permanent: `badLetter(String)` and `tooLarge(limit:)`. For `.action("Open", "/orders/7")` it says *the letter cannot be sent: an action needs a whole address that begins with https:// or http://*. The message never repeats the link, which may hold a token. Others are a picture of another type, an empty letter, and an address for unsubscribing that is not HTTPS or that several readers would share.

### `quotable`

It refuses `://`, `@`, a full stop before a letter, the full stops of other scripts, and three full stops before digits, as in `192.0.2.7`. Line breaks become spaces, and marks that hide text or turn it around are removed. It cannot judge what words mean: "Call +1 800 555 0100" passes. The shortness helps a little. Limits on how many invitations somebody may send stay in the application.

### The page

It is a file and not an address of the server, so nobody can reach it over the network or through a proxy. It has the same rights as the `.eml`, for the current user only, and `forget(before:)` deletes it too. The letter stands in a frame with `sandbox`, which runs no script. A letter with `</iframe><script>…` showed those words and ran nothing, in Chrome.

### Unsubscribing

`List-Unsubscribe` and `List-Unsubscribe-Post` are written as in [RFC 8058](https://www.rfc-editor.org/rfc/rfc8058). The rest is the application's work, and the guide has to say it:

- **As long as there is `Csrf`, the route must stand outside it.** The POST has no cookie, so `Csrf` refuses it. We tried: 403 with it, 200 without. With the guard of [RFC 0015](../../wisp/rfcs/0015-keys-and-forms.md) nothing is needed, since a request with neither `Sec-Fetch-Site` nor `Origin` passes.
- Protect the address with `security.SignedUrls`, signed for POST. Do not redirect. Following the link with GET must not unsubscribe anybody, since programs that look for viruses open links.
- DKIM has to cover both headers. The provider signs, so ask it.
- Google requires this from those who send [more than 5,000 a day](https://support.google.com/a/answer/81126), and only for [marketing](https://support.google.com/a/answer/14229414). A link in the letter itself is needed too. That is an `.action`.

### Languages

All words of a letter come from the application. RFC 0007 of `wisp` can therefore choose them as it likes. `letter.language("de")` marks the page for screen readers. An example with a trait for the texts and one type for each language compiled. Right-to-left scripts need `dir`, which that RFC should decide.

### The standard library

Nothing for now. Writing a mail with parts is wanted elsewhere and has one right behaviour, but it need not be there to work or to be fast. Letters, their look and `quotable` are taste.

## Drawbacks

- A letter cannot have columns, bold words or two buttons beside each other. Its look and language are set by calls of their own until Finch allows defaults that are structs.
- `Message.text` becomes a function, and `withHtml` takes another type.
- `quotable` is a function that one has to remember. The compiler does not know who chose a string.

## Rationale and alternatives

- **Do nothing.** Folio works. The next program sends letters whose forms differ, or forgets about strangers.
- **Make the text from the HTML**, as premailer-rails, React Email and Maizzle do. Their issues show how often this goes wrong. See below.
- **Markdown.** Pleasant to write, but a stranger's `[click](https://…)` becomes a link. Laravel has to warn of it.
- **A type for words from strangers**, which `.words` would demand. Then a sentence with a name in it is put together from pieces, and cannot be translated as a whole.
- **Break links with invisible characters.** We found nothing that says which mail programs respect them.
- **A page served by the program**, as Rails and Swoosh have. It must be guarded against the network, other users and proxies. A file needs none of that, though it has to be fetched out of a container.
- **Keep `MailQueue`** for programs without a database. A letter that is lost without a word is worse than one that was sent slowly. Such a program can call `send` in a task of its own.

## Prior art

| System | What it does | What it teaches |
| --- | --- | --- |
| **Laravel** `MailMessage` | [`line` and `action`](https://laravel.com/docs/13.x/notifications). It holds [one action](https://github.com/laravel/framework/blob/13.x/src/Illuminate/Notifications/Messages/SimpleMessage.php), and a second replaces the first. Its template adds "Hello!", "Regards," and a sentence about the button | Users asked for a [panel](https://github.com/laravel/framework/pull/26138) and got [HTML in a line](https://github.com/laravel/framework/pull/22473). A list of parts has no such places, and no words of its own |
| **Laravel** Mailables | [Markdown for both forms](https://laravel.com/docs/13.x/mail#writing-markdown-messages) | "Blade's `{{ }}` echo statements escape HTML but not Markdown", so users' links work unless one more setting is made |
| **Action Mailer** | [Two templates](https://guides.rubyonrails.org/action_mailer_basics.html), `attachments.inline`, previews with made-up data | Two sources can differ. Previews are worth having: `message.page()` in a test |
| **Letter Opener** | [Writes a page and opens it](https://github.com/ryanb/letter_opener) | A file is enough. Opening it by itself [fails in containers](https://github.com/ryanb/letter_opener/issues/173), so we do not |
| **Swoosh** | [A mailbox as a route](https://swoosh.hexdocs.pm/Plug.Swoosh.MailboxPreview.html), under `/dev` in its example | Its page does not say what happens if it is reachable in production |
| **Django** | [`attach_alternative`](https://docs.djangoproject.com/en/dev/topics/email/), and since 6.0 `MIMEPart` with a `cid` made by hand. 6.1 adds `MAILERS` and named mailers | The old helpers were [tied to an old Python API](https://code.djangoproject.com/ticket/35581), and code depended on them. Keep the MIME parts private |
| **Spring** `MimeMessageHelper` | [Flags for multipart and HTML](https://docs.spring.io/spring-framework/reference/integration/email.html). Text must be added before pictures: "If you are doing it the other way around, it does not work" | A value has no order to get wrong. Its users [ask for one](https://github.com/spring-projects/spring-framework/issues/37013). Our nesting is that of its [default mode](https://docs.spring.io/spring-framework/docs/current/javadoc-api/org/springframework/mail/javamail/MimeMessageHelper.html), which its page calls the most correct one, but not working properly in Mac Mail |
| **Drupal** | Plain text from `hook_mail` *(from memory)*. HTML comes from modules, and a new mailer is [being worked out](https://www.drupal.org/project/drupal/issues/3534136) | HTML that is added later is hard to add |
| **MJML** | [A language](https://documentation.mjml.io/) that becomes tables | Good for newsletters. [Dark mode](https://github.com/mjmlio/mjml/issues/2010) has been an open question there for years |
| **React Email, Maizzle, premailer-rails** | [Text from the HTML](https://react.email/docs/utilities/render). [premailer](https://github.com/peterbe/premailer) itself moves style sheets into elements | [Cells ran together](https://github.com/resend/react-email/issues/3847), so two links became one. In Maizzle a release made the text [a single paragraph](https://github.com/maizzle/framework/issues/1941) |

## What stays out

- **APIs of providers.** They take SMTP as well, and `Mailer` is one method to implement.
- **DKIM.** The provider signs. A key in each program is one more secret to lose.
- **Bounces.** Every provider reports them differently. A route of the application can receive them.
- **Cc and Bcc.** Nobody needs them yet. One letter for each reader is better, since addresses stay private.
- **SMTP without encryption**, which [Mailpit](https://mailpit.axllent.org/docs/configuration/smtp/) speaks by default. It also takes a certificate, and `trustingOnly(rootCaPem:)` accepts it. Not tried.

## Folio afterwards

`LetterPart`, its two functions, `quotable` and the joining in `write` go, about 40 lines. The five letters keep their words. `unlinked` stays, since only folio has account names that look like domains. `Flaky` and `tokenIn` become `failNext` and `links()`.

## Verification

- Python's parser reads random letters back: every part, name and byte, without defects.
- For random parts, each word and each link stands in both forms.
- `quotable` passes folio's examples, text that is turned around, and numbered addresses. A fake server with a small `SIZE` hears neither `MAIL` nor `DATA`.
- **By eye:** the same letter, with a picture and a file, in Gmail, Apple Mail and Outlook on Windows, light and dark. Whatever fails there is changed before its step lands. Spring's warning makes Apple Mail the first to try.

## Plan

1. Remove `MailQueue`, `MailLog` and their tests. Correct the comment at `Mailer` that recommends it.
2. `Letter` with all parts but the picture, `Look` and `quotable`, on top of `html`, with a `README.md`.
3. `failNext`, `latest(to:)` and `links()`.
4. Attachments and pictures, `SIZE`, and time that counts for each piece.
5. `page()` and `withPages()`.
6. `unsubscribing(at:)`.

## Unresolved questions

1. **May `wisp_mail` depend on `html`?** Recommended: yes. Otherwise it keeps a copy of the escaping.
2. **Does `MailQueue` go without a replacement in memory?** Recommended: yes.
3. **Are five parts right?** Recommended: yes. Folio uses two, and a receipt or a report needs the others. Add a sixth only when a program needs it.
4. **Is a file enough for development, without a page in the server?** Recommended: yes. A route of three lines can use `message.page()`.
5. **Does `quotable` refuse the whole name, rather than change it?** Recommended: yes. A changed name can still mislead.

## What was checked

- **Run**, on an Apple M5 Max with the installed Finch 0.1.0: two different links in one message, and the gap in folio's `quotable`. A prototype of everything proposed, except the time for each piece: all its 64 tests pass, those of `MailQueue` being removed, and `finch lint` is silent. Letters were read by Python 3.9 and 3.14. The page was looked at in Chrome, light and dark. `Csrf` refused a POST without a cookie.
- **Measured:** writing a letter with a file of 1, 10 and 25 MB took about 21, 215 and 535 ms, in three release runs on a busy machine. A first version took 14 seconds for 10 MB, because it copied the rest of the file for each line. A test should guard this.
- **Read:** the linked pages, some of them as summaries. Can I email's tables were read as data.
- **Not tried:** any real mail program or provider, Mailpit, a slow connection, and whether old versions of Outlook read names written as RFC 2231 says.
