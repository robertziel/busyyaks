// the sandbox panel's stylesheet, read as written: every colour a skin token both base skins define,
// nothing follows the system scheme, every grid track may shrink. The rendered check is a browser check at review.
import { readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";

const raw = readFileSync(new URL("../styles/sandbox.css", import.meta.url), "utf8");
const css = raw.replace(/\/\*[\s\S]*?\*\//g, "");
const skin = (name: string) => readFileSync(new URL(`../../../skins/${name}.yml`, import.meta.url), "utf8");

describe("sandbox.css", () => {
  it("has no colour literal", () => {
    expect(css.match(/#[0-9a-fA-F]{3,8}\b/g)).toBeNull();
    expect(css.match(/\b(?:rgba?|hsla?|oklch|oklab)\(\s*[\d.]/g)).toBeNull();
    const colours = [...css.matchAll(/(?:^|[;{\s])(?:color|background|background-color|border-color):\s*([^;]+);/g)];
    expect(colours.length).toBeGreaterThan(4);
    for (const [, v] of colours) expect(v).toMatch(/var\(--/);
  });
  it("uses only tokens both base skins define (or app.css's derivatives)", () => {
    const [light, dark] = [skin("light"), skin("dark")];
    const derived = /^--(?:(?:ok|warn|bad|accent)-rgb|radius-[a-z-]+|shadow-[a-z-]+|mono)$/;
    const used = new Set([...css.matchAll(/var\((--[a-z0-9-]+)/g)].map((m) => m[1]!));
    expect(used.size).toBeGreaterThan(4);
    for (const tok of used) {
      if (derived.test(tok)) continue;
      expect(light, `skins/light.yml ${tok}`).toContain(`"${tok}":`);
      expect(dark, `skins/dark.yml ${tok}`).toContain(`"${tok}":`);
    }
  });
  it("never follows the system colour scheme", () => {
    expect(css).not.toMatch(/prefers-color-scheme/);
  });
  it("every grid track may shrink, and a phone stacks a check row", () => {
    for (const m of css.matchAll(/grid-template-columns:\s*([^;]+);/g)) {
      expect(m[1]!.replace(/minmax\([^()]*\)/g, "").replace(/minmax\(min\([^()]*\),[^()]*\)/g, ""), m[0]).not.toMatch(
        /\dfr/,
      );
    }
    expect(css).toMatch(
      /@media \(max-width: 560px\) \{[^@]*\.sbx-checks li \{\s*grid-template-columns: 20px minmax\(0, 1fr\);/,
    );
  });
});
