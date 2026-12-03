// The basic controls every form shares (styles/controls.css, card 747), read as written: skin tokens only, nothing
// follows the system scheme, a field's base look never outranks a page's own rule, and one focus ring for fields and
// the dropdown. The rendered check is the card's QA (both skins, a phone width).
import { readdirSync, readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";

const raw = readFileSync(new URL("../styles/controls.css", import.meta.url), "utf8");
const css = raw.replace(/\/\*[\s\S]*?\*\//g, "");
const skin = (name: string) => readFileSync(new URL(`../../../skins/${name}.yml`, import.meta.url), "utf8");
const rule = (sel: string): string => {
  for (const m of css.matchAll(/([^{}]+)\{([^{}]*)\}/g)) if (m[1]!.trim().replace(/\s+/g, " ") === sel) return m[2]!;
  throw new Error(`controls.css has no rule for ${sel}`);
};

describe("controls.css", () => {
  it("has no colour literal and uses only tokens both base skins define", () => {
    expect(css.match(/#[0-9a-fA-F]{3,8}\b/g)).toBeNull();
    expect(css.match(/\b(?:rgba?|hsla?|oklch|oklab)\(\s*[\d.]/g)).toBeNull();
    const [light, dark] = [skin("light"), skin("dark")];
    // app.css / projects.css derive these from the skin tokens
    const derived = /^--(?:accent-rgb|radius-[a-z-]+|menu-shadow)$/;
    for (const [, t] of css.matchAll(/var\((--[a-z0-9-]+)/g)) {
      if (derived.test(t!)) continue;
      expect(light, `skins/light.yml ${t}`).toContain(`"${t}":`);
      expect(dark, `skins/dark.yml ${t}`).toContain(`"${t}":`);
    }
    expect(css).not.toMatch(/prefers-color-scheme/);
  });
  it("styles a text field through :where() only, so a page's own rule always wins", () => {
    const base = [...css.matchAll(/([^{}]+)\{/g)]
      .map((m) => m[1]!.trim())
      .filter((s) => /\binput\b|\btextarea\b/.test(s));
    expect(base.length).toBeGreaterThan(0);
    for (const s of base) expect(s, s).toMatch(/^:where\(/);
  });
  it("gives fields and the dropdown one focus ring, and dims a disabled option", () => {
    expect(rule(':where(input:not([type="checkbox"], [type="radio"]), textarea, .sel-btn):focus-visible')).toMatch(
      /var\(--accent\)/,
    );
    expect(rule('.menu .item[aria-disabled="true"], .menu .item[aria-disabled="true"]:hover')).toMatch(
      /color: var\(--ink-faint\)/,
    );
  });
  it("is loaded after every page stylesheet it underlies", () => {
    const main = readFileSync(new URL("../main.tsx", import.meta.url), "utf8");
    const sheets = [...main.matchAll(/import "\.\/styles\/([\w-]+)\.css";/g)].map((m) => m[1]);
    expect(sheets.at(-1)).toBe("controls");
  });
});

describe("one dropdown", () => {
  // every form uses components/Select.tsx: a native <select> draws the system's own menu, unlike every other one
  it("no .tsx outside the vendored engine renders a native <select>", () => {
    const root = new URL("../", import.meta.url);
    const files = (readdirSync(root, { recursive: true }) as string[]).filter(
      (f) => f.endsWith(".tsx") && !f.startsWith("vendor"),
    );
    expect(files.length).toBeGreaterThan(20);
    for (const f of files) expect(readFileSync(new URL(f, root), "utf8"), f).not.toMatch(/<select[\s>]/);
  });
});
