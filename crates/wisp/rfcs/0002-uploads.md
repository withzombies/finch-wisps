# RFC 0002: File uploads

**Status:** Accepted on 24 December 2026 and implemented on the same day. *What was built* at the end says what came out otherwise. *Today* describes `wisp` at `4ab1e50` and Finch at `e6ea4945` (December 2026). Examples marked `ignore` show the proposed syntax.

## Summary

A page with `<input type="file">` does not work with `wisp`. Nothing takes the form apart, and the server holds all of every request in memory. This proposes three layers:

1. **In the standard library:** a handler can say that it wants to read a body in pieces, and `http.MultipartReader` takes a form apart as it arrives.
2. **In `wisp`:** `routes.upload(...)`. Files go to a temporary folder while they arrive, and the handler gets a finished form.
3. **A crate `wisp_files`:** keeps files in a folder or in S3, behind one trait.

```finch,ignore
.upload("/birds/{id}/photo", limits: wisp.UploadLimits.new(fileBytes: 10_485_760)) { req, form in
    guard let photo = form.file("photo") else { return .err(wisp.Abort.badRequest("choose a photo")) }
    let kept = files.keep(photo, as: .image).orAbort()?
    return wisp.created(Photo(name: kept.name), location: f"/files/{kept.name}")
}
```

## Motivation

**Forms with files are read wrongly, without an error.** `req.form()` on a multipart body answers:

```text
ok(["--X\r\nContent-Disposition: form-data; name": "\"title\"\r\n\r\nWren\r\n--X--\r\n"])
```

**Everything is in memory, before anyone is asked who they are.** `http.Server` reads the whole body, then calls the handler. The limit is one number for all routes, 16 MiB by default. So with 500 requests at a time, strangers can make the server hold 8 GB, and the sign-in route accepts 16 MiB as well. Raising the limit for a route with videos raises it for all.

**`Csrf` cannot protect such a form.** It says that a multipart form must send the token in a header, which a page can only do with JavaScript.

`folio` does without: its script sends a picture as the plain body, at most 10 MiB. That works with JavaScript and one file.

## Guide-level explanation

### The page and the route

```finch,ignore
form.upload("/birds/7/photo", [                       // sets enctype
    html.hidden("_csrf", req.csrfToken()),            // first, see below
    form.field("caption", label: "Caption"),
    form.file("photo", label: "Photo", accept: "image/*"),
    html.button("Send")
])
```

`upload` is like `post`, but the handler also gets the form:

```finch,ignore
form.text("caption")     // String?
form.file("photo")       // Upload?, nil if none was chosen
form.files("photos")     // [Upload]
```

An `Upload` has `size`, `sha256`, `givenName`, `givenType` and `read { reader in … }`. The names begin with *given* because the browser chose them. **Never use `givenName` as a path**, and never believe `givenType`.

The temporary files are deleted when the handler ends, however it ends. To keep one, give it to a store.

### Refused before it is sent

Middleware runs before the body is read. So a guard on the group answers 401 to a stranger who wants to send a gigabyte, and the server never takes it:

```finch,ignore
routes.group("/birds") { birds in
    birds.use(auth.RequireUser.new()).upload("/{id}/photo", limits: photos) { req, form in … }
}
```

### Keeping files

```finch,ignore
let files = wisp_files.Folder.open("uploads")?
let files = wisp_files.S3.new(bucket: "birds", region: "eu-west-1", keys: keys)
let files = wisp_files.InMemory.new()                 // for tests

let kept = files.keep(photo, as: .image)?             // .err(.wrongType) if it is no picture
files.address(of: kept.name, lastingSeconds: 300)?    // a signed address
files.delete(kept.name)?
```

`keep` looks at the first bytes of the file to learn what it is. The name is random, with an ending that fits what was found. Save `kept.name` in your row.

**The file first, then the row.** A crash in between leaves a file that nobody names, which costs space. The other way round leaves a row without its file, which is an error for a visitor. Delete in the opposite order, with a job of `wisp_queue` in the same transaction as the row.

## Reference-level explanation

### Standard library: reading a body in pieces

`HttpHandler` already has `upgrade`, a method with a default for requests that need something else. This is another one:

```finch,ignore
pub enum BodyUse {
    /// Read it all before `handle`. Nil means the server's own limit.
    case collect(atMost: Int?)
    /// Give it to `handle(_:body:)` as it arrives.
    case stream(atMost: Int)
}

pub trait HttpHandler: Send {
    func handle(_ request: Request) -> Response
    func upgrade(_ request: Request) -> UpgradeReply? { nil }

    /// Asked once the headers are there. `request.body` is empty.
    func bodyUse(_ request: Request) -> BodyUse { .collect(atMost: nil) }
    func handle(_ request: Request, body: BodyReader) -> Response { self.handle(request) }
}
```

- Existing handlers behave as before. `.collect(atMost:)` alone gives every route a limit of its own, which helps without any uploads.
- `BodyReader` exists: the client reads responses with it. It belongs to one task and ends with the call.
- **An early answer.** If the handler returns before the end, the server sends the answer, then reads and drops a little more before it closes. Otherwise the client may see a broken connection instead of the 401. The amount is a constant in the server, to be found by trying browsers.
- **`Expect: 100-continue`.** The server sends the `100` on the first `read`. So `curl` does not send a file that is refused.
- **Time.** `readTimeoutMs` goes on applying while the body is read. It now allows 500 bytes a second, at which 1 GiB takes 25 days. So `stream` also needs a limit for the whole time, which `UploadLimits` sets.

### Standard library: `http.MultipartReader`

The other half, `http.MultipartForm`, which writes such a body for a client, is there already.

```finch,ignore
let parts = http.MultipartReader.over(body, contentType: type, limits: limits)?
while let part = parts.next()? {
    print(part.name, part.filename ?? "")   // and part.headers
    part.read(65_536)?                      // a ByteReader over this part only
}
```

- `next` skips what is left of the part before.
- It holds one chunk and one boundary in memory, whatever the size of the file.
- **Everything counts.** `limits` has the number of parts, the bytes of the headers of each part, and all bytes together, headers and anything before the first boundary included. See *Prior art* for why.
- A form that ends without its last boundary is an error, so half a file never counts as whole.

### `wisp`: `Routes.upload`

- `Kernel` finds the route when the headers are there and answers `bodyUse`. Every other route gets `.collect`, with a limit that `Routes.accepting(bytes:)` sets for a group.
- The route's middleware runs with a request whose body has not been read. `req.text()`, `req.json()` and `req.form()` are errors there, not empty.
- Text fields stay in memory, at most 64 KiB each and 256 KiB together. Files are written to one temporary folder for each request, which is removed on every way out, also after an error or when the task is cancelled.
- A file field that nobody filled in arrives as an empty part with an empty name. It makes no file, and `form.file` is nil.
- Defaults: 100 parts, 10 MiB for each file, 50 MiB in all, 10 minutes. Beyond them the answer is 413, or 408 for the time.

**The token.** `Csrf` cannot see the field before the body is read. So it leaves its check in the request, and `upload` carries it out: `_csrf` has to come before the first file, or the answer is 403 and nothing was written. If no `upload` route follows, `Csrf` refuses multipart as it does today. There is no way to skip the check by accident, because `upload` runs it before it calls the handler, and only `upload` can read the body.

**`Idempotency`** compares bodies, so it refuses `upload` routes when the program starts. **`Timeout`** includes the time that the upload takes.

### `wisp_files`

```finch,ignore
pub trait FileStore: Send {
    func keep(_ upload: any Contents, as kind: FileKind) -> Result<KeptFile, FileError>
    func read<T>(_ name: String, _ body: (KeptFile, any io.ByteReader) -> T) -> Result<T, FileError>
    func address(of name: String, lastingSeconds: Int) -> Result<String, FileError>
    func delete(_ name: String) -> Result<Void, FileError>       // a missing file is fine
}
```

- **It does not know `wisp`.** `Contents` has a size and gives a reader, so files from an import can be kept too. That follows the other crates.
- **`Folder`** uses `fs.openRoot`, so no name can leave the folder. It writes under another name and then renames, so nobody reads half a file. `address` is signed and answered by a route that the crate offers.
- **`S3`** sends one signed `PUT`. The length and the SHA-256 that this needs are known, since the file is in the temporary folder. S3 takes at most 5 GB that way *(from memory)*.
- **Serving.** Pictures, sound and PDF are shown, and anything else is downloaded (`Content-Disposition: attachment`). `nosniff` is always set. HTML and SVG are never shown, since they can run scripts as your site.

**Large files out** are not solved here: a `Response` holds all its bytes. With S3 the browser fetches them there. With a folder, `Folder` refuses to answer above 64 MiB, as `StaticFiles` does.

## Drawbacks

- The first part is in another repository, and nothing works without it.
- A file is written twice, to the temporary folder and to the store. The temporary folder needs room for all uploads at once: the limit for one request times the requests at a time.
- `Routes.upload` is a second kind of route.
- A page has to put `_csrf` first. `form.upload` can check that when it is drawn.

## Rationale and alternatives

- **Do nothing.** A script can send the file as the plain body, as `folio` does. That needs JavaScript, one request for each file and enough memory.
- **Take the form apart in memory**, with `req.multipart()`. One day of work and no change to the standard library. It would suit forms with small pictures. But it keeps the 8 GB, the whole gigabyte before the 401, and the single limit. The API would change again later.
- **All in `wisp`.** Impossible: the body has been read before `wisp` is called.
- **Hand the parts to the handler as they arrive**, without a temporary folder. Saves writing twice. But then a file can be stored before the field after it turns out to be wrong, and every handler has to clean up. `http.MultipartReader` is there for whoever needs that.
- **Send files from the browser to S3 directly.** Best for very large files, needs JavaScript, and nobody has checked the file. A later addition.

## Prior art

| System | What it does | What it teaches |
| --- | --- | --- |
| **Go** | [`NextPart` for a stream, `ReadForm(maxMemory)`](https://pkg.go.dev/mime/multipart#Reader.ReadForm) for a finished form, with files on disk. The reader is in the standard library | The same two layers. But [the limits came later](https://www.rapid7.com/db/vulnerabilities/cve-2022-41725/), and the disk still has none by default |
| **Vapor** | [Collects 16 KB by default](https://docs.vapor.codes/basics/routing/#body-streaming), and each route can say `.collect(maxSize:)` or `.stream` | The model for `BodyUse` |
| **Django** | [2.5 MB in memory, then a temporary file](https://docs.djangoproject.com/en/5.2/ref/settings/), at most 100 files and 1,000 fields | Numbers from long practice |
| **Plug** (Elixir) | [CVE-2026-56814](https://nvd.nist.gov/vuln/detail/CVE-2026-56814): the bytes of part headers were not counted, and each empty file made a temporary file | Count everything. An empty file makes none |
| **python-multipart** | [CVE-2024-53981](https://advisories.gitlab.com/pypi/python-multipart/CVE-2024-53981/): much work for bytes before the first boundary and after the last | Count those too, and never go through them one by one |
| **Laravel** | [Warns of `getClientOriginalName`](https://laravel.com/docs/12.x/filesystem#other-uploaded-file-information), and has `temporaryUrl` for the disk and S3 | Put the warning into the name: `givenName` |
| **Rails** | [Looks at the bytes for the type](https://guides.rubyonrails.org/active_storage_overview.html#attaching-file-io-objects), shows pictures and PDF, and [downloads HTML and SVG](https://guides.rubyonrails.org/configuring.html#config-active-storage-content-types-to-serve-as-binary) | The same rules here |

## Verification

- `MultipartReader`: what `MultipartForm` writes comes back, with the input cut at every possible place. Random damage is an error and never a trap. Forms saved from Chrome, Firefox and Safari.
- Each limit has a test with one byte too many. Memory stays level for 1 GiB, measured.
- A stranger who sends 1 GiB to a guarded route gets a 401, and the server read less than 1 MiB.
- After an upload that is cancelled, cut off or refused, the temporary folder is empty.
- No `_csrf`, a wrong one, and one after the file: 403, and nothing was written.
- One set of tests for every `FileStore`. S3 runs against a local server, and the signature against Amazon's published examples.

**What would stop it:** if browsers show a broken connection instead of the early 401, the advantage over reading everything is smaller than claimed. Try that first.

## Plan

1. *Standard library:* `bodyUse` and the early answer, tried with real browsers. Useful alone, for a limit on each route.
2. *Standard library:* `MultipartReader`.
3. *`wisp`:* `Routes.upload`, `Csrf`, and `form.upload` in `html`.
4. *`wisp_files`:* the trait, `Folder` and `InMemory`. The starter keeps a photo of each bird.
5. *`wisp_files`:* `S3`.

## Unresolved questions

1. **Should `BodyUse` and `MultipartReader` go into the standard library?** Recommended: yes, both. The first can be nowhere else, and the second completes what is there.
2. **Should the standard library send large replies in pieces at the same time?** Recommended: as an RFC of its own, but designed together. It touches the same code.
3. **Is a temporary folder right for every upload?** Recommended: yes. One rule is easier to rely on than a threshold.

## What was checked

- **Run:** the wrong answer of `req.form()`. Searching 64 MiB in chunks of 64 KiB for one byte: 159 ms with `firstIndex(of:)`, 632 ms with a loop in Finch (Apple M5 Max, one run). So taking a form apart costs little beside the network, if it searches with `firstIndex`.
- **Read:** `http/server.finch`, `http1.finch`, `upgrade.finch` and `upload_body.finch`, and the linked pages, some only as search results. The 8 GB and the 25 days are calculated.
- **Not tested:** how browsers take an early answer, and anything with S3.

## What was built

The library half is `HttpHandler.begin` with `Intake`, and `http.MultipartReader`, as [RFC 0011](0011-answers-in-pieces.md) says. The rest is `Routes.upload` in `upload.finch`, and `wisp_files`. Otherwise than above:

- **There is no token**, and so no rule about what comes first in the form. `Csrf` is gone, and `SameOrigin` decides from the headers.
- **A file that is too large is a wrong field of the form, not a 413.** The first version answered 413, and a photo of 12 MB cost a visitor everything they had typed. Now the rest of the form is read, up to the limit of the whole, and `form.fields.read` reports the file with the other mistakes. `form.file("photo")?` is a 422 then, so that it is never taken for "no file chosen".
- **`form.fields` is a `SentForm`**, instead of `form.text(…)`, so a form with files is read and refused like any other. `form.required("photo")?` is there as well.
- **`html.Form.post` sets `enctype` itself** when a file field stands in the form, so there is no `form.upload`. Forgetting it would send the name of the file without the file.
- **`wisp_files` depends on `wisp`.** The example above needs `files.keep(…).orAbort()`, and only a package that knows `wisp` can give its errors a status.
- **A store takes a path and not `Contents`.** `keep(path:as:)` is for files from anywhere else.
- **`files.answer(name, for: req)` is the whole route for a file**, with every store. S3 answers with a redirect to an address that works for five minutes. `address` is only for S3, since `SignedUrls` does it for a folder.
- **`read` gives pieces to a closure**, since a reader of a reply may not leave the block that opened it.
- **The limits** have defaults for everything, `within` for the time and `waiting(in:)` for the folder.
- **`Folder` opens files by path**, because `fs.Root.openFile` is not there yet. Only names that a store could have made get that far.

### What was checked

- **Memory:** 1 GiB by `curl` took 2.4 s, with the hash. The server had 9.6 MB before and 11.7 MB after. Four uploads of 300 MB at once: 13.0 MB. (Apple M5 Max, release build, other programs running.)
- **What would have stopped it did not happen.** Chrome and Firefox show the page of the early 401 for a file of 300 MB, after 0.6 and 0.3 seconds. `curl` sent nothing of a file of 1 GiB.
- **Real forms** of Chrome and Firefox, with several files, an empty one, none chosen and a name with quotes and umlauts.
- **A form that ends at any byte but the last few** is a 400. Each limit has a test with one more. The temporary folder is empty after a success, a refusal, a failed handler, a client that is too slow and one that leaves.
- **S3:** the three published examples of Amazon, and all operations against a real server, `versitygw`, which checks signatures. Also addresses that ended or were changed, and a wrong key.
- **A project fresh from `wisp new`** with a photo for each bird, in both browsers.

**Not tried:** Amazon itself, R2, Safari, a proxy before the server, a full disk, and a file above 5 GB.
