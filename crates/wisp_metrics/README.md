# wisp_metrics

Numbers that a program counts, on a page that Prometheus reads. It depends on nothing.

```finch,ignore
let lost = wisp_metrics.Counter.new("lost_packets_total", "Packets the system threw away.")
let sending = wisp_metrics.Timing.new("mail_send_seconds", "Time to hand over a letter.")
lost.add(3)
sending.took(micros: micros)

let page = wisp_metrics.Page.new([lost.family(), sending.family()]
    .appending(contentsOf: queue.families(db, prefix: "mail"))
    .appending(contentsOf: requests.families()))?
let inner = wisp.Routes.new().get("/metrics") { _ in observe.reply(page) }
```

| For | Use |
| --- | --- |
| What only goes up | `Counter`, or `CounterBy<L>` with a label. The name ends in `_total` |
| How long something took | `Timing`, or `TimingBy<L>`. You give microseconds, and the page shows seconds |
| What has a size already, such as open connections | `gauge`, or `gauges` with a label. It is asked when the page is, and nil leaves it out |

- **Pass a counter to whoever counts**, like a database handle. Copies count together. Nothing is global, so a number that is on no page is counted in silence.
- **A label is a type with a list of its values**, given when the counter is made. Each is on the page from the start, and any other value is counted as `other`. So nobody can fill the memory by inventing values. `gauges` reads its labels anew each time, and its closure must bound them itself.
- **Counting waits for nobody.** Reading is not of one moment, so the sum of a `Timing` can lack a call that its count has.
- **Mistakes in names end the start of the program**, not the first look at the page.
- **A package hands out a list of `Family`** and takes a prefix for their names, since a program can have two of it.
- **The page describes your traffic.** Keep it off the public address, for example with `Program.also(kernel, on: server)`.
