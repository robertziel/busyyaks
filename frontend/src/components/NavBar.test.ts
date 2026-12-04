// @vitest-environment happy-dom
// The header's navbar (card #776) rendered: the layout's links in their order (hidden ones not there, the deployment's
// own in-app links between them) and, in Customize mode, its controls — a keyboard move, hide / add back, an own link
// added (refused when it is no in-app path), edited and removed, Esc closing the form only — and the ONE revision Done
// saves with the navbar in it. The frame's bar on a page without widgets, and leaving such a page saving the draft.
import { act, createElement, useEffect } from "react";
import { createRoot, type Root } from "react-dom/client";
import { MemoryRouter, Route, Routes, useNavigate } from "react-router-dom";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { customizeState, enterCustomize, parkDraft, resetCustomizeForTest, useCustomize } from "../lib/customize";
import { resetLayoutForTest, type LayoutDoc, type NavItem } from "../lib/layout";
import { CustomizeBar, CustomizeSwitch, useLeaveSaves } from "./Customize";
import { FlashProvider, useFlash } from "./Flash";
import { NavBar } from "./NavBar";

const DOC: LayoutDoc = {
  today: [{ id: "stats", size: "full", hidden: false }],
};
const DEFAULT_NAV: NavItem[] = ["today", "projects", "reports", "github", "session-boards"].map((id) => ({
  id,
  hidden: false,
}));
const LINK: NavItem = {
  id: "link-b1",
  label: "Busy board",
  path: "/projects/busy?tab=board",
  hidden: false,
};
const wire = (nav: NavItem[]) => ({ ...DOC, nav });

let root: Root;
let host: HTMLElement;
let fetched: { url: string; method: string; body: unknown }[];
let answers: { status: number; body: unknown }[];
let go: (path: string) => void;

function Frame() {
  const { flash } = useFlash();
  const { editing } = useCustomize();
  const navigate = useNavigate();
  // the test's handle on the router: set after render (an effect), never during it
  useEffect(() => {
    go = (path) => void navigate(path);
  }, [navigate]);
  useLeaveSaves();
  return createElement(
    "div",
    null,
    createElement(NavBar),
    createElement(CustomizeSwitch),
    flash && createElement("p", { className: "flash-text" }, flash.text),
    editing && editing.page === null && createElement(CustomizeBar),
  );
}

const meta = (name: string, content: string) => {
  const tag = document.createElement("meta");
  tag.name = name;
  tag.content = content;
  document.head.appendChild(tag);
};
const mount = (nav: NavItem[] = DEFAULT_NAV, at = "/projects/busy?tab=board") => {
  meta("layout", JSON.stringify({ revision: 7, doc: wire(nav), default: wire(DEFAULT_NAV) }));
  return act(() =>
    root.render(
      createElement(
        MemoryRouter,
        { initialEntries: [at] },
        createElement(
          FlashProvider,
          null,
          createElement(Routes, null, createElement(Route, { path: "*", element: createElement(Frame) })),
        ),
      ),
    ),
  );
};
const $ = <T extends HTMLElement = HTMLElement>(sel: string) => host.querySelector<T>(sel);
const links = () =>
  [...host.querySelectorAll<HTMLAnchorElement>("nav a")].map((a) => `${a.textContent}=${a.getAttribute("href")}`);
const chips = () => [...host.querySelectorAll<HTMLElement>("[data-nav]")].map((el) => el.dataset.nav);
const click = (sel: string) =>
  act(async () => {
    const el = $(sel);
    if (!el) throw new Error(`nothing matches ${sel}`);
    el.click();
    await Promise.resolve();
  });
const named = (label: string) => `[aria-label="${label}"]`;
const type = (sel: string, value: string) =>
  act(() => {
    const el = $<HTMLInputElement>(sel)!;
    Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value")!.set!.call(el, value);
    el.dispatchEvent(new Event("input", { bubbles: true }));
  });
const submit = () =>
  act(async () => {
    $<HTMLFormElement>(".nv-form")!.requestSubmit();
    await Promise.resolve();
  });
const saved = (nav: NavItem[], id: number) => ({
  status: 200,
  body: {
    revision: { id, author: "op", at: 1 },
    doc: wire(nav),
    added: {},
    default: wire(DEFAULT_NAV),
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
    vi.fn((url: string, init: RequestInit = {}) => {
      fetched.push({
        url,
        method: init.method ?? "GET",
        body: init.body ? JSON.parse(init.body as string) : null,
      });
      const a = answers.shift();
      if (!a) throw new Error(`unexpected fetch ${url}`);
      return Promise.resolve(new Response(JSON.stringify(a.body), { status: a.status }));
    }),
  );
  host = document.createElement("div");
  document.body.appendChild(host);
  root = createRoot(host);
});
afterEach(() => {
  act(() => root.unmount());
  host.remove();
  document.head.querySelectorAll("meta").forEach((m) => m.remove());
  resetLayoutForTest();
  resetCustomizeForTest();
  vi.unstubAllGlobals();
});

describe("NavBar", () => {
  it("off: the layout's links in its order, hidden ones not there, own links as in-app links", () => {
    mount([
      { id: "github", hidden: false },
      LINK,
      { id: "today", hidden: false },
      { id: "projects", hidden: true },
      { id: "reports", hidden: false },
      { id: "session-boards", hidden: false },
    ]);
    expect(links()).toEqual([
      "GitHub=/github",
      "Busy board=/projects/busy?tab=board",
      "Today=/",
      "Reports=/reports",
      "Session boards=/session-boards",
    ]);
    expect($("nav")!.getAttribute("aria-label")).toBe("Pages");
    expect($(".nv-btn, .nv-new")).toBeNull();
  });

  it("on: chips with controls; a keyboard move keeps the focus, says the place; hide → + adds it back", async () => {
    mount();
    await click('[role="switch"]');
    expect(host.querySelectorAll("nav a")).toHaveLength(0);
    expect(chips()).toEqual(["today", "projects", "reports", "github", "session-boards"]);
    expect($(".cz-bar .cz-hint")!.textContent).toMatch(/^Drag a navbar link by its name/);
    // a tap on a name focuses it (never a Tab stop): on a phone its chip's tools open while it holds the focus
    expect($('[data-nav="today"] .nv-handle')!.tabIndex).toBe(-1);
    expect(host.querySelectorAll('[data-nav="today"] .nv-tools [data-move]')).toHaveLength(2);
    expect($<HTMLButtonElement>(named("Move Today left"))!.disabled).toBe(true); // the edge
    await click(named("Move GitHub left"));
    expect(chips()).toEqual(["today", "projects", "github", "reports", "session-boards"]);
    expect(document.activeElement?.getAttribute("aria-label")).toBe("Move GitHub left");
    expect($(".nv-said")!.textContent).toBe("GitHub: place 3 of 5");
    await click(named("Hide Reports"));
    expect(chips()).toEqual(["today", "projects", "github", "session-boards"]);
    expect(document.activeElement?.getAttribute("aria-label")).toBe("Hide Session boards");
    await click(named("Add Reports back"));
    expect(chips()).toEqual(["today", "projects", "github", "reports", "session-boards"]);
    expect(document.activeElement?.getAttribute("aria-label")).toBe("Hide Reports");
  });

  it("+ Link: the current page first; a name and an in-app path, refused otherwise; edited; removed", async () => {
    mount();
    await click('[role="switch"]');
    await click(".nv-new");
    expect($<HTMLInputElement>(".nv-form input:nth-of-type(1)")).not.toBeNull();
    const [label, path] = [...host.querySelectorAll<HTMLInputElement>(".nv-form input")];
    expect(path!.value).toBe("/projects/busy?tab=board");
    await submit();
    expect($(".nv-form-note")!.textContent).toBe("Give it a name of 1–40 characters");
    expect(label!.getAttribute("aria-invalid")).toBe("true");
    type(".nv-form label:nth-of-type(1) input", "Busy board");
    type(".nv-form label:nth-of-type(2) input", "https://example.test/");
    await submit();
    expect($(".nv-form-note")!.textContent).toMatch(/^Only a page of this dashboard/);
    expect(chips()).not.toContain(expect.stringMatching(/^link-/));
    type(".nv-form label:nth-of-type(2) input", "/projects/busy?tab=board");
    await submit();
    expect($(".nv-form")).toBeNull();
    const own = chips().find((id) => id!.startsWith("link-"))!;
    expect(chips()).toEqual(["today", "projects", "reports", "github", "session-boards", own]);
    expect(document.activeElement?.getAttribute("aria-label")).toBe("Edit Busy board");
    await click(named("Edit Busy board"));
    type(".nv-form label:nth-of-type(1) input", "Board");
    await submit();
    expect($(`[data-nav="${own}"] .nv-handle`)!.textContent).toBe("Board");
    await click(named("Remove Board"));
    expect(chips()).toEqual(["today", "projects", "reports", "github", "session-boards"]);
    expect($(".nv-said")!.textContent).toBe("Board removed");
    // removed, not hidden: no "+ Board" chip to add it back, nothing of it left in the draft
    expect($(`[data-add="${own}"]`)).toBeNull();
    expect(customizeState().editing!.nav.some((s) => s.id === own)).toBe(false);
  });

  it("Esc closes the link form only: the mode stays on, nothing saved", async () => {
    mount();
    await click('[role="switch"]');
    await click(".nv-new");
    await act(async () => {
      $(".nv-form input")!.dispatchEvent(
        new KeyboardEvent("keydown", { key: "Escape", bubbles: true, cancelable: true }),
      );
      await Promise.resolve();
    });
    expect($(".nv-form")).toBeNull();
    expect(customizeState().editing).not.toBeNull();
    expect(document.activeElement?.classList.contains("nv-new")).toBe(true);
    expect(fetched).toEqual([]);
  });

  it("at most 12 own links: + Link is disabled and says why", async () => {
    const own = Array.from({ length: 12 }, (_, i) => ({
      ...LINK,
      id: `link-${i}`,
    }));
    mount([...DEFAULT_NAV, ...own]);
    await click('[role="switch"]');
    expect($<HTMLButtonElement>(".nv-new")!.disabled).toBe(true);
    expect($(".nv-new")!.title).toBe("At most 12 links of your own");
  });

  it("Done saves ONE revision with the navbar in it; the links show the saved order", async () => {
    mount();
    await click('[role="switch"]');
    await click(named("Move Projects left"));
    await click(named("Hide GitHub"));
    const want = [
      { id: "projects", hidden: false },
      { id: "today", hidden: false },
      { id: "reports", hidden: false },
      { id: "github", hidden: true }, // hidden in its place: + puts it back there
      { id: "session-boards", hidden: false },
    ];
    answers.push(saved(want, 8));
    await click(".cz-actions .primary");
    await act(async () => {
      await Promise.resolve();
    });
    expect(fetched).toEqual([
      {
        url: "/api/settings/layout",
        method: "POST",
        body: { base: 7, doc: wire(want) },
      },
    ]);
    expect(customizeState().editing).toBeNull();
    expect(links()).toEqual(["Projects=/projects", "Today=/", "Reports=/reports", "Session boards=/session-boards"]);
    expect($(".flash-text")!.textContent).toBe("Layout saved · revision 8");
  });

  it("Reset is the default navbar; Cancel drops the draft", async () => {
    mount([...[...DEFAULT_NAV].reverse(), LINK]);
    await click('[role="switch"]');
    await click(".cz-actions .btn"); // Reset
    expect(chips()).toEqual(["today", "projects", "reports", "github", "session-boards"]);
    await click(".cz-actions .btn:nth-child(2)"); // Cancel
    expect(links()[0]).toBe("Session boards=/session-boards");
    expect(fetched).toEqual([]);
  });

  it("a parked draft comes back at the next switch-on, on any page", () => {
    mount();
    act(() => enterCustomize());
    act(() => parkDraft());
    expect(customizeState().editing).toBeNull();
    act(() => enterCustomize());
    expect(customizeState()).toMatchObject({
      editing: { page: null, nav: DEFAULT_NAV },
      parked: null,
    });
  });
});

// the frame (components/Layout, useLeaveSaves) saves a draft when a page without widgets is left
describe("leaving a page without widgets", () => {
  const leave = (path: string) =>
    act(async () => {
      go(path);
      await new Promise((r) => setTimeout(r, 0));
    });
  it("saves the draft like the switch", async () => {
    mount();
    await click('[role="switch"]');
    await click(named("Hide GitHub"));
    answers.push(
      saved(
        DEFAULT_NAV.map((s) => ({ ...s, hidden: s.id === "github" })),
        8,
      ),
    );
    await leave("/reports");
    expect(fetched.map((f) => f.method)).toEqual(["POST"]);
    expect(customizeState()).toMatchObject({ editing: null, parked: null });
    expect(links()).not.toContain("GitHub=/github");
  });
  it("a failed save parks it: the next switch-on opens the mode on it", async () => {
    mount();
    await click('[role="switch"]');
    await click(named("Hide GitHub"));
    answers.push({ status: 503, body: { error: "database is locked" } });
    await leave("/reports");
    expect(customizeState().editing).toBeNull();
    expect($(".flash-text")!.textContent).toBe("Not saved — 503 · database is locked");
    await click('[role="switch"]');
    expect(chips()).toEqual(["today", "projects", "reports", "session-boards"]);
  });
  it("a search change on the same page saves nothing", async () => {
    mount();
    await click('[role="switch"]');
    await click(named("Hide GitHub"));
    await leave("/projects/busy?tab=files");
    expect(fetched).toEqual([]);
    expect(customizeState().editing).not.toBeNull();
  });
});
