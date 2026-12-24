# Wisps beside seven frameworks

What each module does, who uses it here, what they had to work around, how Django, Drupal, Laravel, Rails, Spring Boot, Ktor (with Exposed) and Phoenix (with Ecto) do the same, and what the users of those work around. Written on 24 December 2026 at `90d5b11`.

| Part | Modules |
| --- | --- |
| [web.md](web.md) | Requests, routes, replies, errors, kernel, limits, files, caching, logs and metrics, health, sockets |
| [pages.md](pages.md) | Rules, fields, problems, `html`, forms, layouts, links, flash, languages |
| [accounts.md](accounts.md) | Passwords, sessions, tokens, guards, policies, mailed links, second factor and passkeys, keys, CSRF, headers, hosts |
| [orm.md](orm.md) | Models, keys, queries, reading, relations, writing, input, transactions, migrations, `Meter`, tests |
| [work.md](work.md) | Jobs, timetable, mail, commands, settings, testing, developing, going live |

`folio` and `roost` appear as examples of what `wisp` or Finch lacks. Improving them is not the aim.

Each part ends with its gaps in order and with what was not verified. Gaps that need a decision have an RFC, listed in [the index](../../crates/wisp/rfcs/README.md). The parts were read from code and documentation, and hardly anything in them was run. The RFCs try out what they claim.
