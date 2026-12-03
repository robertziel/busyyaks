// The README's harness GIFs (card 747): the web app used as an operator, in the board end to end's throwaway stack
// (board-e2e --film), filmed by Chromium in the same network namespace. A project page → its team-start pill
// launches the lead on this run's harness → the lead's chip opens its terminal inside the page → the real CLI starts
// and answers the scripted model (board_mock.mjs: it spawns the worker on the card). One PNG frame every FRAME_MS.
// usage (in the lab box): node film_harness.mjs <base> <web port> <frames dir>
import { createRequire } from "node:module";
import { mkdirSync, writeFileSync } from "node:fs";
import { join } from "node:path";

// playwright-core is installed globally in the lab image: an ES module import does not search there
const { chromium } = createRequire("/usr/local/lib/node_modules/")("playwright-core");
const [base, port, frames] = process.argv.slice(2);
const web = `http://127.0.0.1:${Number(port)}`;
const FRAME_MS = 250;
const SECONDS = 11;
mkdirSync(frames, { recursive: true });

const browser = await chromium.launch({ executablePath: "/usr/bin/chromium", args: ["--no-sandbox"] });
const page = await browser.newPage({ viewport: { width: 960, height: 600 }, colorScheme: "dark" });
const fail = async (why) => {
  await page.screenshot({ path: join(frames, "failed.png") });
  console.error(`FAILED film: ${why}`);
  await browser.close();
  process.exit(1);
};

// a fresh stack shows its setup screen until it is finished (as the operator would), and the lead needs a card
await page.goto(`${web}/`);
const api = (path, body) =>
  page.evaluate(
    async ([p, b]) => {
      const csrf = document.querySelector('meta[name="csrf-token"]')?.getAttribute("content") ?? "";
      const r = await fetch(p, {
        method: "POST",
        headers: { "Content-Type": "application/json", "X-CSRF-Token": csrf },
        body: JSON.stringify(b),
      });
      return [r.status, await r.json().catch(() => ({}))];
    },
    [path, body],
  );
let [status] = await api("/api/setup/complete", {});
if (status !== 200) await fail(`setup/complete ${status}`);
for (let i = 0; i < 60; i++) {
  const r = await page.request.get(`${web}/api/projects/demo/board`);
  if (r.ok()) break;
  await page.waitForTimeout(500);
}
let card;
[status, card] = await api("/api/projects/demo/board", { title: "Add a health check endpoint", column: "todo" });
if (status !== 201) await fail(`card ${status}`);
writeFileSync(join(base, "mock/card"), String(card.card.id));

await page.goto(`${web}/projects/demo?tab=board`);
// the stack's own Appearance (a fresh one: Aurora, the default — card 763): filmed only in it, never set here
const skin = await page.evaluate(() => document.documentElement.dataset.skinKey);
if (skin !== "aurora") await fail(`the page shows skin ${skin}, not aurora (the default Appearance)`);
const pill = page.locator('[data-type="lead"] .ak-launch-main');
await pill.waitFor({ timeout: 30_000 }).catch(() => fail("no launch pill for the lead"));
await page.waitForTimeout(1500); // the board's own reads (its banners) land after the pill
// a fresh stack: the writer reads the repo's .busyyaks/ on its sync pass (every writer_sync_seconds, 30) — filmed once
// the page no longer says it has not
const banner = page.getByText("the writer has not read");
for (let i = 0; i < 24 && (await banner.count()); i++) {
  await page.waitForTimeout(5000);
  await page.reload();
  await pill.waitFor({ timeout: 30_000 });
  await page.waitForTimeout(1500);
}
if (await banner.count()) await fail("the writer never read the demo repo");

let n = 0;
const shot = async () => page.screenshot({ path: join(frames, `${String(n++).padStart(4, "0")}.png`) });
const hold = async (ms) => {
  for (let t = 0; t < ms; t += FRAME_MS) {
    await shot();
    await page.waitForTimeout(FRAME_MS);
  }
};

await hold(1000);
await pill.hover();
await hold(500);
await pill.click();
// the launch answers once the session is up (the launcher's start checks): frames while it starts
const chip = page.locator("[data-chip]").first();
for (let i = 0; i < 240 && !(await chip.isVisible()); i++) await hold(FRAME_MS);
if (!(await chip.isVisible())) await fail("no session chip after the launch");
await hold(750);
await chip.click();
await page.locator(".xterm").first().waitFor({ timeout: 20_000 }).catch(() => fail("no terminal opened"));
await hold(SECONDS * 1000);
await browser.close();
console.log(`film: ${n} frames`);
