// Three folio servers that know each other only through proxies, so a test can
// cut any of the links, and one address for users that can be moved from server
// to server, as a load balancer would.
import { execFileSync, spawn } from "node:child_process";
import { mkdtempSync, readFileSync } from "node:fs";
import { connect, createServer } from "node:net";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { createServer as createSecureServer } from "node:tls";
import { until, World } from "./harness.mjs";

// Passes bytes on. While `cut` it neither closes anything nor lets anything
// through, which is how a broken network looks from either end.
class Proxy {
  static async to(port, secure) {
    const proxy = new Proxy();
    Object.assign(proxy, { port, cut: false, pairs: new Set() });
    const accept = (inner) => proxy.join(inner);
    proxy.server = secure ? createSecureServer(secure, accept) : createServer(accept);
    await new Promise((done) => proxy.server.listen(0, "127.0.0.1", done));
    proxy.address = `127.0.0.1:${proxy.server.address().port}`;
    return proxy;
  }

  join(inner) {
    const outer = connect(this.port, "127.0.0.1");
    const pair = [inner, outer];
    this.pairs.add(pair);
    for (const [from, to] of [[inner, outer], [outer, inner]]) {
      from.on("data", (data) => to.write(data));
      from.on("error", () => {});
      from.on("close", () => { to.destroy(); this.pairs.delete(pair); });
      if (this.cut) from.pause();
    }
  }

  set(cut) {
    this.cut = cut;
    for (const pair of this.pairs) for (const each of pair) cut ? each.pause() : each.resume();
  }

  // Send new connections elsewhere and end the old ones.
  move(port) {
    this.port = port;
    for (const pair of this.pairs) for (const each of pair) each.destroy();
  }

  end() {
    this.server.close();
    for (const pair of this.pairs) for (const each of pair) each.destroy();
  }
}

// A certificate that only `--peer-ca-file` makes acceptable.
const certificate = (work) => {
  const [key, cert, authorityKey, authority, request, extensions] = ["key.pem", "cert.pem", "ca-key.pem", "ca.pem", "request.pem", "extensions"].map((name) => join(work, name));
  const openssl = (...args) => execFileSync("openssl", args, { stdio: "ignore" });
  const fresh = ["-newkey", "rsa:2048", "-nodes"];
  openssl("req", "-x509", "-sha256", ...fresh, "-keyout", authorityKey, "-out", authority, "-days", "2", "-subj", "/CN=folio test authority");
  openssl("req", ...fresh, "-keyout", key, "-out", request, "-subj", "/CN=127.0.0.1");
  execFileSync("sh", ["-c", `printf 'subjectAltName=IP:127.0.0.1\nbasicConstraints=critical,CA:FALSE\n' > "$0"`, extensions]);
  openssl("x509", "-req", "-sha256", "-in", request, "-CA", authority, "-CAkey", authorityKey, "-CAcreateserial", "-out", cert, "-days", "2", "-extfile", extensions);
  return { key: readFileSync(key), cert: readFileSync(cert), authority };
};

export class Cluster extends World {
  async begin() {
    Object.assign(this, { work: mkdtempSync(join(tmpdir(), "folio-cluster-")), problems: [], waiting: new Map(), listeners: new Map(), calls: 0, nodes: [], links: new Map() });
    const secure = certificate(this.work);
    const first = 20000 + Math.floor(Math.random() * 30000);
    this.nodes = [0, 1, 2].map((index) => ({ index, port: first + index * 2, inner: first + index * 2 + 1, authority: secure.authority }));
    for (const node of this.nodes) node.base = `http://127.0.0.1:${node.port}`;
    for (const from of this.nodes) {
      for (const to of this.nodes) {
        // One link goes through TLS, as it would across an open network.
        if (from !== to) this.links.set(`${from.index}${to.index}`, await Proxy.to(to.inner, from.index === 0 && to.index === 2 ? secure : undefined));
      }
    }
    this.front = await Proxy.to(this.nodes[0].port);
    this.base = `http://${this.front.address}`;
    await Promise.all(this.nodes.map((node) => this.launch(node)));
    await this.settled();
    await this.browse();
  }

  async launch(node) {
    const peers = this.nodes.filter((each) => each !== node).flatMap((each) => {
      const { address } = this.links.get(`${node.index}${each.index}`);
      return ["--peer", node.index === 0 && each.index === 2 ? `wss://${address}` : address];
    });
    const args = ["--listen", `127.0.0.1:${node.port}`, "--node-address", `127.0.0.1:${node.inner}`, "--database", join(this.work, `${node.index}.sqlite`), "--peer-ca-file", node.authority, ...peers];
    node.log = "";
    node.process = spawn("target/debug/folio", args, { stdio: ["ignore", "pipe", "pipe"], env: { ...process.env, FOLIO_CLUSTER_SECRET: "a secret for the tests of the cluster" } });
    for (const stream of [node.process.stdout, node.process.stderr]) stream.on("data", (data) => { node.log += data; });
    await until("a server", async () => (await fetch(`${node.base}/login`)).ok, 20000);
  }

  // Resolves with the exit code.
  stop(node, signal) {
    return new Promise((done) => { node.process.once("exit", done); node.process.kill(signal); });
  }

  peers(node) { return fetch(`http://127.0.0.1:${node.inner}/peers`).then((reply) => reply.json()); }

  // Every running server has everything that the other running ones have.
  settled(nodes = this.nodes) {
    return until("the servers to agree", async () => {
      for (const node of nodes) {
        if (!(await fetch(`http://127.0.0.1:${node.inner}/readyz`)).ok) return false;
        const known = (await this.peers(node)).filter((peer) => peer.connected);
        if (known.length < nodes.length - 1 || known.some((peer) => peer.waiting)) return false;
      }
      return true;
    }, 45000);
  }

  // Cut or mend both links between two servers.
  separate(a, b, cut = true) {
    for (const key of [`${a.index}${b.index}`, `${b.index}${a.index}`]) this.links.get(key).set(cut);
  }

  async end() {
    for (const node of this.nodes ?? []) if (node.process?.exitCode === null && node.process.signalCode === null) node.process.kill("SIGKILL");
    for (const proxy of [...(this.links?.values() ?? []), this.front]) proxy?.end();
    await super.end();
  }
}
