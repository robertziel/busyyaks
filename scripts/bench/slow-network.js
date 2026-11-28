// The slow-network benchmark (scripts/bench/slow-network): every route, cold cache, under DevTools' network presets.
// Per route: first contentful paint, load, network quiet, the bytes on the wire, the requests, and (IDLE_S) what the
// open page's polls move in IDLE_S seconds; a screenshot every 3 s while it loads (what the user sees) + the final one.
const { chromium } = require("playwright");
const fs = require("fs");

const WEB = process.env.WEB;
const OUT = process.env.OUT;
const IDLE_S = Number(process.env.IDLE_S || 0);
// Chrome DevTools' presets (latency in ms, throughput in bytes/s)
const PROFILES = {
  fast3g: {
    latency: 562.5,
    downloadThroughput: ((1.6 * 1024 * 1024) / 8) * 0.9,
    uploadThroughput: ((750 * 1024) / 8) * 0.9,
  },
  slow3g: { latency: 2000, downloadThroughput: ((500 * 1024) / 8) * 0.8, uploadThroughput: ((500 * 1024) / 8) * 0.8 },
};
const ROUTES = process.env.ROUTES.split(",");
const profiles = process.env.PROFILES.split(",").map((p) => {
  if (!PROFILES[p]) throw new Error(`unknown profile ${p} (one of ${Object.keys(PROFILES).join(", ")})`);
  return [p, PROFILES[p]];
});

async function measure(browser, name, cond, route) {
  const ctx = await browser.newContext({ viewport: { width: 1280, height: 800 } });
  const page = await ctx.newPage();
  const cdp = await ctx.newCDPSession(page);
  await cdp.send("Network.enable");
  await cdp.send("Network.setCacheDisabled", { cacheDisabled: true });
  await cdp.send("Network.emulateNetworkConditions", { offline: false, ...cond });
  const m = { bytes: 0, reqs: 0, idleBytes: 0, idleReqs: 0, failed: [], counting: false };
  cdp.on("Network.requestWillBeSent", () => m.reqs++);
  cdp.on("Network.loadingFinished", (e) => {
    m.bytes += e.encodedDataLength;
    if (m.counting) {
      m.idleBytes += e.encodedDataLength;
      m.idleReqs++;
    }
  });
  cdp.on("Network.loadingFailed", (e) => m.failed.push(e.canceled ? "canceled" : e.errorText));
  const tag = `${name}${route.replace(/[^a-z0-9]+/gi, "_")}`;
  const t0 = Date.now();
  const timer = setInterval(() => {
    const s = String(Math.round((Date.now() - t0) / 1000)).padStart(2, "0");
    page.screenshot({ path: `${OUT}/${tag}-${s}s.png` }).catch(() => undefined);
  }, 3000);
  let error = null;
  try {
    await page.goto(WEB + route, { waitUntil: "load", timeout: 120000 });
  } catch (e) {
    error = e.message.split("\n")[0];
  }
  const load = Date.now() - t0;
  await page.waitForLoadState("networkidle", { timeout: 90000 }).catch(() => undefined);
  const quiet = Date.now() - t0;
  clearInterval(timer);
  m.counting = true;
  if (IDLE_S) await page.waitForTimeout(IDLE_S * 1000);
  m.counting = false;
  const fcp = await page.evaluate(() => performance.getEntriesByName("first-contentful-paint")[0]?.startTime ?? null);
  await page.screenshot({ path: `${OUT}/${tag}-final.png` });
  await ctx.close();
  return {
    profile: name,
    route,
    fcp_ms: fcp && Math.round(fcp),
    load_ms: load,
    quiet_ms: quiet,
    kb: Math.round(m.bytes / 1024),
    requests: m.reqs,
    idle_s: IDLE_S,
    idle_kb: Math.round(m.idleBytes / 1024),
    idle_requests: m.idleReqs,
    failed: m.failed,
    error,
  };
}

(async () => {
  const browser = await chromium.launch();
  const rows = [];
  for (const [name, cond] of profiles)
    for (const route of ROUTES) {
      rows.push(await measure(browser, name, cond, route));
      console.log(JSON.stringify(rows.at(-1)));
    }
  fs.writeFileSync(`${OUT}/results.json`, JSON.stringify(rows, null, 1) + "\n");
  await browser.close();
})().catch((e) => {
  console.error(e);
  process.exit(1);
});
