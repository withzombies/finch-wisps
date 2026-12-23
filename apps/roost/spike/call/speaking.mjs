// Several real pages, one after the other speaks. Says how long each switch took, how
// late pictures are, how long nothing new was shown and how much sound was made up.
//
//   node speaking.mjs [pages] [turns]
//   ./rough.sh [pages] [turns] '{"0":{"down":"loss 5%","up":"loss 5%"}}'
//
// The second is for Linux. It gives every page a network of its own and spoils the
// lines that are named, with the words of `tc netem`.
import { spawn, execFileSync } from "node:child_process";
import { launch, sleep } from "./chrome.mjs";
const pages = Number(process.argv[2] ?? 4), turns = Number(process.argv[3] ?? 6), rough = process.argv[4] && JSON.parse(process.argv[4]);
const host = rough ? "10.9.0.1" : "127.0.0.1", site = `http://${host}:8099/`;
const at = (list, p) => list.toSorted((a, b) => a - b)[Math.min(list.length - 1, Math.floor(list.length * p))];
const run = (line) => execFileSync("sh", ["-c", line], { stdio: ["ignore", "pipe", "inherit"] }).toString();
const children = [];

// Every page behind a cable of its own. Returns what to put before its command.
const cable = async (n) => {
  const holder = spawn("unshare", ["-n", "sleep", "600"]); children.push(holder); await sleep(200);
  const inside = `nsenter -t ${holder.pid} -n`;
  run(`ip link add v${n} type veth peer name eth0 netns ${holder.pid} && ip link set v${n} master br0 up && ${inside} ip link set lo up && ${inside} ip addr add 10.9.0.${10 + n}/24 dev eth0 && ${inside} ip link set eth0 up`);
  const { down, up } = { ...rough.all, ...rough[n] };
  if (down) run(`tc qdisc add dev v${n} root netem ${down}`);
  if (up) run(`${inside} tc qdisc add dev eth0 root netem ${up}`);
  return inside.split(" ");
};

if (rough) run(`ip link set lo up && ip link add br0 type bridge && ip addr add ${host}/24 dev br0 && ip link set br0 up`);
const server = spawn("target/release/call", [`${host}:8099`, `${host}:0`], { stdio: ["ignore", process.env.LOUD ? "inherit" : "ignore", "inherit"] });
server.on("exit", (code, signal) => signal !== "SIGTERM" && console.log("THE SERVER ENDED", code, signal));
await sleep(500);
const browsers = rough ? await Promise.all((await Array.fromAsync({ length: pages }, (_, n) => cable(n))).map((before) => launch(site, before))) : [await launch(site)];
let failed = false;
try {
  const all = await Promise.all(Array.from({ length: pages }, (_, n) => browsers[n % browsers.length].open()));
  await Promise.all(all.map((page, me) => page(`join(${me}, 4)`)));
  await sleep(6000);
  const before = await Promise.all(all.map((page) => page("numbers()")));
  const began = [];
  for (let n = 0; n < turns; n++) {
    await Promise.all(all.map((page, me) => page(`speak(${me === n % pages})`)));
    began.push([Date.now(), n % pages]); await sleep(3000);
  }
  for (const [me, page] of all.entries()) {
    const [large] = await page("logs"), numbers = await page("numbers()"), took = [], missed = [], gaps = [];
    for (const [n, [when, who]] of began.entries()) {
      if (who === me) continue;
      const first = large.find(([t, seen]) => t >= when && seen === who && (n + 1 === turns || t < began[n + 1][0]));
      if (first) took.push(first[0] - when); else missed.push(who);
    }
    const during = large.filter(([t]) => t >= began[0][0]), late = during.map((each) => each[2]);
    for (let i = 1; i < during.length; i++) gaps.push(during[i][0] - during[i - 1][0]);
    const a = numbers.audio, b = before[me].audio, wide = [...new Set(during.map((each) => each[3]))];
    console.log(`page ${me}: switch ${at(took, 0.5)} ms, slowest ${Math.max(...took)}${missed.length ? `, NEVER SAW ${missed}` : ""} | picture late ${at(late, 0.5)} ms, 99% ${at(late, 0.99)}, longest pause ${Math.max(...gaps)}, wide ${wide.join(",")} | sound made up ${(100 * (a.concealed - b.concealed) / (a.samples - b.samples)).toFixed(1)}%, packets lost ${a.lost - b.lost} of ${a.packets - b.packets} | whole pictures asked ${numbers.video.map((v) => v.plis).join("/")} | sends ${Object.entries(numbers.sent).sort().map(([k, v]) => `${k}:${v.fps ?? 0}${v.why === "none" ? "" : " " + v.why}`).join(" ")}`);
    if (missed.length) failed = true;
  }
} finally { await Promise.all(browsers.map((each) => each.close())); server.kill("SIGTERM"); for (const each of children) each.kill("SIGKILL"); }
process.exit(failed ? 1 : 0);
