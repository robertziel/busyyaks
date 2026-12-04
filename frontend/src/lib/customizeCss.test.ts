// Customize mode's stylesheet (card #752), read as written: every colour is a skin token (so Light, Dark and any skin
// file hold), nothing follows the system scheme, the grid folds to one column on a phone and nothing in it can push a
// 390 px page sideways, and the motion is off under prefers-reduced-motion. No layout engine here: the rendered check
// is the card's QA.
import { readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";

const raw = readFileSync(new URL("../styles/customize.css", import.meta.url), "utf8");
const css = raw.replace(/\/\*[\s\S]*?\*\//g, "");
const skin = (name: string) => readFileSync(new URL(`../../../skins/${name}.yml`, import.meta.url), "utf8");
// the declarations of every rule whose selector list has `sel` as a whole selector (media blocks included)
const rules = (sel: string): string => {
  const out: string[] = [];
  for (const m of css.matchAll(/([^{}]+)\{([^{}]*)\}/g)) {
    const sels = m[1]!.split(",").map((s) => s.trim().replace(/\s+/g, " "));
    if (sels.includes(sel)) out.push(m[2]!);
  }
  if (!out.length) throw new Error(`customize.css has no rule for ${sel}`);
  return out.join("\n");
};

describe("customize.css colours", () => {
  it("has no colour literal: no hex, no rgb()/hsl() of plain numbers, no named colour", () => {
    expect(css.match(/#[0-9a-fA-F]{3,8}\b/g)).toBeNull();
    expect(css.match(/\b(?:rgba?|hsla?|oklch|oklab)\(\s*[\d.]/g)).toBeNull();
    const colours = [...css.matchAll(/(?:^|[;{\s])(?:color|background|background-color|border-color):\s*([^;]+);/g)];
    expect(colours.length).toBeGreaterThan(10);
    for (const [, v] of colours) expect(v).toMatch(/var\(--|^inherit$|^transparent$/);
  });
  it("uses only tokens both base skins define (or app.css's -rgb / radius / shadow / size derivatives)", () => {
    const [light, dark] = [skin("light"), skin("dark")];
    // --wg-w: a widget's row weight, set by the component on the tile (no colour)
    const derived = /^--(?:(?:ok|warn|bad|accent)-rgb|radius-[a-z-]+|shadow-[a-z-]+|mat-blur|t-small|top-h|wg-w)$/;
    const used = new Set([...css.matchAll(/var\((--[a-z0-9-]+)/g)].map((m) => m[1]!));
    expect(used.size).toBeGreaterThan(8);
    for (const t of used) {
      if (derived.test(t)) continue;
      expect(light, `skins/light.yml ${t}`).toContain(`"${t}":`);
      expect(dark, `skins/dark.yml ${t}`).toContain(`"${t}":`);
    }
  });
  it("never follows the system colour scheme (skins are [data-skin])", () => {
    expect(css).not.toMatch(/prefers-color-scheme/);
  });
});

describe("customize.css layout", () => {
  it("switching the mode morphs the navbar and the bar as boxes of their own, the motion only under no-preference (#776)", () => {
    expect(rules(".top nav")).toMatch(/view-transition-name:\s*by-nav;/);
    expect(rules(".cz-bar")).toMatch(/view-transition-name:\s*by-cz-bar;/);
    const motion = css.slice(css.indexOf("@media (prefers-reduced-motion: no-preference)"));
    expect(motion).toMatch(/::view-transition-group\(\*\)[\s\S]*?animation-duration:\s*0\.28s;/);
    expect(css.indexOf("::view-transition-group")).toBeGreaterThan(
      css.indexOf("@media (prefers-reduced-motion: no-preference)"),
    );
  });
  it("the skin carousel scrolls inside itself, snapping to a card, never pushing the page sideways (#776)", () => {
    expect(rules(".sk-car-track")).toMatch(/overflow-x:\s*auto;/);
    expect(rules(".sk-car-track")).toMatch(/scroll-snap-type:\s*x mandatory;/);
    expect(rules(".sk-car-track")).toMatch(/min-width:\s*0;/);
    expect(rules(".sk-car")).toMatch(/min-width:\s*0;/);
    expect(rules(".sk-card")).toMatch(/scroll-snap-align:\s*center;/);
  });
  it("the navbar's chips share rows on a phone: their tools fold, still focusable, and open with the focus (#776)", () => {
    expect(rules(".nv-tools")).toMatch(/max-width:\s*0;/);
    expect(rules(".nv-tools")).not.toMatch(/display:\s*none/);
    expect(rules(".nv-item:focus-within .nv-tools")).toMatch(/max-width:\s*10rem;/);
    expect(rules(".top nav.nv-on")).toMatch(/flex-wrap:\s*wrap;/);
  });
  it("rows that wrap, whose widgets may shrink: the page never scrolls sideways", () => {
    expect(rules(".wg")).toMatch(/display:\s*flex;/);
    expect(rules(".wg")).toMatch(/flex-wrap:\s*wrap;/);
    expect(rules(".wg-item")).toMatch(/min-width:\s*0;/);
    expect(rules(".wg-body > *")).toMatch(/min-width:\s*0;/);
    expect(css).not.toMatch(/grid-template-columns/);
  });
  it("a full widget takes the row; two halves share it by their weights (exactly: basis 0), a lone half half of it", () => {
    expect(rules(".wg-item")).toMatch(/flex:\s*0 0 100%;/);
    // basis 0 + grow = weight: the row less the gap splits w1 : w2 (Today's 1.25 : 1 and 1.5 : 1, audit D-M6); the
    // floor (34 %) keeps a third widget off a pair's row
    expect(rules(".wg-item.wg-pair")).toMatch(/flex:\s*var\(--wg-w\) 1 0;/);
    expect(rules(".wg-item.wg-pair")).toMatch(/min-width:\s*34%;/);
    expect(rules(".wg-item.wg-lone")).toMatch(/flex:\s*0 0 calc\(50% - 8px\);/);
  });
  it("a phone (≤ 800 px) has one column: every widget all of the row, no width choice", () => {
    const phone = css.match(/@media \(max-width: 800px\) \{\s*\.wg-item\.wg-pair,\s*\.wg-item\.wg-lone \{([^}]*)\}/);
    expect(phone?.[1]).toMatch(/flex:\s*0 0 100%;/);
    expect(phone?.[1]).toMatch(/min-width:\s*0;/);
    expect(css).toMatch(/@media \(max-width: 800px\) \{\s*\.wg-size \{\s*display:\s*none;/);
  });
  it("a tile in the mode is cut short without becoming a scroll box (a sticky head inside stays put), fading out", () => {
    const body = rules(".wg-on .wg-body");
    expect(body).toMatch(/overflow:\s*clip;/);
    expect(body).toMatch(/overflow-clip-margin:\s*4px;/);
    expect(body).toMatch(/[^-]mask-image:\s*linear-gradient\(to bottom, black 196px, transparent 232px\);/);
    expect(body).toMatch(/max-height:\s*232px;/);
  });
  it("the dragged tile passes over the mode's bar (8), under the header (10)", () => {
    expect(rules(".cz-bar")).toMatch(/z-index:\s*8;/);
    expect(rules(".wg-on .wg-item.wg-lifted")).toMatch(/z-index:\s*9;/);
  });
  it("a phone's controls are 44 px targets", () => {
    const phone = [...css.matchAll(/@media \(max-width: 720px\) \{([\s\S]*?\})\s*\}/g)].map((m) => m[1]).join("\n");
    expect(phone).toMatch(/\.wg-hide::after \{[^}]*inset:\s*-9px;/); // 26 + 2 × 9
    expect(phone).toMatch(/\.wg-btn \{[^}]*min-width:\s*44px;[^}]*height:\s*44px;/);
    expect(phone).toMatch(/\.cz-actions \.btn,\s*\.cz-add \{[^}]*min-height:\s*44px;/);
    expect(phone).toMatch(/\.cz-switch \{[^}]*min-height:\s*44px;/);
    expect(phone).toMatch(/\.wg-handle \{[^}]*min-height:\s*44px;/);
  });
  it("the controls fit a 390 px phone: the name gives way (ellipsis), the bar wraps", () => {
    expect(rules(".wg-handle")).toMatch(/min-width:\s*0;/);
    expect(rules(".wg-handle b")).toMatch(/text-overflow:\s*ellipsis;/);
    expect(rules(".wg-tools")).toMatch(/flex:\s*none;/);
    for (const sel of [".cz-bar", ".cz-tray", ".cz-actions"]) expect(rules(sel)).toMatch(/flex-wrap:\s*wrap;/);
    expect(rules(".cz-hint")).toMatch(/min-width:\s*0;/);
  });
  it("a swipe over the handle scrolls the page (a held finger lifts: the component's)", () => {
    expect(rules(".wg-handle")).toMatch(/touch-action:\s*pan-y;/);
  });
  it("nothing moves under prefers-reduced-motion", () => {
    const reduced = css.match(/@media \(prefers-reduced-motion: reduce\) \{([\s\S]*?\})\s*\}/)?.[1] ?? "";
    for (const sel of [".cz-track", ".cz-thumb", ".wg-on .wg-item", ".sk-card", ".sk-car-nav"])
      expect(reduced).toContain(sel);
    expect(reduced).toMatch(/transition:\s*none;/);
    // every transition in the sheet belongs to one of those
    const moving = [...css.matchAll(/([^{}]+)\{[^{}]*transition:(?!\s*none)[^{}]*\}/g)].map((m) => m[1]!.trim());
    expect(moving.sort()).toEqual([".cz-thumb", ".cz-track", ".sk-card,\n.sk-car-nav", ".wg-on .wg-item"]);
    // every animation (the mode's fade-in, the tray's pop) lives in the no-preference block only
    const motion = css.indexOf("@media (prefers-reduced-motion: no-preference)");
    expect(motion).toBeGreaterThan(0);
    const animated = [...css.matchAll(/animation:/g)].map((m) => m.index);
    expect(animated.length).toBeGreaterThanOrEqual(4);
    for (const at of animated) expect(at).toBeGreaterThan(motion);
    expect(css.slice(motion + 1)).not.toMatch(/@media/);
  });
});
