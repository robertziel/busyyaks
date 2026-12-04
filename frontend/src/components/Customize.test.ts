// @vitest-environment happy-dom
// Customize mode (card #752) rendered: the header's switch, the widget grid and its controls, the bar — a keyboard
// move, hide / add back, width, Reset, Cancel, and the ONE revision a Done saves (with the base the page loaded; a 409
// shows the newest and leaves the mode).
import { act, createElement, type ReactNode } from "react";
import { createRoot, type Root } from "react-dom/client";
import { MemoryRouter } from "react-router-dom";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { customizeState, resetCustomizeForTest } from "../lib/customize";
import { readKeymap, runAction } from "../lib/keymap";
import { layoutState, resetLayoutForTest, type LayoutDoc, type NavItem, type Slot } from "../lib/layout";
import { CustomizeBar, CustomizeSwitch, HOLD_MS, rowsOf, useCustomizable, WidgetGrid } from "./Customize";
import { FlashProvider, useFlash } from "./Flash";
import { KeysHelp } from "./KeysHelp";

const IDS = ["stats", "commits", "week"] as const;
const NAMES = { stats: "Figures", commits: "Commits", week: "7 days" };
const slot = (id: string, size: Slot["size"] = "full", hidden = false): Slot => ({ id, size, hidden });
const DEFAULT: LayoutDoc = { today: [slot("stats"), slot("commits", "half"), slot("week", "half")] };
const NAV: NavItem[] = [
  { id: "today", hidden: false },
  { id: "projects", hidden: false },
];
// the server's document: the widget pages and the navbar (card #776)
const wire = (doc: LayoutDoc, nav: NavItem[] = NAV) => ({ ...doc, nav });

function Page() {
  const c = useCustomizable("today", IDS);
  const { flash } = useFlash();
  const widgets: Record<string, ReactNode> = Object.fromEntries(
    IDS.map((id) => [id, createElement("section", null, createElement("a", { href: `/${id}` }, `${id} body`))]),
  );
  return createElement(
    "div",
    null,
    createElement(CustomizeSwitch),
    flash && createElement("p", { className: "flash-text" }, flash.text),
    c.on && createElement(CustomizeBar, { slots: c.slots, names: NAMES }),
    createElement(WidgetGrid, { slots: c.slots, on: c.on, names: NAMES, children: widgets }),
  );
}

let root: Root;
let host: HTMLElement;
let fetched: { url: string; method: string; body: unknown }[];
let answers: { status: number; body: unknown }[];

const meta = (name: string, content: string) => {
  const tag = document.createElement("meta");
  tag.name = name;
  tag.content = content;
  document.head.appendChild(tag);
};
const mount = (doc: LayoutDoc = DEFAULT, revision = 7, extra: ReactNode = null) => {
  meta("layout", JSON.stringify({ revision, doc: wire(doc), default: wire(DEFAULT) }));
  return act(() => root.render(createElement(FlashProvider, null, createElement(Page), extra)));
};
const $ = <T extends HTMLElement = HTMLElement>(sel: string) => host.querySelector<T>(sel);
const order = () => [...host.querySelectorAll<HTMLElement>("[data-widget]")].map((el) => el.dataset.widget);
const click = (sel: string) =>
  act(async () => {
    const el = $(sel);
    if (!el) throw new Error(`nothing matches ${sel}`);
    el.click();
    await Promise.resolve();
  });
const named = (label: string) => `[aria-label="${label}"]`;
const saved = (doc: LayoutDoc, id: number) => ({
  status: 200,
  body: {
    revision: { id, author: "op", at: 1 },
    doc: wire(doc),
    added: {},
    default: wire(DEFAULT),
    sizes: [],
    history: [],
    revisions: id,
  },
});

beforeEach(() => {
  (globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;
  meta("csrf-token", "tok");
  fetched = [];
  answers = [];
  vi.stubGlobal(
    "fetch",
    vi.fn((url: string, init?: RequestInit) => {
      fetched.push({ url, method: init?.method ?? "GET", body: init?.body ? JSON.parse(init.body as string) : null });
      const a = answers.shift();
      if (!a) throw new Error(`unexpected request ${url}`);
      return Promise.resolve(new Response(JSON.stringify(a.body), { status: a.status }));
    }),
  );
  // no motion in the tests: every change applies at once (the glides are the browser check's)
  vi.stubGlobal("matchMedia", (q: string) => ({ matches: q.includes("reduced-motion"), addEventListener() {} }));
  host = document.createElement("div");
  document.body.appendChild(host);
  root = createRoot(host);
});
afterEach(() => {
  act(() => root.unmount());
  host.remove();
  document.head.innerHTML = "";
  resetCustomizeForTest();
  resetLayoutForTest();
  vi.unstubAllGlobals();
});

// The motion checks: the glides on (no reduced motion), every element.animate recorded, and each widget's box read from
// `geo` (happy-dom lays nothing out) — a test moves a widget by changing its box before the commit that moved it.
type Box = { left: number; top: number; width: number; height: number };
let geo: Record<string, Box>;
let animated: { id: string | undefined; frames: Keyframe[] }[];
const box = (el: HTMLElement): Box | undefined => (el.dataset?.widget ? geo[el.dataset.widget] : undefined);
function motionOn() {
  geo = {};
  animated = [];
  vi.stubGlobal("matchMedia", (q: string) => ({ matches: q.includes("no-preference"), addEventListener() {} }));
  for (const [prop, key] of [
    ["offsetLeft", "left"],
    ["offsetTop", "top"],
    ["offsetWidth", "width"],
    ["offsetHeight", "height"],
  ] as const)
    vi.spyOn(HTMLElement.prototype, prop, "get").mockImplementation(function (this: HTMLElement) {
      return box(this)?.[key] ?? 0;
    });
  HTMLElement.prototype.animate = vi.fn(function (this: HTMLElement, frames: Keyframe[]) {
    animated.push({ id: this.dataset.widget, frames });
    return { onfinish: null, oncancel: null } as unknown as Animation;
  });
}
const slides = () => animated.filter((a) => String(a.frames[0]?.transform ?? "").includes("translate"));

describe("Customize", () => {
  it("off: the saved layout, hidden widgets not rendered, no controls; the switch is a switch", () => {
    mount({ today: [slot("week"), slot("stats", "half"), slot("commits", "half", true)] });
    expect(order()).toEqual(["week", "stats"]);
    expect($('[data-widget="stats"]')!.className).toContain("wg-half");
    expect($('[data-widget="week"]')!.className).toContain("wg-full");
    expect(host.querySelector(".wg-chrome, .cz-bar")).toBeNull();
    const sw = $('[role="switch"]')!;
    expect([sw.getAttribute("aria-checked"), sw.hasAttribute("disabled"), sw.textContent]).toEqual([
      "false",
      false,
      "Customize",
    ]);
    expect(host.querySelector<HTMLElement & { inert: boolean }>(".wg-body")!.inert).toBe(false);
  });

  it("off a page with widgets the switch still customizes the navbar (card #776)", async () => {
    meta("layout", JSON.stringify({ revision: 7, doc: wire(DEFAULT), default: wire(DEFAULT) }));
    act(() => root.render(createElement(FlashProvider, null, createElement(CustomizeSwitch))));
    const sw = $('[role="switch"]')!;
    expect(sw.hasAttribute("disabled")).toBe(false);
    expect(sw.title).toBe("Rearrange the navbar and this page's sections, pick a skin");
    await click('[role="switch"]');
    expect(customizeState().editing).toMatchObject({ page: null, nav: NAV });
  });

  it("on: every widget gets its controls, its content is inert, nothing is saved yet", async () => {
    mount();
    await click('[role="switch"]');
    expect($('[role="switch"]')!.getAttribute("aria-checked")).toBe("true");
    expect(host.querySelectorAll(".wg-chrome")).toHaveLength(3);
    expect(host.querySelector<HTMLElement & { inert: boolean }>(".wg-body")!.inert).toBe(true);
    for (const label of ["Hide Figures", "Move Commits up", "Move Commits down", "Half width", "Full width"])
      expect($(named(label)), label).not.toBeNull();
    expect($('[role="radiogroup"]')!.getAttribute("aria-label")).toBe("Width of Figures");
    expect($<HTMLButtonElement>(named("Move Figures up"))!.disabled).toBe(true);
    expect($<HTMLButtonElement>(named("Move 7 days down"))!.disabled).toBe(true);
    expect($(".cz-tray")!.textContent).toBe("Hidden · 0");
    expect(fetched).toEqual([]);
  });

  it("a keyboard move reorders, keeps the focus on the button and says the new place", async () => {
    mount();
    await click('[role="switch"]');
    $(named("Move 7 days up"))!.focus();
    await click(named("Move 7 days up"));
    expect(order()).toEqual(["stats", "week", "commits"]);
    expect(document.activeElement?.getAttribute("aria-label")).toBe("Move 7 days up");
    expect($('[role="status"]')!.textContent).toBe("7 days: place 2 of 3");
    await click(named("Move 7 days up"));
    expect(order()).toEqual(["week", "stats", "commits"]);
    // at the top its own button is disabled: the focus goes to the other one, never lost
    expect(document.activeElement?.getAttribute("aria-label")).toBe("Move 7 days down");
    expect(customizeState().editing?.doc.today!.map((s) => s.id)).toEqual(["week", "stats", "commits"]);
  });

  it("hide puts a widget in the tray, a click there adds it back where it was; the width is a choice of two", async () => {
    mount();
    await click('[role="switch"]');
    await click(named("Hide Commits"));
    expect(order()).toEqual(["stats", "week"]);
    expect($(".cz-tray")!.textContent).toBe("Hidden · 1+ Commits");
    expect($('[role="status"]')!.textContent).toBe("Commits hidden");
    await click(named("Add Commits back"));
    expect(order()).toEqual(["stats", "commits", "week"]);
    const half = () => $(`[data-widget="stats"] ${named("Half width")}`)!;
    expect(half().getAttribute("aria-checked")).toBe("false");
    await click(`[data-widget="stats"] ${named("Half width")}`);
    expect(half().getAttribute("aria-checked")).toBe("true");
    expect($('[data-widget="stats"]')!.className).toContain("wg-half");
  });

  it("Done saves ONE revision of everything changed, based on the revision the page loaded", async () => {
    mount();
    await click('[role="switch"]');
    await click(named("Move 7 days up"));
    await click(named("Hide Figures"));
    await click(`[data-widget="commits"] ${named("Full width")}`);
    const want = { today: [slot("stats", "full", true), slot("week", "half"), slot("commits", "full")] };
    answers.push(saved(want, 8));
    await click(".cz-actions .primary");
    await act(async () => {
      await Promise.resolve();
    });
    expect(fetched).toEqual([{ url: "/api/settings/layout", method: "POST", body: { base: 7, doc: wire(want) } }]);
    expect(customizeState().editing).toBeNull();
    expect(layoutState().revision).toBe(8);
    expect(order()).toEqual(["week", "commits"]);
    expect(host.querySelector(".wg-chrome, .cz-bar")).toBeNull();
    expect($(".flash-text")!.textContent).toBe("Layout saved · revision 8");
  });

  it("Reset is the default layout; Cancel and an unchanged Done save nothing", async () => {
    mount({ today: [slot("week"), slot("commits", "full", true), slot("stats", "half")] });
    await click('[role="switch"]');
    await click(".cz-actions .btn"); // Reset
    expect(order()).toEqual(["stats", "commits", "week"]);
    await click(".cz-actions .btn:nth-child(2)"); // Cancel
    expect(order()).toEqual(["week", "stats"]);
    await click('[role="switch"]');
    await click(".cz-actions .primary");
    expect(fetched).toEqual([]);
    expect($('[role="switch"]')!.getAttribute("aria-checked")).toBe("false");
  });

  it("Esc backs out like Cancel: the draft is dropped, nothing saved", async () => {
    mount();
    await click('[role="switch"]');
    await click(named("Move Commits up"));
    await act(async () => {
      document.dispatchEvent(new KeyboardEvent("keydown", { key: "Escape" }));
      await Promise.resolve();
      await Promise.resolve();
    });
    expect(fetched).toEqual([]);
    expect(customizeState().editing).toBeNull();
  });

  it("a 409 reads the newest layout, shows it, says so and leaves the mode", async () => {
    mount();
    await click('[role="switch"]');
    await click(named("Move Commits up"));
    const newest = { today: [slot("week"), slot("stats"), slot("commits", "half", true)] };
    answers.push({ status: 409, body: { error: "revision 7 is not the newest (9 is): reload, then save again" } });
    answers.push(saved(newest, 9));
    await click(".cz-actions .primary");
    await act(async () => {
      await new Promise((r) => setTimeout(r, 0));
    });
    expect(fetched.map((f) => f.method)).toEqual(["POST", "GET"]);
    expect(layoutState().revision).toBe(9);
    expect(order()).toEqual(["week", "stats"]);
    expect(customizeState().editing).toBeNull();
    expect($(".flash-text")!.textContent).toMatch(/^Not saved: someone saved meanwhile.*409 · revision 7/);
  });

  it("a refused save keeps the mode and the draft", async () => {
    mount();
    await click('[role="switch"]');
    await click(named("Move Commits up"));
    answers.push({ status: 503, body: { error: "database is locked" } });
    await click(".cz-actions .primary");
    await act(async () => {
      await new Promise((r) => setTimeout(r, 0));
    });
    expect(order()).toEqual(["commits", "stats", "week"]);
    expect(customizeState().editing).not.toBeNull();
    expect($(".flash-text")!.textContent).toBe("Not saved — 503 · database is locked");
  });

  it("a layout that does not name this page's widgets is a broken page, thrown", () => {
    meta(
      "layout",
      JSON.stringify({ revision: 1, doc: wire({ today: [slot("stats"), slot("weather")] }), default: wire(DEFAULT) }),
    );
    const quiet = vi.spyOn(console, "error").mockImplementation(() => {});
    expect(() => act(() => root.render(createElement(FlashProvider, null, createElement(Page))))).toThrow(
      /missing: commits, week — not a widget \(or twice\): weather/,
    );
    quiet.mockRestore();
  });
  it("rows: two halves side by side share their row by their weights; a lone half takes half; full takes the row", () => {
    const fits = rowsOf(
      [slot("stats"), slot("commits", "half"), slot("merged", "half"), slot("report", "half"), slot("week")],
      { commits: 1.25, merged: 1 },
    );
    expect([...fits]).toEqual([
      ["stats", { kind: "full" }],
      ["commits", { kind: "pair", weight: 1.25 }],
      ["merged", { kind: "pair", weight: 1 }],
      ["report", { kind: "lone" }],
      ["week", { kind: "full" }],
    ]);
    // rendered: the pair's weight on the tile (customize.css: flex var(--wg-w) 1 0 — audit D-M6, Today's old 1.25 : 1)
    act(() =>
      root.render(
        createElement(
          FlashProvider,
          null,
          createElement(WidgetGrid, {
            slots: [slot("stats", "half"), slot("commits", "half"), slot("week", "half")],
            on: false,
            names: NAMES,
            weights: { stats: 1.5 },
            children: { stats: "s", commits: "c", week: "w" },
          }),
        ),
      ),
    );
    expect($('[data-widget="stats"]')!.className).toContain("wg-pair");
    expect($('[data-widget="stats"]')!.style.getPropertyValue("--wg-w")).toBe("1.5");
    expect($('[data-widget="commits"]')!.style.getPropertyValue("--wg-w")).toBe("1");
    expect($('[data-widget="week"]')!.className).toContain("wg-lone");
  });

  it("entering the mode slides no widget from its old place (its controls fade in by CSS) — audit D-M1", async () => {
    motionOn();
    geo = {
      stats: { left: 0, top: 0, width: 800, height: 100 },
      commits: { left: 0, top: 120, width: 390, height: 300 },
    };
    geo.week = { left: 410, top: 120, width: 390, height: 300 };
    mount();
    // the mode's bar and chrome push every widget down
    for (const b of Object.values(geo)) b.top += 90;
    await click('[role="switch"]');
    expect(slides()).toEqual([]);
    // a move inside the mode still glides
    geo.commits!.left = 410;
    geo.week.left = 0;
    await click(named("Move 7 days up"));
    expect(
      slides()
        .map((a) => a.id)
        .sort(),
    ).toEqual(["commits", "week"]);
  });

  it("a width change glides from the old size too (translate + scale from its corner), over the others — D-M2", async () => {
    motionOn();
    geo = {
      stats: { left: 0, top: 0, width: 800, height: 100 },
      commits: { left: 0, top: 120, width: 390, height: 300 },
    };
    geo.week = { left: 410, top: 120, width: 390, height: 300 };
    mount();
    await click('[role="switch"]');
    geo.commits = { left: 0, top: 120, width: 800, height: 300 };
    geo.week = { left: 0, top: 440, width: 390, height: 300 };
    await click(`[data-widget="commits"] ${named("Full width")}`);
    const grow = animated.find((a) => a.id === "commits")!;
    expect(grow.frames[0]).toMatchObject({ transformOrigin: "0 0", transform: "translate(0px, 0px) scale(0.4875, 1)" });
    expect($('[data-widget="commits"]')!.classList.contains("wg-gliding")).toBe(true);
  });

  describe("a finger: a swipe over the handle scrolls, a press-and-hold lifts — D-M3", () => {
    const pointer = (type: string, el: Element, init: { x: number; y: number; kind: string }) =>
      act(() => {
        const e = new MouseEvent(type, {
          bubbles: true,
          cancelable: true,
          clientX: init.x,
          clientY: init.y,
          button: 0,
        });
        Object.defineProperties(e, { pointerType: { value: init.kind }, pointerId: { value: 1 } });
        el.dispatchEvent(e);
      });
    const handle = () => $('[data-widget="commits"] .wg-handle')!;
    const lifted = () => $('[data-widget="commits"]')!.classList.contains("wg-lifted");
    beforeEach(() => {
      vi.useFakeTimers();
      HTMLElement.prototype.setPointerCapture = vi.fn();
    });
    afterEach(() => vi.useRealTimers());

    it("held still for HOLD_MS: lifted (pressing first)", async () => {
      mount();
      await click('[role="switch"]');
      pointer("pointerdown", handle(), { x: 100, y: 300, kind: "touch" });
      expect($('[data-widget="commits"]')!.classList.contains("wg-pressing")).toBe(true);
      act(() => {
        vi.advanceTimersByTime(HOLD_MS - 1);
      });
      expect(lifted()).toBe(false);
      act(() => {
        vi.advanceTimersByTime(1);
      });
      expect(lifted()).toBe(true);
      pointer("pointerup", handle(), { x: 100, y: 300, kind: "touch" });
      expect(lifted()).toBe(false);
    });

    it("moved before the hold: a scroll — nothing lifts, nothing moves", async () => {
      mount();
      await click('[role="switch"]');
      pointer("pointerdown", handle(), { x: 100, y: 300, kind: "touch" });
      pointer("pointermove", handle(), { x: 100, y: 260, kind: "touch" });
      act(() => {
        vi.advanceTimersByTime(HOLD_MS * 2);
      });
      expect(lifted()).toBe(false);
      expect($('[data-widget="commits"]')!.classList.contains("wg-pressing")).toBe(false);
      expect(customizeState().editing?.doc.today!.map((s) => s.id)).toEqual(["stats", "commits", "week"]);
    });

    it("a mouse lifts at once", async () => {
      mount();
      await click('[role="switch"]');
      pointer("pointerdown", handle(), { x: 100, y: 300, kind: "mouse" });
      expect(lifted()).toBe(true);
      pointer("pointerup", handle(), { x: 100, y: 300, kind: "mouse" });
    });
  });

  it("the focus never drops to the page: hide → the next widget's −, the last one → its chip; add back → its − (m5, m6)", async () => {
    mount();
    await click('[role="switch"]');
    $(named("Hide Commits"))!.focus();
    await click(named("Hide Commits"));
    expect(document.activeElement?.getAttribute("aria-label")).toBe("Hide 7 days");
    await click(named("Hide 7 days"));
    expect(document.activeElement?.getAttribute("aria-label")).toBe("Hide Figures"); // the one before it
    await click(named("Hide Figures"));
    expect(document.activeElement?.getAttribute("aria-label")).toBe("Add Figures back");
    await click(named("Add Commits back"));
    expect(document.activeElement?.getAttribute("aria-label")).toBe("Hide Commits");
  });

  it("the cheatsheet's Esc closes the cheatsheet only: the mode stays on, nothing saved (M4)", async () => {
    vi.stubGlobal("navigator", { ...navigator, platform: "Linux" });
    mount(DEFAULT, 7, createElement(MemoryRouter, null, createElement(KeysHelp, { keymap: readKeymap(false) })));
    await click('[role="switch"]');
    await click(named("Move Commits up"));
    act(() => {
      runAction("keys");
    });
    expect(document.querySelector(".keys-panel")).not.toBeNull();
    await act(async () => {
      document.activeElement!.dispatchEvent(new KeyboardEvent("keydown", { key: "Escape", bubbles: true }));
      await Promise.resolve();
    });
    expect(document.querySelector(".keys-panel")).toBeNull();
    expect(customizeState().editing).not.toBeNull();
    expect(fetched).toEqual([]);
  });

  it("leaving the page with a save that fails keeps the draft: the page's return opens the mode on it (m17)", async () => {
    mount();
    await click('[role="switch"]');
    await click(named("Move Commits up"));
    answers.push({ status: 503, body: { error: "database is locked" } });
    await act(async () => {
      root.render(createElement(FlashProvider, null, createElement("p", null, "another page")));
      await new Promise((r) => setTimeout(r, 0));
    });
    expect(fetched.map((f) => f.method)).toEqual(["POST"]);
    expect(customizeState().editing).toBeNull();
    expect(customizeState().parked?.doc.today!.map((s) => s.id)).toEqual(["commits", "stats", "week"]);
    await act(async () => {
      root.render(createElement(FlashProvider, null, createElement(Page)));
      await Promise.resolve();
    });
    expect($('[role="switch"]')!.getAttribute("aria-checked")).toBe("true");
    expect(order()).toEqual(["commits", "stats", "week"]);
    expect(customizeState().parked).toBeNull();
  });
});
