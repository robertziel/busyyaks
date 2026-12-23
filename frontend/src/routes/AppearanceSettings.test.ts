// @vitest-environment happy-dom
// Settings → Appearance (card #752) over a stub skin.js and server: the grid is the server's skins of the moment (one
// added since the page loaded is there, and handed to skin.js — audit m10); every saved name no skin has any more is
// listed with Forget, a save of its own without it (B1 / B2); a skin of busyyaks points at custom/skins/ for wallpapers
// (m12); a choice's result — a 409 too — is said in its own section (m13).
import { act, createElement } from "react";
import { createRoot, type Root } from "react-dom/client";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import type { AppearanceData, AppearanceDoc, Problem, SkinView } from "../lib/appearance";
import { AppearanceSettings } from "./AppearanceSettings";

const view = (key: string, label: string, source: SkinView["source"] = "busyyaks"): SkinView => ({
  key,
  label,
  base: key === "light" ? "light" : "dark",
  source,
  style: { font: "system", radius: "soft", text: "medium", glass: false },
  swatch: { "--bg": "#000" },
  backgrounds: [],
});
const SKINS = [view("light", "Light"), view("dark", "Dark"), view("reef", "Reef", "deployment")];
const DOC: AppearanceDoc = {
  skin: "light",
  font: null,
  text: null,
  density: "comfortable",
  backgrounds: { ocean: "2-dusk.png" },
};
const data = (doc: AppearanceDoc, id = 4): AppearanceData => ({
  revision: { id, author: "op", at: 1 },
  doc,
  skins: SKINS,
  fonts: { system: "system-ui" },
  texts: { medium: "14px" },
  densities: ["comfortable", "compact"],
  skins_error: null,
  skins_css: ':root[data-skin-key="reef"] { --bg: #123; }',
  styles: { files: [], error: null },
  history: [{ id, author: "op", at: 1 }],
  revisions: id,
});

let root: Root;
let host: HTMLElement;
let posted: unknown[];
let answers: { status: number; body: unknown }[];
let loaded: unknown[][];
let problems: Problem[];
let shown: { revision: number; doc: AppearanceDoc };

beforeEach(() => {
  (globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;
  const csrf = document.createElement("meta");
  csrf.name = "csrf-token";
  csrf.content = "tok";
  document.head.appendChild(csrf);
  posted = [];
  answers = [];
  loaded = [];
  problems = [{ kind: "wallpaperSkin", skin: "ocean", file: "2-dusk.png" }];
  shown = { revision: 4, doc: DOC };
  vi.stubGlobal(
    "fetch",
    vi.fn((_url: string, init?: RequestInit) => {
      if (init?.method === "POST") posted.push(JSON.parse(init.body as string));
      const a = answers.shift() ?? { status: 200, body: data(shown.doc, shown.revision) };
      return Promise.resolve(new Response(JSON.stringify(a.body), { status: a.status }));
    }),
  );
  // skin.js: only what the page asks of it (the page loaded with light, dark and auto — no reef yet)
  vi.stubGlobal("busyyaksSkin", {
    choices: ["light", "dark", "auto"],
    skins: [],
    label: (c: string) => c,
    get: () => shown.doc.skin,
    appearance: () => shown,
    problems: () => problems,
    show: (revision: number, doc: AppearanceDoc) => {
      shown = { revision, doc };
    },
    load: (...a: unknown[]) => loaded.push(a),
  });
  host = document.createElement("div");
  document.body.appendChild(host);
  root = createRoot(host);
});
afterEach(() => {
  act(() => root.unmount());
  host.remove();
  document.head.innerHTML = "";
  vi.unstubAllGlobals();
});

const settle = () =>
  act(async () => {
    for (let i = 0; i < 5; i++) await new Promise((r) => setTimeout(r, 0));
  });
const mount = async () => {
  act(() => root.render(createElement(AppearanceSettings)));
  await settle();
};
const radios = () =>
  [...host.querySelectorAll<HTMLElement>(".ap-grid [role=radio] .ap-name")].map((e) => e.textContent);

describe("AppearanceSettings", () => {
  it("shows the server's skins of the moment and hands them to skin.js (a skin added since: no reload)", async () => {
    await mount();
    expect(radios()).toEqual(["Light", "Dark", "Auto", "Reef"]);
    expect(loaded).toEqual([[SKINS, ':root[data-skin-key="reef"] { --bg: #123; }']]);
  });

  it("lists a saved name no skin has with Forget: a save without it, based on the shown revision", async () => {
    await mount();
    const stale = host.querySelector(".ap-stale")!;
    expect(stale.textContent).toContain("A wallpaper (2-dusk.png) is saved for skin “ocean”, which is gone.");
    const after = { ...DOC, backgrounds: {} };
    answers.push({ status: 200, body: data(after, 5) });
    await act(async () => {
      stale.querySelector<HTMLButtonElement>("button")!.click();
      await Promise.resolve();
    });
    await settle();
    expect(posted).toEqual([{ base: 4, doc: after }]);
    expect(shown).toEqual({ revision: 5, doc: after });
    expect(stale.querySelector(".ap-status")?.textContent).toBe("Saved · revision 5");
  });

  it("Density lists the server's names, marks the saved one and saves the other as a revision", async () => {
    await mount();
    const group = host.querySelector<HTMLElement>('[role=radiogroup][aria-labelledby="ap-density-h"]')!;
    const options = [...group.querySelectorAll<HTMLButtonElement>("[role=radio]")];
    expect(options.map((o) => [o.textContent, o.getAttribute("aria-checked")])).toEqual([
      ["Comfortable", "true"],
      ["Compact", "false"],
    ]);
    const after = { ...DOC, density: "compact" };
    answers.push({ status: 200, body: data(after, 5) });
    await act(async () => {
      options[1]!.click();
      await Promise.resolve();
    });
    await settle();
    expect(posted).toEqual([{ base: 4, doc: after }]);
    expect(shown).toEqual({ revision: 5, doc: after });
    // said in the section the choice was made in (the shown choice follows skin.js's event: lib/skin.test.ts)
    expect(group.parentElement!.querySelector(".ap-status")?.textContent).toBe("Saved · revision 5");
  });

  it("a skin of busyyaks without wallpapers points at custom/skins/, never at skins/", async () => {
    await mount();
    const hint = host.querySelector('[aria-labelledby="ap-wall-h"] p.muted')!.textContent;
    expect(hint).toContain("custom/skins/light/backgrounds/");
    expect(hint).not.toMatch(/(?<!custom\/)skins\/light\/backgrounds/);
  });

  it("a 409 is said in the section it came from, with the newest shown", async () => {
    await mount();
    answers.push({ status: 409, body: { error: "revision 4 is not the newest (6 is): the newest is shown" } });
    answers.push({ status: 200, body: data({ ...DOC, skin: "dark" }, 6) });
    await act(async () => {
      host.querySelectorAll<HTMLButtonElement>(".ap-grid [role=radio]")[1]!.click();
      await Promise.resolve();
    });
    await settle();
    const skinSection = host.querySelector('[aria-labelledby="ap-skin-h"]')!;
    expect(skinSection.querySelector(".ap-status")!.textContent).toBe(
      "Not saved — someone saved meanwhile; the newest is shown now.",
    );
    expect(shown.revision).toBe(6);
  });
});
