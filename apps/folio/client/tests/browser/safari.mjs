// The scenarios in Safari. Remote control has to be allowed once, which asks for
// an administrator's password:
//   sudo safaridriver --enable
// Safari allows one automated session, without profiles. So the first person in
// a scenario uses Safari and everyone else uses headless Chrome beside it.
import { Unsupported, World } from "./harness.mjs";
import { DrivenPage, Driver } from "./webdriver.mjs";

const inSafari = "safari";

export class SafariWorld extends World {
  static together = 1;

  async browse() {
    await super.browse();
    this.driver = await Driver.start(process.env.SAFARIDRIVER ?? "/usr/bin/safaridriver", JSON.parse(process.env.SAFARI_CAPABILITIES ?? `{ "browserName": "safari" }`))
      .catch((error) => { throw new Error(`Safari cannot be automated. Has "sudo safaridriver --enable" been run once? ${error.message}`); });
    this.taken = false;
  }

  async person() {
    if (this.taken) return super.person();
    this.taken = true;
    return inSafari;
  }

  async crash() { throw new Unsupported("Safari cannot be stopped and started with the same data"); }

  async open(path, person, options = {}) {
    if (person !== inSafari) return super.open(path, person, options);
    if (options.before) throw new Unsupported("Safari cannot run a script ahead of the page's own");
    const page = await DrivenPage.open(this, this.driver, options.base);
    page.person = person;
    await page.look(options);
    await page.go(path);
    return page;
  }

  async end() {
    await this.driver?.end();
    await super.end();
  }
}
