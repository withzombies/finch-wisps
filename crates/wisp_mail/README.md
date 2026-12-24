# wisp_mail

Letters that a program writes, and an SMTP client that sends them. It needs no web framework.

```finch,ignore
let letter = wisp_mail.Letter.new([
    .words("Someone, probably you, wants to use this address for Birds."),
    .action("Confirm this address", f"https://birds.example/confirm#{token}"),
    .words("If this was not you, ignore this letter."),
])
let message = wisp_mail.Message.new(from: birds, to: [reader], subject: "Confirm your address", letter: letter)
let server = wisp_mail.SmtpServer.startTls("mail.example.com").signingIn(username: "birds", password: secret)
wisp_mail.SmtpMailer.new(server).send(message)?
```

- **A letter is written once.** The text and the HTML come from the same parts, so they say the same and hold the same links.
- **Words are never markup.** There is no part that takes HTML.
- **No header can be added by hand**, and every value is cleaned, so text from a stranger cannot add a recipient.
- **The connection is always encrypted** before a name, a password or a letter is sent. There is no setting for that.
- **Errors quote nothing**, neither the letter nor the server, since either may hold a link that signs somebody in.

## Letters

| Part | In HTML | In text |
| --- | --- | --- |
| `.words(text)` | A paragraph | The same |
| `.action(label, address)` | A button | The label, with the address below it |
| `.points([text])` | A list | Lines that begin with `-` |
| `.rows([(name, value)])` | A table of two columns | `name: value` |
| `.picture(file, alt:)` | The picture | `alt` |

`letter.with(Look.new("Birds").accent("#14614f").logo(picture))` puts the name or logo of the program on top and gives the buttons its colour. The words on a button are black or white, whichever can be read. Dark mode may choose all other colours. `letter.language("de")` names the language of the words, and it is English otherwise.

An address has to be whole, with `https://` or `http://`. If it is not, `send` answers with `.badLetter`.

For a letter that these parts cannot make, give a text of your own and `withHtml(page)`, which takes a value of the package `html`. Then nothing checks that both agree.

## Words of strangers

A letter goes to people who trust you. If it holds a name or a title that somebody else chose, that person writes to them in your name. `quotable` makes such words fit, and is nil if a mail program could make a link of them:

```finch,ignore
let who = wisp_mail.quotable(sender.name) ?? "Someone"
```

It does not judge what the words mean.

## Files and pictures

```finch,ignore
let bill = wisp_mail.Attachment.new(name: "Bill 7.pdf", type: "application/pdf", bytes: pdf)?
message.attaching(bill)
```

A picture in a letter is an `Attachment` too, as PNG, JPEG or GIF. It travels with the letter, so no server learns when somebody reads it.

A file grows by 37% on the way. A server that says how much it takes gets nothing above that, and `send` answers with `.tooLarge`. That and `.badLetter` are permanent, as `isPermanent()` says.

## Sending

`send` returns when somebody else is responsible for the letter, which can take many seconds. **Do it in a job, not in a request.** The job of `wisp_queue` should hold whom the letter is for, and make the letter when it runs, so that no link lies in the database.

A letter whose connection broke at the end may have arrived. If a message is tried more than once, call `stamped()` before the first time, and most mail programs show it once.

A step has 30 seconds and a letter two minutes, or what `waiting(perStep:inAll:)` says. Large ones get a second more for each 32 KiB. Give the job more time than that, so that it keeps the reason.

## Without a mail server

`FolderMailer.new("mail")` writes each letter to a file that mail programs open. With `.withPages()` there is a page for the browser beside it. The files hold links that work, so only the current user can read them, and `forget(before:)` deletes old ones.

In tests, `MemoryMailer` keeps the letters:

```finch,ignore
let mail = wisp_mail.MemoryMailer.new()
// ... the program sends something
let link = mail.latest(to: "ada@example.com")?.links()?.first
mail.failNext(2, with: .timedOut)
mail.failNext(1, with: .timedOut, taken: true) // it arrives all the same
```

## Mail that people subscribed to

`message.unsubscribing(at: address)` lets Gmail and others show a button of their own. It is for one reader and an `https://` address, and it sends a POST there without cookies, as RFC 8058 says. Letters that somebody asked for, such as a new password, do not need it. In `wisp`:

- Sign the address for `POST` with `security.SignedUrls`, and put `RequireSignedUrl` in front of the route.
- Answer with 200 and do not redirect.
- Show a page with a button for `GET`, and change nothing. Programs that look for viruses open every link.
- Put a link to the same page into the letter as well, since not every mail program shows the button.

Gmail also asks for a DKIM signature that covers both headers, which the mail server adds.
