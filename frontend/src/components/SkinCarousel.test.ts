// @vitest-environment happy-dom
// Customize's look carousel (card #776) rendered over a stub skin.js and a stub API: the bar's Skin button opens it
// (nothing is read before); one card per skin in Settings → Appearance's order, the shown one picked; a card picked is
// shown at once and nothing is saved; ← → / End pick the card beside with the focus on it; Done saves ONE Appearance
// revision (and a layout one only when the layout changed too), Cancel puts the skin shown before back, a parked
// draft puts it back until it returns; a failed read is said in place.
import { act, createElement } from "react";
import { createRoot, type Root } from "react-dom/client";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import type { AppearanceData, AppearanceDoc, SkinView } from "../lib/appearance";
import {
  customizeState,
  draftChanged,
  editNav,
  enterCustomize,
  leaveCustomize,
  parkDraft,
  registerPage,
  resetCustomizeForTest,
} from "../lib/customize";
import { resetLayoutForTest, type NavItem } from "../lib/layout";
import { CustomizeBar } from "./Customize";
import { FlashProvider, useFlash } from "./Flash";
import { lookChoices } from "./SkinCarousel";

const NAV: NavItem[] = ["today", "projects", "reports", "github", "session-boards"].map((id) => ({
  id,
  hidden: false,
}));
const WIRE = { today: [{ id: "stats", size: "full", hidden: false }], nav: NAV };
const START: AppearanceDoc = { skin: "dark", font: null, text: null, density: "comfortable", backgrounds: {} };
const view = (key: string, label: string, base: "light" | "dark"): SkinView => ({
  key,
  label,
  base,
  source: key === "reef" ? "deployment" : "busyyaks",
  style: { font: "inter", radius: "soft", text: "normal", glass: false },
  swatch: { "--bg": "var(--x)", "--panel": "var(--x)", "--ink": "var(--x)", "--accent": "var(--x)" },
  backgrounds: [],
});
const SKINS = [
  view("light", "Light", "light"),
  view("dark", "Dark", "dark"),
  view("matrix", "Matrix", "dark"),
  view("reef", "Reef", "light"),
];
const appearance = (revision: number, doc: AppearanceDoc): AppearanceData => ({
  revision: { id: revision, author: "op", at: 1 },
  doc,
  skins: SKINS,
  fonts: { inter: "Inter, sans-serif" },
  texts: { normal: "14px" },
  densities: ["comfortable", "compact"],
  skins_error: null,
  skins_css: "",
  styles: { files: [], error: null },
  history: [],
  revisions: revision,
});

let root: Root;
let host: HTMLElement;
let answers: { status: number; body: unknown }[];
let fetched: { url: string; method: string; body: unknown }[];
let shown: { revision: number; doc: AppearanceDoc };
let shows: { revision: number; skin: string }[];

function Frame() {
  const { flash } = useFlash();
  return createElement(
    "div",
    null,
    createElement(CustomizeBar),
    flash && createElement("p", { className: "flash-text" }, flash.text),
  );
}

const $ = <T extends HTMLElement = HTMLElement>(sel: string) => host.querySelector<T>(sel);
const cards = () => [...host.querySelectorAll<HTMLElement>("[data-look]")];
const picked = () =>
  cards()
    .filter((c) => c.getAttribute("aria-checked") === "true")
    .map((c) => c.dataset.look);
const settle = () =>
  act(async () => {
    for (let i = 0; i < 5; i++) await new Promise((r) => setTimeout(r, 0));
  });
const click = async (sel: string) => {
  const el = $(sel);
  if (!el) throw new Error(`nothing matches ${sel}`);
  await act(async () => {
    el.click();
    await Promise.resolve();
  });
  await settle();
};
const key = (k: string) =>
  act(() => {
    $(".sk-car-track")!.dispatchEvent(new KeyboardEvent("keydown", { key: k, bubbles: true, cancelable: true }));
  });
const open = async () => {
  answers.push({ status: 200, body: appearance(4, START) });
  await click(".cz-look");
};

beforeEach(() => {
  (globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;
  for (const [name, content] of [
    ["csrf-token", "tok"],
    ["layout", JSON.stringify({ revision: 7, doc: WIRE, default: WIRE })],
  ]) {
    const tag = document.createElement("meta");
    tag.name = name!;
    tag.content = content!;
    document.head.appendChild(tag);
  }
  answers = [];
  fetched = [];
  shown = { revision: 4, doc: START };
  shows = [];
  vi.stubGlobal(
    "fetch",
    vi.fn((url: string, init: RequestInit = {}) => {
      fetched.push({ url, method: init.method ?? "GET", body: init.body ? JSON.parse(init.body as string) : null });
      const a = answers.shift();
      if (!a) throw new Error(`unexpected fetch ${url}`);
      return Promise.resolve(new Response(JSON.stringify(a.body), { status: a.status }));
    }),
  );
  // skin.js: what the page asks of it — show() as skin.js does it (an older revision is ignored)
  vi.stubGlobal("busyyaksSkin", {
    choices: ["light", "dark", "auto", "matrix", "reef"],
    skins: [],
    label: (c: string) => c,
    get: () => shown.doc.skin,
    appearance: () => shown,
    problems: () => [],
    show: (revision: number, doc: AppearanceDoc) => {
      if (revision < shown.revision) return;
      shown = { revision, doc };
      shows.push({ revision, skin: doc.skin });
    },
    load: () => {},
  });
  host = document.createElement("div");
  document.body.appendChild(host);
  root = createRoot(host);
  enterCustomize();
  act(() => root.render(createElement(FlashProvider, null, createElement(Frame))));
});
afterEach(() => {
  act(() => root.unmount());
  host.remove();
  document.head.innerHTML = "";
  resetCustomizeForTest();
  resetLayoutForTest();
  vi.unstubAllGlobals();
  vi.restoreAllMocks();
});

describe("SkinCarousel", () => {
  it("lists light, dark, auto, then the other skins as the server has them", () => {
    expect(lookChoices(SKINS)).toEqual(["light", "dark", "auto", "matrix", "reef"]);
  });

  it("opens from the bar's Skin button (nothing read before) with the shown skin picked", async () => {
    expect($(".sk-car")).toBeNull();
    expect(fetched).toEqual([]);
    expect($(".cz-look")!.getAttribute("aria-expanded")).toBe("false");
    await open();
    expect(fetched).toEqual([{ url: "/api/settings/appearance", method: "GET", body: null }]);
    expect($(".cz-look")!.getAttribute("aria-expanded")).toBe("true");
    expect(cards().map((c) => `${c.dataset.look}:${c.querySelector(".sk-card-name")!.textContent}`)).toEqual([
      "light:Light",
      "dark:✓Dark",
      "auto:Auto",
      "matrix:Matrix",
      "reef:Reef",
    ]);
    expect(picked()).toEqual(["dark"]);
    // one Tab stop: the picked card
    expect(cards().map((c) => c.tabIndex)).toEqual([-1, 0, -1, -1, -1]);
    // Auto is drawn as the two base skins side by side
    expect($('[data-look="auto"] .ap-auto')!.querySelectorAll(".ap-preview")).toHaveLength(2);
  });

  it("a card picked is shown at once and nothing is saved", async () => {
    await open();
    await click('[data-look="matrix"]');
    expect(shows).toEqual([{ revision: 4, skin: "matrix" }]);
    expect(picked()).toEqual(["matrix"]);
    expect(customizeState().editing!.look).toEqual({ start: { revision: 4, doc: START }, skin: "matrix" });
    expect(draftChanged()).toBe(true);
    expect(fetched.filter((f) => f.method === "POST")).toEqual([]);
    // the original stays the start: picking the shown one back is no change
    await click('[data-look="dark"]');
    expect(customizeState().editing!.look!.start.doc.skin).toBe("dark");
    expect(draftChanged()).toBe(false);
  });

  it("← → and End pick the card beside, with the focus on it", async () => {
    await open();
    $<HTMLElement>('[data-look="dark"]')!.focus();
    key("ArrowRight");
    expect(picked()).toEqual(["auto"]);
    expect(document.activeElement).toBe($('[data-look="auto"]'));
    key("End");
    expect(picked()).toEqual(["reef"]);
    key("ArrowRight"); // the last stays the last
    expect(picked()).toEqual(["reef"]);
    key("Home");
    key("ArrowLeft");
    expect(picked()).toEqual(["light"]);
    expect(shown.doc.skin).toBe("light");
  });

  it("Done saves ONE Appearance revision when only the skin changed", async () => {
    await open();
    await click('[data-look="reef"]');
    answers.push({ status: 200, body: appearance(5, { ...START, skin: "reef" }) });
    await click(".cz-actions .primary");
    const posts = fetched.filter((f) => f.method === "POST");
    expect(posts).toEqual([
      { url: "/api/settings/appearance", method: "POST", body: { base: 4, doc: { ...START, skin: "reef" } } },
    ]);
    expect(customizeState().editing).toBeNull();
    expect(shown).toEqual({ revision: 5, doc: { ...START, skin: "reef" } });
    expect($(".flash-text")!.textContent).toBe("Skin saved · Appearance revision 5");
  });

  it("Done with the navbar changed too saves the layout, then the Appearance", async () => {
    await open();
    await click('[data-look="matrix"]');
    act(() => editNav((nav) => nav.map((n) => (n.id === "reports" ? { ...n, hidden: true } : n))));
    answers.push({
      status: 200,
      body: {
        revision: { id: 8, author: "op", at: 1 },
        doc: WIRE,
        added: {},
        default: WIRE,
        sizes: [],
        history: [],
        revisions: 8,
      },
    });
    answers.push({ status: 200, body: appearance(5, { ...START, skin: "matrix" }) });
    await click(".cz-actions .primary");
    expect(fetched.filter((f) => f.method === "POST").map((f) => f.url)).toEqual([
      "/api/settings/layout",
      "/api/settings/appearance",
    ]);
    expect($(".flash-text")!.textContent).toBe("Layout saved · revision 8 · skin saved · Appearance revision 5");
  });

  it("Cancel puts the skin shown before back and saves nothing", async () => {
    await open();
    await click('[data-look="matrix"]');
    await click(".cz-actions .btn:nth-child(2)"); // Cancel
    expect(shown).toEqual({ revision: 4, doc: START });
    expect(customizeState().editing).toBeNull();
    expect(fetched.filter((f) => f.method === "POST")).toEqual([]);
  });

  it("a refused Appearance save keeps the mode, the draft and the skin shown", async () => {
    await open();
    await click('[data-look="matrix"]');
    answers.push({ status: 503, body: { error: "database is locked" } });
    await click(".cz-actions .primary");
    expect(customizeState().editing!.look!.skin).toBe("matrix");
    expect(shown.doc.skin).toBe("matrix");
    expect($(".flash-text")!.textContent).toBe("Not saved — 503 · database is locked");
  });

  it("a parked draft puts the skin back; the next switch-on shows its pick again", async () => {
    await open();
    await click('[data-look="reef"]');
    act(() => parkDraft());
    expect(shown.doc.skin).toBe("dark");
    act(() => enterCustomize());
    expect(shown.doc.skin).toBe("reef");
    expect(customizeState().editing!.look!.skin).toBe("reef");
  });

  it("a 409 on the Appearance save shows the newest, leaves the mode and says so", async () => {
    await open();
    await click('[data-look="matrix"]');
    answers.push({ status: 409, body: { error: "revision 6 is newer" } });
    answers.push({ status: 200, body: appearance(6, { ...START, skin: "light" }) });
    await click(".cz-actions .primary");
    expect(customizeState().editing).toBeNull();
    expect(shown).toEqual({ revision: 6, doc: { ...START, skin: "light" } });
    expect($(".flash-text")!.textContent).toMatch(/^Not saved: someone saved meanwhile.*409/);
  });

  it("a 409 on the layout save puts the skin shown before back (nothing of the draft is saved)", async () => {
    await open();
    await click('[data-look="matrix"]');
    act(() => editNav((nav) => nav.map((n) => (n.id === "reports" ? { ...n, hidden: true } : n))));
    answers.push({ status: 409, body: { error: "revision 8 is newer" } });
    answers.push({
      status: 200,
      body: {
        revision: { id: 8, author: "op", at: 1 },
        doc: WIRE,
        added: {},
        default: WIRE,
        sizes: [],
        history: [],
        revisions: 8,
      },
    });
    await click(".cz-actions .primary");
    expect(customizeState().editing).toBeNull();
    expect(shown).toEqual({ revision: 4, doc: START });
    expect(fetched.filter((f) => f.method === "POST").map((f) => f.url)).toEqual(["/api/settings/layout"]);
  });

  it("a parked draft of a page with widgets shows its pick again when the page returns", async () => {
    // the mode switched on over Today (beforeEach switched it on over a page without widgets)
    act(() => resetCustomizeForTest());
    const leave = registerPage("today");
    act(() => enterCustomize());
    expect(customizeState().editing!.page).toBe("today");
    await open();
    await click('[data-look="reef"]');
    act(() => {
      parkDraft();
      leave();
    });
    expect(shown.doc.skin).toBe("dark");
    act(() => {
      registerPage("today");
    });
    expect(shown.doc.skin).toBe("reef");
    expect(customizeState().editing!.look!.skin).toBe("reef");
  });

  it("the track scrolls itself to the pick — never scrollIntoView, which scrolls the page too", async () => {
    const into = vi.fn();
    const to = vi.fn();
    vi.spyOn(HTMLElement.prototype, "scrollIntoView").mockImplementation(into);
    vi.spyOn(HTMLElement.prototype, "scrollTo").mockImplementation(to);
    await open();
    await click('[data-look="matrix"]');
    expect(into).not.toHaveBeenCalled();
    expect(to).toHaveBeenCalled();
  });

  it("‹ › are not drawn while every card fits; the head counts the pick among the skins", async () => {
    await open();
    // happy-dom lays nothing out: every width 0 — nothing to scroll
    expect(host.querySelectorAll(".sk-car-nav")).toHaveLength(0);
    expect($(".sk-car-count")!.textContent).toBe("2 / 5");
    await click('[data-look="reef"]');
    expect($(".sk-car-count")!.textContent).toBe("5 / 5");
  });

  it("‹ › are off at the track's ends", async () => {
    await open();
    const track = $(".sk-car-track")!;
    const box = (left: number) => {
      Object.defineProperty(track, "scrollWidth", { value: 600, configurable: true });
      Object.defineProperty(track, "clientWidth", { value: 300, configurable: true });
      Object.defineProperty(track, "scrollLeft", { value: left, configurable: true });
      act(() => {
        track.dispatchEvent(new Event("scroll"));
      });
    };
    const off = () =>
      [...host.querySelectorAll<HTMLButtonElement>(".sk-car-nav")].map((b) => `${b.dataset.page}:${b.disabled}`);
    box(0);
    expect(off()).toEqual(["prev:true", "next:false"]);
    box(150);
    expect(off()).toEqual(["prev:false", "next:false"]);
    box(300);
    expect(off()).toEqual(["prev:false", "next:true"]);
  });

  it("a failed read of the skins is said in place (beside the skins last read, when there are some)", async () => {
    answers.push({ status: 503, body: { error: "database is locked" } });
    await click(".cz-look");
    expect($('[role="alert"]')!.textContent).toContain("503 · database is locked");
  });

  it("a second click while the switch still glides is ignored: never entered twice (reviewer, 4aaa8f1c)", async () => {
    await act(async () => {
      await leaveCustomize(false);
    });
    expect(customizeState().editing).toBeNull();
    vi.spyOn(window, "matchMedia").mockImplementation((q: string) => ({ matches: false, media: q }) as MediaQueryList);
    let run: () => void = () => undefined;
    let started = 0;
    (document as { startViewTransition?: unknown }).startViewTransition = (update: () => void) => (
      started++,
      {
        updateCallbackDone: new Promise<void>((done) => {
          run = () => {
            update();
            done();
          };
        }),
      }
    );
    try {
      enterCustomize();
      expect(customizeState().editing).toBeNull(); // the browser runs the change a frame later
      enterCustomize(); // a second click meanwhile …
      expect(await leaveCustomize(false)).toBeNull(); // … and a leave: both ignored
      expect(started).toBe(1);
      act(() => run());
      await settle();
      expect(customizeState().editing).not.toBeNull();
      await act(async () => {
        await leaveCustomize(false);
      });
      act(() => run());
      await settle();
      expect(customizeState().editing).toBeNull();
    } finally {
      delete (document as { startViewTransition?: unknown }).startViewTransition;
    }
  });
});
