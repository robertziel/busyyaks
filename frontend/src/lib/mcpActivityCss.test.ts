// Settings → MCP activity's stylesheet (card 823), read as written: every colour is a skin token (so Light, Dark and any
// skin file hold), nothing follows the system scheme, no grid track that cannot shrink, and the phone rules are there.
// The rendered check is the card's QA.
import { readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";

const raw = readFileSync(new URL("../styles/mcp-activity.css", import.meta.url), "utf8");
const css = raw.replace(/\/\*[\s\S]*?\*\//g, "");
const skin = (name: string) => readFileSync(new URL(`../../../skins/${name}.yml`, import.meta.url), "utf8");

describe("mcp-activity.css colours", () => {
  it("has no colour literal: no hex, no rgb()/hsl() of plain numbers, no named colour", () => {
    expect(css.match(/#[0-9a-fA-F]{3,8}\b/g)).toBeNull();
    expect(css.match(/\b(?:rgba?|hsla?|oklch|oklab)\(\s*[\d.]/g)).toBeNull();
    const colours = [...css.matchAll(/(?:^|[;{\s])(?:color|background|background-color|border-color):\s*([^;]+);/g)];
    expect(colours.length).toBeGreaterThan(10);
    for (const [, v] of colours) expect(v).toMatch(/var\(--|^inherit$|^transparent$|^none$/);
  });
  it("uses only tokens both base skins define (or app.css's -rgb / radius / shadow / font derivatives)", () => {
    const [light, dark] = [skin("light"), skin("dark")];
    const derived = /^--(?:(?:ok|warn|bad|accent)-rgb|radius-[a-z-]+|shadow-[a-z-]+|mono)$/;
    const used = new Set([...css.matchAll(/var\((--[a-z0-9-]+)/g)].map((m) => m[1]!));
    expect(used.size).toBeGreaterThan(8);
    for (const t of used) {
      if (derived.test(t)) continue;
      expect(light, `skins/light.yml ${t}`).toContain(`"${t}":`);
      expect(dark, `skins/dark.yml ${t}`).toContain(`"${t}":`);
    }
  });
  it("gives every outcome its own status colour", () => {
    const colour = (o: string) =>
      css.match(new RegExp(`\\.mc-chip\\.o-${o} \\{[^}]*?color: (var\\(--[a-z-]+\\))`))?.[1];
    const used = ["ok", "tool_error", "refused", "rpc_error", "started"].map(colour);
    expect(used.every(Boolean)).toBe(true);
    expect(new Set(used).size).toBe(5);
  });
  it("never follows the system colour scheme (skins are [data-skin])", () => {
    expect(css).not.toMatch(/prefers-color-scheme/);
  });
});

describe("mcp-activity.css layout", () => {
  it("every grid track may shrink: the page never scrolls sideways", () => {
    expect(css).toMatch(/\.mc > \* \{\s*min-width: 0;/);
    for (const m of css.matchAll(/grid-template-columns:\s*([^;]+);/g)) {
      // a bare `1fr` track has an automatic minimum (its content): only minmax(0, …) or fixed tracks
      expect(m[1]!.replace(/minmax\([^()]*(?:\([^()]*\)[^()]*)*\)/g, ""), m[0]).not.toMatch(/\dfr/);
    }
  });
  it("a phone: tiles 2 × 2, a tool one dense line, a call two lines, no label rows, the header row hidden", () => {
    const phone = css.match(/@media \(max-width: 640px\) \{([\s\S]*)\n\}/)?.[1] ?? "";
    expect(phone).toMatch(/\.mc-tiles \{\s*grid-template-columns: repeat\(2, minmax\(0, 1fr\)\);/);
    expect(phone).toMatch(/\.mc-tools tr \{\s*display: flex;\s*flex-wrap: wrap;/);
    expect(phone).toMatch(/"time scope tool tool card"\s*"outcome error error project ms"/);
    expect(phone).toMatch(/content: " " attr\(data-unit\)/);
    expect(phone).not.toMatch(/data-label/);
    expect(phone).toMatch(/\.mc-table thead \{\s*position: absolute;/);
  });
  it("the grid's chips keep their intrinsic width: no cell is a stretched grid of its own", () => {
    const phone = css.match(/@media \(max-width: 640px\) \{([\s\S]*)\n\}/)?.[1] ?? "";
    expect(phone).toMatch(/\.mc-table th,\s*\.mc-table td \{\s*display: block;/);
  });
  it("a tool name looks pressable: an underline, a row hover, a focus ring", () => {
    expect(css).toMatch(/\.mc-tool \{[^}]*text-decoration: underline dotted;/);
    expect(css).toMatch(/\.mc-tools tbody tr:hover \{/);
    expect(css).toMatch(/\.mc-tool:focus-visible/);
  });
  it("a phone shows the top tools and a toggle for the rest; a project name stays on one line", () => {
    const phone = css.match(/@media \(max-width: 640px\) \{([\s\S]*)\n\}/)?.[1] ?? "";
    expect(phone).toMatch(/\.mc-tools:not\(\.all\) tr\.mc-more \{\s*display: none;/);
    expect(phone).toMatch(/\.mc-tools-toggle \{\s*display: inline-flex;/);
    expect(css).toMatch(/\.mc-tools-toggle \{\s*display: none;/); // the desktop never needs it
    expect(phone).toMatch(/td\.mc-project \{[^}]*text-overflow: ellipsis;[^}]*white-space: nowrap;/);
  });
  it("the card field is as tall as a dropdown trigger", () => {
    expect(css).toMatch(/\.mc-filters input \{[^}]*min-height: 2rem;/);
  });
});
