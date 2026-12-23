// The Projects tree as cards (projects.css, from its cards' width down), read as written: the rules that keep a card
// inside a phone. No layout engine here: that no page scrolls sideways at 390 and 360px is measured in a browser with
// the change.
import { readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";

const css = readFileSync(new URL("../styles/projects.css", import.meta.url), "utf8").replace(/\/\*[\s\S]*?\*\//g, "");

// the body of the top-level block that opens at `from`
function body(from: number): string {
  let depth = 0;
  for (let i = css.indexOf("{", from); i < css.length; i++) {
    if (css[i] === "{") depth++;
    if (css[i] === "}" && --depth === 0) return css.slice(css.indexOf("{", from) + 1, i);
  }
  throw new Error("a block that never closes");
}
// the block that turns the table into cards: the one where a row becomes a flex line
const cards = [...css.matchAll(/^@media \(max-width: \d+px\) \{/gm)]
  .map((m) => body(m.index))
  .filter((b) => /table\.tree tr\.repo,\s*table\.tree tr\.folder \{\s*display: flex;/.test(b));
const decls = (sel: string): string => {
  const found = [...cards[0]!.matchAll(/([^{}]+)\{([^{}]*)\}/g)].filter((m) =>
    m[1]!
      .split(",")
      .map((s) => s.trim().replace(/\s+/g, " "))
      .includes(sel),
  );
  if (!found.length) throw new Error(`the cards have no rule for ${sel}`);
  return found.map((m) => m[2]!).join("\n");
};

describe("the Projects tree as cards", () => {
  it("is one block of projects.css", () => {
    expect(cards).toHaveLength(1);
  });
  it("a card's cells wrap: what does not fit a line takes the next one", () => {
    expect(decls("table.tree tr.repo")).toMatch(/display: flex;\s*flex-wrap: wrap;/);
  });
  it("the sessions badge keeps its own width: its cell never shrinks under the badge", () => {
    // a cell narrower than its badge let the badge hang out of the card, and the page scrolled 27px sideways on a
    // 390px phone; at its content's width the cell goes to the next line instead
    const cell = decls("table.tree tr.repo td.tmux");
    expect(cell).toMatch(/flex: 0 0 auto;/);
    expect(cell).toMatch(/min-width: max-content;/);
    expect(cell).toMatch(/width: auto;/);
  });
  it("the name is cut inside the card, with the room its line leaves for the time", () => {
    const name = decls("table.tree tr.repo td.name");
    expect(name).toMatch(/flex: 1 0 calc\(100% - \d+px\);/); // the line less the time's room: a full line sends the time down
    expect(name).toMatch(/min-width: 0;/);
    expect(name).toMatch(/overflow: hidden;/);
  });
});
