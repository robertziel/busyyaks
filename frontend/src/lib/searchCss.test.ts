// The palette's selected row (search.css; card #752's Commands, audit P1 / P2): the query mark and the command's
// accent tile sit on the row's accent fill — neither may be a tint of it (the mark read 3.1:1, the tile vanished).
import { readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";

const css = readFileSync(new URL("../styles/search.css", import.meta.url), "utf8").replace(/\/\*[\s\S]*?\*\//g, "");
const rule = (sel: string): string => {
  for (const m of css.matchAll(/([^{}]+)\{([^{}]*)\}/g))
    if (m[1]!.split(",").some((s) => s.trim().replace(/\s+/g, " ") === sel)) return m[2]!;
  throw new Error(`search.css has no rule for ${sel}`);
};

describe("search.css selected row", () => {
  it("the query in it: no tint behind it — the row's own ink, bold and underlined", () => {
    const mark = rule(".sp-row.on mark");
    expect(mark).toMatch(/background:\s*transparent;/);
    expect(mark).toMatch(/color:\s*inherit;/);
    expect(mark).toMatch(/text-decoration:\s*underline;/);
  });
  it("a command's tile in it: a ring of the row's ink, not the accent on the accent", () => {
    const ico = rule(".sp-row.on .ico-command");
    expect(ico).toMatch(/background:\s*transparent;/);
    expect(ico).toMatch(/box-shadow:\s*inset 0 0 0 1\.5px currentColor;/);
  });
});
