# wisp_files

Keeps files that people send, in a folder or in S3. The route that receives them is `Routes.upload` of `wisp`.

```finch,ignore
let photos = wisp_files.Folder.open("photos")?

let routes = wisp.Routes.new()
    .use(auth.RequireUser.new())
    .upload("/birds/{id}/photo", limits: wisp.UploadLimits.new(fileBytes: 10_485_760)) { req, form in
        let kept = photos.keep(form.required("photo")?, as: .image).orAbort()?
        // Save kept.name in your row, and then:
        return wisp.redirect(to: "/birds")
    }
    .get("/photos/{name}") { req in photos.answer(req.segment("name")?, for: req) }
```

**The store decides what must not be left to the sender.** The name is random. The type comes from the first bytes of the file, and never from its ending or from what the browser said. Pictures, sound, films and PDF are shown, and anything else is only ever saved, since an HTML page or an SVG could run scripts as your site.

## Stores

| | |
| --- | --- |
| `Folder.open("photos")` | A folder of this machine. It answers for ranges, so films can be moved forward. Several servers need a shared one |
| `s3(bucket:, region:, keys:)` | Amazon. `s3(bucket:, at:, region:, keys:)` is for other services with the same interface. Visitors are sent to an address that works for five minutes, so the bytes do not pass through your program |
| `InMemory.new()` | For tests. `names()` says what is there |

All of them are a `FileStore`, so a function that takes `F: FileStore` works with each. `address(of:lastingSeconds:)` of S3 makes an address to hand out. For a folder, `security.SignedUrls` does the same with a route.

## Rules

- **The file first, then the row.** If the program ends in between, a file is left that nobody names, which costs only space. The other way round leaves a row without its file. When you delete, delete the row first, and the file with a job of `wisp_queue` that is queued in the same transaction.
- **Whoever reaches the route gets the file.** A name cannot be guessed, but it can be passed on. Put a guard before the route, or ask the database who may see it.
- **The folder is not for `StaticFiles` or `Assets`.** They would give everything in it to everybody.
- **A page with a content policy** has to allow pictures from the address of the bucket.
- **Pictures are not unpacked.** A small file can be a picture of a billion pixels, which matters to a program that makes small copies.

## A form that comes back

A photo can be wrong like any other field:

```finch,ignore
case let .err(.wrongKind(problem)) => { return again(form.fields.refused("photo", problem)) }
```

A file above `fileBytes` needs no line at all: `form.fields.read` reports it with everything else, and `form.file("photo")?` is a 422, so it is never taken for "no file chosen". The page has to ask for the file again, since browsers let no page fill it in.

## Tests with a real S3

They run when `WISP_S3_PORT` is set. How to start a server is in [`s3_tests.finch`](src/s3_tests.finch).
