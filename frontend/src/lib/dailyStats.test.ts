import { readFileSync } from "node:fs";
import { createElement, type ReactElement } from "react";
import { renderToStaticMarkup } from "react-dom/server";
import { MemoryRouter } from "react-router-dom";
import { describe, expect, it } from "vitest";
import { DailyTable, dayShort, dayTiles, MergedPrs, PrStatusLine, total } from "../components/DailyStats";
import type { TileProps } from "../components/GraphTile";

const day = (prs: number | null) => ({ day: "2026-11-06", commits: 2, mine: 1, repos: 1, prs });

describe("DailyStats helpers", () => {
  it("names today and other days by weekday + date", () => {
    expect(dayShort("2026-11-06", "2026-11-06")).toBe("Today");
    expect(dayShort("2026-11-05", "2026-11-06")).toBe("Thu 05.11");
  });
  it("totals a column, unknown when any day is unknown", () => {
    expect(total([day(1), day(2)], "prs")).toBe(3);
    expect(total([day(1), day(null)], "prs")).toBeNull();
    expect(total([day(null)], "commits")).toBe(2);
  });
});

describe("DailyTable", () => {
  const days = [
    { day: "2026-11-07", commits: 5, mine: 3, repos: 2, prs: null },
    { day: "2026-11-06", commits: 8, mine: 6, repos: 3, prs: 2 },
  ];
  const html = renderToStaticMarkup(createElement(DailyTable, { days, today: "2026-11-07" }));
  const cells = (part: string) =>
    [...new RegExp(`<${part}>(.*?)</${part}>`).exec(html)![1]!.matchAll(/<tr[^>]*>(.*?)<\/tr>/g)].map((row) =>
      [...row[1]!.matchAll(/<(t[hd])([^>]*?)\/?>/g)].map((c) => c[2]!.replace(/ title="[^"]*"/, "").trim()),
    );
  it("the commits' head is over the bar and its count: the bar's column is as narrow as a bar may be", () => {
    // a head of the bar's column alone made that column as wide as the word ("Commits": 80px), and the table 397px
    // in the 381px half a row has at 820px (414px in French) — 16px past its widget, to the edge of the page
    expect(cells("thead")).toEqual([["", 'colSpan="2"', 'class="n"', 'class="n"', 'class="n"']]);
    expect(html).toContain('<th colSpan="2">Commits</th>');
  });
  it("six columns in every row: the head's five cells, the days' and the totals' six", () => {
    const [head] = cells("thead");
    expect(head!.length + 1).toBe(6);
    for (const row of [...cells("tbody"), ...cells("tfoot")]) expect(row).toHaveLength(6);
    expect(cells("tbody").map((row) => row[1])).toEqual(['class="bar"', 'class="bar"']);
  });
  it("on a phone a column is as wide as what it says and the bar takes the rest: no set widths, nothing wraps", () => {
    // columns of one width each drew "niedz. 20.12" over its bar and "リポジトリ" 19px into the next column at 390px
    const sheets = ["spa", "today"].map((name) =>
      readFileSync(new URL(`../styles/${name}.css`, import.meta.url), "utf8"),
    );
    const rules = sheets
      .flatMap((css) => [...css.replace(/\/\*[\s\S]*?\*\//g, "").matchAll(/([^{}]+)\{([^{}]*)\}/g)])
      .filter((m) => /table\.daily\b/.test(m[1]!))
      .map((m) => ({ on: m[1]!.trim().replace(/\s+/g, " "), says: m[2]! }));
    expect(rules.filter((r) => /table-layout/.test(r.says))).toEqual([]);
    const sized = rules.filter((r) => /(?:^|[;\s])(?:min-|max-)?width:/.test(r.says));
    expect(sized.map((r) => [r.on, r.says.trim()])).toEqual([["table.daily .bar", "width: 100%;"]]);
    const cell = rules.filter((r) => r.on === "table.daily th, table.daily td");
    expect(cell).toHaveLength(1);
    expect(cell[0]!.says).toMatch(/white-space: nowrap;/);
  });
});

describe("dayTiles", () => {
  const stats = { repos: 9, active7: 4, commits_today: 5, dirty: 0, unpushed: 0, prs_today: null };
  const days = [
    { day: "2026-11-07", commits: 5, mine: 3, repos: 2, prs: null },
    { day: "2026-11-06", commits: 8, mine: 6, repos: 3, prs: 2 },
  ];
  it("today's figure over the window's series oldest first; unknown PRs a gap, never 0", () => {
    const [c, m, r, p] = dayTiles(days, "2026-11-07", stats) as [TileProps, TileProps, TileProps, TileProps];
    expect(c.value).toBe(5);
    expect(c.series).toEqual([8, 5]);
    expect(m.value).toBe(3);
    expect(r.value).toBe(2);
    expect(p.value).toBeNull();
    expect(p.series).toEqual([2, null]);
    expect(p.title).toBe("Fri 06.11 2 · Today —");
  });
  it("a tile's note is two pairs, each a box of its own, and the dot between them a piece that can go", () => {
    // density.css sets the pairs under each other in a narrow tile, and the dot is then not drawn
    const [c, , r] = dayTiles(days, "2026-11-07", stats) as [TileProps, TileProps, TileProps, TileProps];
    const html = (tile: TileProps) => renderToStaticMarkup(createElement("p", null, tile.note));
    expect(html(c)).toBe(
      '<p><span class="t-pair"><span class="k">yest</span> 8</span> ' +
        '<span class="t-pair"><span class="k"><span class="t-dot">· </span>2d</span> 13</span></p>',
    );
    // read as one line it says what it said: yesterday, the dot, the window
    const text = (tile: TileProps) => html(tile).replace(/<[^>]+>/g, "");
    expect(text(c)).toBe("yest 8 · 2d 13");
    expect(text(r)).toBe("yest 3 · active 7d 4");
  });
});

// no GitHub connected is said muted with the way to connect one — never "never read", never "0 merged PRs"
describe("no GitHub connected", () => {
  const OFF = "GitHub not connected — Settings → Git hosts";
  const html = (el: ReactElement) => renderToStaticMarkup(createElement(MemoryRouter, null, el));
  it("PrStatusLine: muted, linked to Settings → Git hosts, not the red error", () => {
    const h = html(createElement(PrStatusLine, { status: null, off: OFF }));
    expect(h).toContain('class="gith-off muted pr-status"');
    expect(h).toMatch(/<a href="\/settings\/git-hosts"[^>]*>Settings → Git hosts<\/a>/);
    expect(h).not.toContain("never read");
    expect(h).not.toContain("err");
  });
  it("PrStatusLine without off keeps the never-read error", () => {
    expect(html(createElement(PrStatusLine, { status: null }))).toContain("never read from GitHub");
  });
  it("MergedPrs: — instead of 0 merged PRs", () => {
    expect(html(createElement(MergedPrs, { prs: [], total: 0, off: OFF }))).toBe('<p class="muted">—</p>');
    expect(html(createElement(MergedPrs, { prs: [], total: 0 }))).toContain("0 merged PRs");
  });
});
