// Plays the terminal recordings (terminal.rb's *.cast) in xterm.js and captures them frame by frame for the README GIFs
// (scripts/readme-images/gifs): CASTS/<name>.cast → FRAMES/<name>/*.png + an ffmpeg concat list, the recording's text →
// RAW/<name>.txt. Real time, but for output that ran longer than LONG_S: it plays in LONG_S, its factor shown (×N).
"use strict";

const { chromium } = require("playwright");
const fs = require("fs");
const path = require("path");
const schedule = require("./schedule.js");

const { CASTS, FRAMES, RAW } = process.env;
const NAMES = ["install", "start"];
if (!CASTS || !FRAMES || !RAW) throw new Error("play: CASTS, FRAMES and RAW are required");
const FPS = 8;
const LONG_S = 5;
const HOLD_S = 3; // the last screen

async function main() {
  const root = path.dirname(require.resolve("@xterm/xterm/package.json"));
  const browser = await chromium.launch();
  for (const name of NAMES) {
    const [head, ...rows] = fs.readFileSync(`${CASTS}/${name}.cast`, "utf8").trim().split("\n").map(JSON.parse);
    const { out, fast } = schedule(
      rows.map(([at, , text]) => [at, text]),
      LONG_S,
    );
    const page = await browser.newPage({ viewport: { width: 1200, height: 800 } });
    await page.setContent(
      '<body style="margin:0;background:#111216"><div id=x style="box-sizing:border-box;height:34px;padding:6px 14px;text-align:right;font:600 15px monospace;color:#f5b83d"></div><div id=t style="padding:0 14px 14px;width:max-content"></div>',
    );
    await page.addStyleTag({ path: `${root}/css/xterm.css` });
    await page.addScriptTag({ path: `${root}/lib/xterm.js` });
    const box = await page.evaluate(
      ({ cols, rows: lines }) => {
        window.term = new Terminal({
          cols,
          rows: lines,
          fontSize: 17,
          fontFamily: "monospace",
          theme: {
            background: "#111216",
            foreground: "#e6e8ee",
            blue: "#7aa2f7",
            brightBlack: "#9aa1b1",
            green: "#73d17a",
            cyan: "#5cc8d7",
          },
        });
        window.term.open(document.getElementById("t"));
        const r = document.getElementById("t").getBoundingClientRect();
        return { width: Math.ceil(r.width), height: Math.ceil(r.bottom) };
      },
      { cols: head.width, rows: head.height },
    );
    await page.setViewportSize(box);
    const dir = `${FRAMES}/${name}`;
    fs.mkdirSync(dir, { recursive: true });
    // every screen as drawn (wrapped lines joined, no escapes): what the private-term check reads
    const shown = new Set();
    const end = out[out.length - 1][0];
    let i = 0;
    let list = "";
    const last = Math.ceil(end * FPS);
    for (let f = 0; f <= last; f++) {
      const t = f / FPS;
      let text = "";
      while (i < out.length && out[i][0] <= t) text += out[i++][1];
      const speed = fast.find(([a, b]) => t >= a && t <= b);
      await page.evaluate(
        ([chunk, label]) => {
          const x = document.getElementById("x");
          x.textContent = label;
          return new Promise((done) => window.term.write(chunk, () => requestAnimationFrame(() => done())));
        },
        [text, speed ? `×${Math.round(speed[2])}` : ""],
      );
      const file = `${String(f).padStart(5, "0")}.png`;
      shown.add(
        await page.evaluate(() => {
          const b = window.term.buffer.active;
          let text = "";
          for (let y = 0; y < b.length; y++) {
            const line = b.getLine(y);
            text += (line.isWrapped ? "" : "\n") + line.translateToString(true);
          }
          return text;
        }),
      );
      await page.screenshot({ path: `${dir}/${file}` });
      list += `file ${file}\nduration ${f === last ? HOLD_S : 1 / FPS}\n`;
    }
    fs.writeFileSync(`${dir}/list.txt`, `${list}file ${String(last).padStart(5, "0")}.png\n`);
    fs.writeFileSync(`${RAW}/${name}.txt`, [...shown].join("\n"));
    console.log(`${name}: ${last + 1} frames, ${end.toFixed(1)} s of ${rows[rows.length - 1][0].toFixed(1)} s`);
    await page.close();
  }
  await browser.close();
}

main().catch((e) => {
  console.error(e.message);
  process.exit(1);
});
