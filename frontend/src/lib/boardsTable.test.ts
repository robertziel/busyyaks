// The boards table on Projects (routes/Projects.tsx, projects.css), read as written: a board's tag — "own columns",
// "Backlog.md" — stays in one piece. No layout engine here: that no tag is drawn in two halves is measured in a browser
// with the change.
import { readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";

const read = (path: string) => readFileSync(new URL(path, import.meta.url), "utf8");
const css = read("../styles/projects.css").replace(/\/\*[\s\S]*?\*\//g, "");
const page = read("../routes/Projects.tsx");
const from = page.indexOf('<table className="data kb-boards">');
const table = page.slice(from, page.indexOf("</table>", from));

describe("the boards table's tags", () => {
  it("a tag never breaks between its words", () => {
    expect(css).toMatch(/\ntable\.kb-boards \.tag \{\s*white-space: nowrap;\s*\}/);
  });
  it("the space before a tag is outside it: a line breaks there, and no tag starts with a gap", () => {
    expect(from).toBeGreaterThan(0);
    // both tags of a row, each after a space of its own …
    expect(table.match(/\{" "\}\s*<span\s+className="tag(?: bmd)?"/g)).toHaveLength(2);
    // … and neither holds one before its words
    expect(table).not.toMatch(/\{" "\}\s*\{t\("boards\.(?:ownColumns|backlogMd)"\)\}/);
    expect(table.match(/\{t\("boards\.(?:ownColumns|backlogMd)"\)\}/g)).toHaveLength(2);
  });
});
