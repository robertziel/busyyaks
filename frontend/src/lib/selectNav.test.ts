// The app's one dropdown (components/Select.tsx, card 747): which option the keyboard lands on (disabled options are
// skipped), where the menu opens, type-ahead, and the group headers a menu draws between options.
import { createElement } from "react";
import { renderToStaticMarkup } from "react-dom/server";
import { describe, expect, it } from "vitest";
import { Select, type Option } from "../components/Select";
import { firstEnabled, groupStarts, menuScroll, openAt, step, typeahead } from "./selectNav";

const opts: Option[] = [
  { value: "off", label: "not allowlisted", disabled: true },
  { value: "a", label: "alpha" },
  { value: "b", label: "beta", disabled: true },
  { value: "c", label: "gamma" },
];

describe("selectNav", () => {
  it("steps over disabled options and stops at the ends", () => {
    expect(step(opts, 1, 1)).toBe(3);
    expect(step(opts, 3, 1)).toBe(3);
    expect(step(opts, 3, -1)).toBe(1);
    expect(step(opts, 1, -1)).toBe(1);
  });
  it("finds the first and last enabled option; -1 when none", () => {
    expect(firstEnabled(opts, 1)).toBe(1);
    expect(firstEnabled(opts, -1)).toBe(3);
    expect(firstEnabled([{ value: "x", label: "x", disabled: true }], 1)).toBe(-1);
  });
  it("opens on the chosen option, or the first enabled one when the chosen is disabled or absent", () => {
    expect(openAt(opts, "c")).toBe(3);
    expect(openAt(opts, "off")).toBe(1);
    expect(openAt(opts, "zzz")).toBe(1);
  });
  it("type-ahead matches enabled labels after the active one, wrapping", () => {
    expect(typeahead(opts, 1, "g")).toBe(3);
    expect(typeahead(opts, 3, "a")).toBe(1);
    expect(typeahead(opts, 1, "b")).toBe(-1);
    expect(typeahead(opts, 1, "n")).toBe(-1);
  });
  // the menu scrolls itself to the active option, never the page: a page scroll closes an open menu (card 747)
  it("scrolls the menu just enough to show the active option", () => {
    expect(menuScroll({ top: 40, height: 20 }, 0, 100)).toBe(0); // in view: unchanged
    expect(menuScroll({ top: 120, height: 20 }, 0, 100)).toBe(40); // below: bottom-aligned
    expect(menuScroll({ top: 10, height: 20 }, 50, 100)).toBe(10); // above: top-aligned
  });
  it("starts a group where an option's group differs from the one before", () => {
    const g: Option[] = [
      { value: "", label: "any" },
      { value: "t1", label: "T1", group: "Types" },
      { value: "t2", label: "T2", group: "Types" },
      { value: "r1", label: "R1", group: "Roles" },
    ];
    expect(groupStarts(g)).toEqual([null, "Types", null, "Roles"]);
  });
});

describe("Select (closed)", () => {
  const render = (p: Partial<Parameters<typeof Select>[0]> = {}) =>
    renderToStaticMarkup(createElement(Select, { options: opts, value: "c", onChange: () => {}, ...p }));
  it("shows the chosen label and a chevron on a button that opens a listbox", () => {
    const html = render({ id: "pick", ariaDescribedBy: "why" });
    expect(html).toContain('aria-haspopup="listbox"');
    expect(html).toContain('id="pick"');
    expect(html).toContain('aria-describedby="why"');
    expect(html).toContain(">gamma<");
    expect(html).toContain('class="chev"');
  });
  it("shows the placeholder when the value matches no option", () => {
    expect(render({ value: "nope", placeholder: "pick one" })).toContain(">pick one<");
  });
});
