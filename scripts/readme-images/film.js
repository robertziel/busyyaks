// Films the README's browser GIFs on the demo stage (scripts/readme-images/gifs): `board` (a board at work: the lead's
// question answered, a hand-over approved) and `today` (Today → Projects → the board). Chromium's own screencast: one PNG
// per repaint with its time, written to FRAMES/<name>/ with an ffmpeg concat list; every word each step shows goes to
// RAW/<name>.txt for the private-term check. A drawn cursor (top layer, above the dialogs) shows where the operator clicks.
"use strict";

const { chromium } = require("playwright");
const fs = require("fs");
const words = require("./words.js");

const { WEB, FRAMES, RAW } = process.env;
const PAY = Number(process.env.PAY); // the lead's question
const PAGER = Number(process.env.PAGER); // the hand-over in the gate
if (!WEB || !FRAMES || !RAW || !PAY || !PAGER) throw new Error("film: WEB, FRAMES, RAW, PAY and PAGER are required");
const VIEW = { width: 1280, height: 1200 };
const BOARD = `${WEB}/projects/acme/storefront?tab=board`;
const READ_MS = 1600; // how long a step stays on screen to be read

const CURSOR = () => {
  const c = document.createElement("div");
  c.id = "film-cursor";
  c.setAttribute("popover", "manual");
  c.style.cssText =
    "position:fixed;margin:0;padding:0;border:0;background:none;overflow:visible;width:26px;height:26px;left:640px;top:400px;pointer-events:none;transition:left .5s ease,top .5s ease";
  c.innerHTML =
    '<svg width="26" height="26" viewBox="0 0 24 24"><path d="M5 2l14 11-7 1 4 7-3 1-4-7-4 5z" fill="#fff" stroke="#111" stroke-width="1.4"/></svg>';
  addEventListener("DOMContentLoaded", () => {
    document.body.append(c);
    c.showPopover();
  });
};

// the target's box once it has stopped moving (a board scrolled into view, a dialog opening): the same twice, 200 ms apart
async function settledBox(page, locator) {
  let last = null;
  for (let i = 0; i < 50; i++) {
    const r = await locator.boundingBox();
    if (!r) throw new Error("film: the target has no box");
    if (last && r.x === last.x && r.y === last.y) return r;
    last = r;
    await page.waitForTimeout(200);
  }
  throw new Error("film: the target never stopped moving");
}

async function point(page, locator) {
  await locator.scrollIntoViewIfNeeded();
  const r = await settledBox(page, locator);
  // shown again = the newest in the top layer, so above a dialog opened since
  await page.evaluate(
    ([x, y]) => {
      const c = document.getElementById("film-cursor");
      c.hidePopover();
      c.showPopover();
      c.style.left = `${x}px`;
      c.style.top = `${y}px`;
    },
    [r.x + r.width / 2, r.y + r.height / 2],
  );
  await page.mouse.move(r.x + r.width / 2, r.y + r.height / 2); // the real pointer too: what it hovers is what is drawn
  await page.waitForTimeout(700);
  const on = await locator.evaluate(
    (el, [x, y]) => el.contains(document.elementFromPoint(x, y)),
    [r.x + r.width / 2, r.y + r.height / 2],
  );
  if (!on) throw new Error("film: the drawn cursor is not on its target");
}

async function main() {
  const browser = await chromium.launch();
  const ctx = await browser.newContext({ viewport: VIEW, deviceScaleFactor: 1 });
  await ctx.addInitScript(CURSOR);
  // the stand-in agent takes no ping (collector: send is refused), so its pending line is left out of the film
  await ctx.addInitScript(() =>
    addEventListener("DOMContentLoaded", () => {
      const s = new CSSStyleSheet(); // a constructed sheet: the app's CSP refuses an inline <style>
      s.replaceSync(".kb-ping { display: none !important }");
      document.adoptedStyleSheets = [...document.adoptedStyleSheets, s];
    }),
  );
  const page = await ctx.newPage();

  async function film(name, start, ready, steps) {
    const dir = `${FRAMES}/${name}`;
    fs.mkdirSync(dir, { recursive: true });
    const frames = [];
    const seen = new Set();
    // one read at every repaint (a repaint while a read runs waits for the next one), and at every step
    let reading = null;
    const read = async () => {
      if (reading) return reading;
      reading = page.evaluate(words).then((t) => seen.add(t));
      try {
        await reading;
      } finally {
        reading = null;
      }
    };
    await page.goto(start, { waitUntil: "networkidle" });
    const skin = await page.evaluate(() => document.documentElement.dataset.skinKey);
    if (skin !== "aurora") throw new Error(`film: the stage shows skin ${skin}, not aurora (the default Appearance)`);
    await page.locator(ready).first().waitFor();
    await page.evaluate(() => document.fonts.ready);
    let failed = null;
    let off = false; // a wait the viewer need not sit through: not filmed, its time taken out
    let skipped = 0;
    const cdp = await ctx.newCDPSession(page);
    cdp.on("Page.screencastFrame", ({ data, metadata, sessionId }) => {
      cdp.send("Page.screencastFrameAck", { sessionId }).catch(() => {}); // an unacked frame stops the screencast
      if (off) return;
      frames.push([Buffer.from(data, "base64"), metadata.timestamp - skipped]);
      read().catch((e) => (failed ??= e));
    });
    await cdp.send("Page.startScreencast", { format: "png", maxWidth: VIEW.width, maxHeight: VIEW.height });
    const readNow = async () => {
      await reading; // one in flight began before this step
      await read();
    };
    const click = async (locator) => {
      await point(page, locator);
      await readNow();
      await locator.click();
    };
    const unfilmed = async (wait) => {
      const from = Date.now();
      off = true;
      await wait();
      off = false;
      skipped += (Date.now() - from) / 1000;
    };
    const pause = async (ms = READ_MS) => {
      await page.waitForTimeout(ms);
      await readNow();
    };
    await pause();
    await steps({ click, pause, unfilmed });
    await pause(2200);
    await cdp.send("Page.stopScreencast");
    await cdp.detach();
    await reading;
    if (failed) throw failed;
    if (frames.length < 10) throw new Error(`film: ${name}: only ${frames.length} frames`);
    let list = "";
    frames.forEach(([png, at], i) => {
      const file = `${String(i).padStart(5, "0")}.png`;
      fs.writeFileSync(`${dir}/${file}`, png);
      const next = i + 1 < frames.length ? frames[i + 1][1] : at + 2;
      list += `file ${file}\nduration ${Math.max(next - at, 0.01).toFixed(3)}\n`;
    });
    fs.writeFileSync(`${dir}/list.txt`, `${list}file ${String(frames.length - 1).padStart(5, "0")}.png\n`);
    fs.writeFileSync(`${RAW}/${name}.txt`, [...seen].join("\n"));
    console.log(`${name}: ${frames.length} frames`);
  }

  // the card's dialog, opened as an operator does: a click on its face
  const card = (id) => page.locator(`.kb-board .kb-card[data-id="${id}"], .kb-board [data-card="${id}"]`).first();
  const dialog = page.locator("dialog.kb-dialog[open]");
  await film("today", `${WEB}/`, ".heatmap", async ({ click, pause }) => {
    await page.mouse.move(640, 500);
    for (let i = 0; i < 4; i++) {
      await page.mouse.wheel(0, 180);
      await page.waitForTimeout(350);
    }
    await pause();
    await page.mouse.wheel(0, -1000);
    await pause(700);
    await click(page.getByRole("link", { name: "Projects", exact: true }).first());
    await page.getByText("acme/storefront").first().waitFor();
    await pause();
    await click(page.locator('a[href^="/projects/acme/storefront"]:visible').first());
    await page.locator(".kb-board .kb-card").first().waitFor();
    await pause();
  });
  // the lanes and the rail follow the agents read (every 10 s): the next step waits until they dropped what was done
  const dropped = (what) =>
    page.waitForFunction((t) => !document.body.innerText.includes(t), what, { timeout: 60000, polling: 500 });
  // the dialog closes and the lanes drop what was done before the next frame is filmed
  const closed = async (what) => {
    await page.keyboard.press("Escape");
    await dialog.waitFor({ state: "detached" });
    await dropped(what);
  };
  await film("board", BOARD, ".kb-board .kb-card", async ({ click, pause, unfilmed }) => {
    await click(card(PAY));
    await dialog.locator(".kb-q-opt").first().waitFor();
    await pause();
    await click(dialog.locator(".kb-q-opt", { hasText: "SEPA debit + iDEAL" }));
    await dialog.locator(".kb-q-opt").first().waitFor({ state: "detached" });
    await pause();
    await unfilmed(() => closed("Which payment methods ship first?"));
    await pause(900);
    await click(card(PAGER));
    await dialog.locator(".kb-approve-btn").waitFor();
    await pause();
    await click(dialog.locator(".kb-approve-btn"));
    await dialog.locator(".kb-approve-btn").waitFor({ state: "detached" });
    await pause(1200);
    await unfilmed(() => closed("PR to review"));
    // the approved card where the README says it is: in Ready to merge, in view
    const ready = page.locator(`.kb-col[data-col="ready"] .kb-card[data-id="${PAGER}"]`);
    await ready.scrollIntoViewIfNeeded();
    await settledBox(page, ready);
    const seen = await ready.evaluate((el) => {
      const r = el.getBoundingClientRect();
      const x = r.x + r.width / 2;
      const y = r.y + 20;
      return el.contains(document.elementFromPoint(x, y));
    });
    if (!seen) throw new Error("film: the approved card is not in view in Ready to merge");
    await pause();
  });
  await browser.close();
}

main().catch((e) => {
  console.error(e.message);
  process.exit(1);
});
