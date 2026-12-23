/// <reference types="node" />
// public/static/skin.js (the render-blocking look, outside the bundle) run in a stub browser: it shows the deployment's
// Appearance from <meta name="appearance"> (card #752) — the skin (auto follows the system), the font / text-size
// overrides and the wallpaper on <html> — reports a saved skin or wallpaper no file has, takes a newer revision live,
// and clears the per-browser choice of before.
import { readFileSync } from "node:fs";
import { runInNewContext } from "node:vm";
import { describe, expect, it } from "vitest";
import type { AppearanceDoc, SkinApi } from "./appearance";

const SOURCE = readFileSync(new URL("../../../public/static/skin.js", import.meta.url), "utf8");

// the page's <meta name="skins"> as the server writes it (Busyyaks::Skins.meta): the two base skin files first
const BASES = [
  { key: "light", label: "Light", base: "light", backgrounds: [] },
  { key: "dark", label: "Dark", base: "dark", backgrounds: [] },
];
const NIGHT = {
  key: "night",
  label: "Night",
  base: "dark",
  backgrounds: [
    { file: "a.png", url: "/skins/night/backgrounds/a.png" },
    { file: "b.jpg", url: "/skins/night/backgrounds/b.jpg" },
  ],
};
const FONTS = { system: "system-ui", mono: '"Fragment Mono", monospace' };
const TEXTS = { small: "13px", medium: "14px" };
const DOC: AppearanceDoc = { skin: "dark", font: null, text: null, density: "comfortable", backgrounds: {} };
const look = (doc: Partial<AppearanceDoc> = {}, revision = 1) =>
  JSON.stringify({
    revision,
    doc: { ...DOC, ...doc },
    fonts: FONTS,
    texts: TEXTS,
    densities: ["comfortable", "compact"],
  });

function boot(opts: {
  doc?: Partial<AppearanceDoc>;
  systemDark?: boolean;
  skins?: unknown;
  appearance?: string | null;
}) {
  const skins = opts.skins === undefined ? JSON.stringify([...BASES, NIGHT]) : opts.skins;
  const appearance = opts.appearance === undefined ? look(opts.doc) : opts.appearance;
  const attrs = new Map<string, string>();
  const style = new Map<string, string>();
  const errors: string[] = [];
  const events: unknown[] = [];
  const removed: string[] = [];
  const skinsCss = { textContent: "/* the page's */" };
  let onSystem: () => void = () => {};
  const mq = { matches: !!opts.systemDark, addEventListener: (_: string, fn: () => void) => (onSystem = fn) };
  const window: { matchMedia: () => typeof mq; busyyaksSkin?: SkinApi } = { matchMedia: () => mq };
  runInNewContext(SOURCE, {
    window,
    localStorage: { removeItem: (k: string) => removed.push(k) },
    document: {
      documentElement: {
        setAttribute: (k: string, v: string) => attrs.set(k, v),
        removeAttribute: (k: string) => attrs.delete(k),
        style: {
          setProperty: (k: string, v: string) => style.set(k, v),
          // as a browser's: the value removed ("" when none) — never read as an error
          removeProperty: (k: string) => {
            const was = style.get(k) ?? "";
            style.delete(k);
            return was;
          },
        },
      },
      querySelector: (q: string) => {
        const content = q === 'meta[name="skins"]' ? skins : q === 'meta[name="appearance"]' ? appearance : null;
        return content === null ? null : { getAttribute: () => content };
      },
      getElementById: (id: string) => (id === "skins-css" ? skinsCss : null),
      dispatchEvent: (e: { init: { detail: unknown } }) => events.push(e.init.detail),
    },
    CustomEvent: class {
      constructor(
        public type: string,
        public init: unknown,
      ) {}
    },
    console: { error: (m: string) => errors.push(m) },
  });
  const skin = window.busyyaksSkin;
  if (!skin) throw new Error("skin.js set no window.busyyaksSkin");
  return {
    skin,
    errors,
    events,
    removed,
    style,
    skinsCss,
    system: (dark: boolean) => {
      mq.matches = dark;
      onSystem();
    },
    attr: (k: string) => attrs.get(k),
  };
}

describe("skin.js", () => {
  it("puts the saved density on <html>, a newer revision's too, and refuses a name outside the page's set", () => {
    const b = boot({});
    expect(b.attr("data-density")).toBe("comfortable");
    b.skin.show(2, { ...DOC, density: "compact" });
    expect(b.attr("data-density")).toBe("compact");
    expect(() => b.skin.show(3, { ...DOC, density: "tight" })).toThrow(
      'density "tight" is not one of comfortable, compact',
    );
    // a page whose appearance lists no densities is broken: thrown, never a guessed density
    expect(() => boot({ appearance: JSON.stringify({ revision: 1, doc: DOC, fonts: FONTS, texts: TEXTS }) })).toThrow(
      "bad appearance",
    );
  });

  it("shows the saved skin: its base and its key", () => {
    const b = boot({ doc: { skin: "night" } });
    expect(b.attr("data-skin")).toBe("dark");
    expect(b.attr("data-skin-key")).toBe("night");
    expect(b.attr("data-skin-choice")).toBe("night");
    expect(b.skin.get()).toBe("night");
    expect(b.errors).toEqual([]);
  });

  it("lists light, dark, auto, then the other skins", () => {
    expect(boot({}).skin.choices).toEqual(["light", "dark", "auto", "night"]);
  });

  it("auto follows the system, live; another choice ignores it", () => {
    const b = boot({ doc: { skin: "auto" }, systemDark: true });
    expect(b.attr("data-skin-key")).toBe("dark");
    b.system(false);
    expect(b.attr("data-skin-key")).toBe("light");
    const d = boot({ doc: { skin: "dark" }, systemDark: true });
    d.system(false);
    expect(d.attr("data-skin-key")).toBe("dark");
  });

  it("sets the font and text-size overrides on <html>, and removes them for the skin's own", () => {
    const b = boot({ doc: { font: "mono", text: "small" } });
    expect(b.style.get("--sans")).toBe('"Fragment Mono", monospace');
    expect(b.style.get("--text-size")).toBe("13px");
    b.skin.show(2, { ...DOC });
    expect(b.style.has("--sans")).toBe(false);
    expect(b.style.has("--text-size")).toBe(false);
    // back to the skin's own is no problem (the removed value is no error message: audit M3)
    expect(b.attr("data-appearance-error")).toBeUndefined();
    expect(b.errors).toEqual([]);
    expect(b.events.at(-1)).toMatchObject({ errors: [], problems: [] });
  });

  it("shows a skin's first wallpaper unless another or none is named", () => {
    const first = boot({ doc: { skin: "night" } });
    expect(first.style.get("--wallpaper")).toBe('url("/skins/night/backgrounds/a.png")');
    expect(first.attr("data-wallpaper")).toBe("a.png");
    const named = boot({ doc: { skin: "night", backgrounds: { night: "b.jpg" } } });
    expect(named.attr("data-wallpaper")).toBe("b.jpg");
    const none = boot({ doc: { skin: "night", backgrounds: { night: "none" } } });
    expect(none.style.has("--wallpaper")).toBe(false);
    expect(none.attr("data-wallpaper")).toBeUndefined();
    expect(boot({ doc: { skin: "dark" } }).style.has("--wallpaper")).toBe(false);
  });

  it("reports a saved skin, wallpaper, font no file has — on <html> and in the console — and shows dark", () => {
    const b = boot({ doc: { skin: "dusk" } });
    expect(b.attr("data-skin-key")).toBe("dark");
    expect(b.attr("data-appearance-error")).toMatch(/saved skin dusk is no skin file any more/);
    expect(b.errors.join()).toMatch(/revision 1/);
    const w = boot({ doc: { skin: "night", backgrounds: { night: "gone.png" } } });
    expect(w.attr("data-appearance-error")).toMatch(/wallpaper gone\.png of skin night/);
    expect(w.style.has("--wallpaper")).toBe(false);
    expect(boot({ doc: { font: "comic" } }).attr("data-appearance-error")).toMatch(/unknown font comic/);
    expect(boot({ doc: { font: "toString" } }).attr("data-appearance-error")).toMatch(/unknown font toString/);
  });

  it("reports every stale entry, shown skin or not: a removed skin's wallpaper, another skin's removed file", () => {
    const b = boot({
      doc: { skin: "dark", backgrounds: { ocean: "2-dusk.png", night: "gone.png", dark: "none" } },
    });
    expect(b.attr("data-skin-key")).toBe("dark");
    expect(b.skin.problems()).toEqual([
      { kind: "wallpaperSkin", skin: "ocean", file: "2-dusk.png" },
      { kind: "wallpaper", skin: "night", file: "gone.png" },
    ]);
    expect(b.attr("data-appearance-error")).toBe(
      "wallpaper 2-dusk.png is saved for skin ocean, no skin any more; wallpaper gone.png of skin night is no file of it any more",
    );
    expect(b.events.at(-1)).toMatchObject({ problems: b.skin.problems() });
    b.skin.show(2, { ...DOC, backgrounds: { dark: "none" } });
    expect(b.skin.problems()).toEqual([]);
    expect(b.attr("data-appearance-error")).toBeUndefined();
  });

  it("load(): the skins of the moment replace the page's — a skin added since shows, one removed is a problem", () => {
    const b = boot({ doc: { skin: "reef" } });
    expect(b.skin.problems()).toEqual([{ kind: "skin", skin: "reef" }]);
    const reef = { key: "reef", label: "Reef", base: "light", backgrounds: [] };
    b.skin.load([...BASES, reef], ':root[data-skin-key="reef"] { --bg: #fff; }');
    expect(b.skin.choices).toEqual(["light", "dark", "auto", "reef"]);
    expect(b.skin.skins.map((s) => s.key)).toEqual(["light", "dark", "reef"]);
    expect(b.skinsCss.textContent).toBe(':root[data-skin-key="reef"] { --bg: #fff; }');
    expect(b.attr("data-skin-key")).toBe("reef");
    expect(b.attr("data-skin")).toBe("light");
    expect(b.skin.problems()).toEqual([]);
    b.skin.load([...BASES], "");
    expect(b.skin.problems()).toEqual([{ kind: "skin", skin: "reef" }]);
    expect(b.attr("data-skin-key")).toBe("dark");
    expect(() => b.skin.load([BASES[0]!], "")).toThrow(/lists no dark skin/);
    expect(() => b.skin.load([...BASES], null as unknown as string)).toThrow(/load\(skins, css\)/);
  });

  it("show(): a newer revision applies and is announced; an older one is ignored", () => {
    const b = boot({});
    b.skin.show(5, { ...DOC, skin: "light" });
    expect(b.attr("data-skin-key")).toBe("light");
    expect(b.skin.appearance()).toEqual({ revision: 5, doc: { ...DOC, skin: "light" } });
    b.skin.show(4, { ...DOC, skin: "night" });
    expect(b.attr("data-skin-key")).toBe("light");
    expect(b.events.at(-1)).toMatchObject({ choice: "light", skin: "light", revision: 5, errors: [] });
    expect(() => b.skin.show(Number.NaN, null as unknown as AppearanceDoc)).toThrow(/show/);
  });

  it("clears the per-browser choice of before card 752", () => {
    expect(boot({}).removed).toEqual(["busyyaks.skin"]);
  });

  it("labels: auto and the files' own", () => {
    const b = boot({});
    expect(b.skin.label("night")).toBe("Night");
    expect(b.skin.label("auto")).toBe("Auto");
  });

  it("throws on a malformed page, never reads it as no skins", () => {
    const bad = (skins: unknown) => () => boot({ skins: JSON.stringify(skins) });
    expect(bad([...BASES, { key: "x", label: "X", base: "sepia", backgrounds: [] }])).toThrow(/bad skin/);
    expect(bad([...BASES, { key: "auto", label: "A", base: "dark", backgrounds: [] }])).toThrow(/called auto/);
    expect(bad([...BASES, { key: "x", label: "X", base: "dark" }])).toThrow(/no backgrounds list/);
    expect(bad([BASES[0]])).toThrow(/lists no dark skin/);
    expect(bad({})).toThrow(/must be a list/);
    expect(() => boot({ skins: null })).toThrow(/no <meta name="skins">/);
    expect(() => boot({ appearance: null })).toThrow(/no <meta name="appearance">/);
    expect(() => boot({ appearance: JSON.stringify({ doc: DOC }) })).toThrow(/bad appearance/);
  });
});
