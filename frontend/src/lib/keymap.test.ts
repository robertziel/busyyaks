// The app's key registry (card #752): defaults per platform, this browser's choices over them ("none", a combo, a
// stored value that binds nothing and says why), writes that refuse a key the browser owns or another action has, and
// which action a keydown runs (in a text field only a Ctrl / ⌘ combo).
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import {
  actionFor,
  ACTIONS,
  bareSlash,
  keyCaps,
  KEYMAP_KEY,
  keymapError,
  keyText,
  readKeymap,
  takenBy,
  writeKey,
} from "./keymap";

function mem(init: Record<string, unknown> | null = null) {
  const m = new Map<string, string>(init ? [[KEYMAP_KEY, JSON.stringify(init)]] : []);
  return {
    m,
    getItem: (k: string) => m.get(k) ?? null,
    setItem: (k: string, v: string) => void m.set(k, v),
  };
}
const key = (code: string, mods: { alt?: boolean; ctrl?: boolean; meta?: boolean; shift?: boolean } = {}) => ({
  code,
  alt: false,
  ctrl: false,
  meta: false,
  shift: false,
  ...mods,
});
const ev = (code: string, mods: { alt?: boolean; ctrl?: boolean; meta?: boolean; shift?: boolean } = {}) => ({
  code,
  altKey: !!mods.alt,
  ctrlKey: !!mods.ctrl,
  metaKey: !!mods.meta,
  shiftKey: !!mods.shift,
});

let dispatched = 0;
beforeEach(() => {
  dispatched = 0;
  vi.stubGlobal("document", { dispatchEvent: () => dispatched++ });
});
afterEach(() => vi.unstubAllGlobals());

describe("keymap", () => {
  it("defaults: ⌘K and Ctrl+K on a Mac, Ctrl+K elsewhere; Alt+Shift+digits go to pages", () => {
    const mac = readKeymap(true, mem());
    expect(mac.search.combos).toEqual([key("KeyK", { meta: true }), key("KeyK", { ctrl: true })]);
    expect(readKeymap(false, mem()).search.combos).toEqual([key("KeyK", { ctrl: true })]);
    expect(mac["nav.today"]).toEqual({
      combos: [key("Digit1", { alt: true, shift: true })],
      stored: false,
      error: null,
    });
    expect(Object.keys(mac)).toEqual(ACTIONS.map((a) => a.id));
  });

  it("a stored combo or none replaces the defaults; a refused or malformed one binds nothing and says why", () => {
    const map = readKeymap(
      false,
      mem({
        keys: key("KeyH", { alt: true }),
        "skin.next": "none",
        search: key("KeyS", { ctrl: true }),
        "nav.today": 7,
      }),
    );
    expect(map.keys).toEqual({ combos: [key("KeyH", { alt: true })], stored: true, error: null });
    expect(map["skin.next"]).toEqual({ combos: [], stored: true, error: null });
    expect(map.search.combos).toEqual([]);
    expect(map.search.error).toMatch(/not usable: /);
    expect(map["nav.today"]).toMatchObject({ combos: [], error: "the saved key is not usable" });
  });

  it("writes: a combo, none and default; refuses a browser key and another action's", () => {
    const s = mem();
    expect(writeKey("keys", key("KeyH", { alt: true }), false, s)).toBeNull();
    expect(JSON.parse(s.m.get(KEYMAP_KEY)!)).toEqual({ keys: key("KeyH", { alt: true }) });
    expect(writeKey("skin.next", null, false, s)).toBeNull();
    expect(writeKey("keys", "default", false, s)).toBeNull();
    expect(JSON.parse(s.m.get(KEYMAP_KEY)!)).toEqual({ "skin.next": "none" });
    expect(dispatched).toBe(3);
    expect(writeKey("keys", key("KeyW", { ctrl: true }), false, s)).toMatch(/./); // closes the tab
    expect(writeKey("keys", key("KeyH"), false, s)).toMatch(/./); // a plain key types
    expect(writeKey("keys", key("Digit2", { alt: true, shift: true }), false, s)).toBe("already the key of Projects");
    expect(writeKey("keys", key("KeyR", { alt: true }), false, s)).toBe(
      "already the key of Hold to dictate (in a card)",
    );
    expect(writeKey("keys", key("KeyH", { alt: true }), false, null)).toMatch(/storage is blocked/);
    expect(dispatched).toBe(3);
  });

  it("takenBy: the action a combo already runs, but the one asked about", () => {
    const map = readKeymap(false, mem());
    expect(takenBy(key("KeyT", { alt: true, shift: true }), map, null)).toBe("Next skin");
    expect(takenBy(key("KeyT", { alt: true, shift: true }), map, "skin.next")).toBeNull();
  });

  it("actionFor: the action of a keydown; in a text field only a Ctrl / ⌘ combo runs", () => {
    const map = readKeymap(true, mem());
    expect(actionFor(ev("KeyK", { meta: true }), map, false)).toBe("search");
    expect(actionFor(ev("KeyK", { meta: true }), map, true)).toBe("search");
    expect(actionFor(ev("Digit3", { alt: true, shift: true }), map, false)).toBe("nav.reports");
    expect(actionFor(ev("Digit3", { alt: true, shift: true }), map, true)).toBeNull();
    expect(actionFor(ev("KeyK"), map, false)).toBeNull();
  });

  it("keyText: a punctuation key by its character", () => {
    expect(keyText(key("Slash", { ctrl: true }), false)).toBe("Ctrl+/");
    expect(keyText(key("Slash", { meta: true }), true)).toBe("⌘/");
    expect(keyText(key("KeyK", { ctrl: true }), false)).toBe("Ctrl+K");
  });

  it("bareSlash: a page's own / is the bare key; Ctrl+/ and ⌘/ are left to the cheatsheet", () => {
    const k = (m: Partial<Record<"ctrlKey" | "metaKey" | "altKey", boolean>>) => ({
      key: "/",
      ctrlKey: false,
      metaKey: false,
      altKey: false,
      ...m,
    });
    expect(bareSlash(k({}))).toBe(true);
    expect(bareSlash(k({ ctrlKey: true }))).toBe(false);
    expect(bareSlash(k({ metaKey: true }))).toBe(false);
    expect(bareSlash({ ...k({}), key: "?" })).toBe(false);
  });
  it("an unreadable stored map binds no key and says so on every action — replaced only by an explicit write (m14)", () => {
    for (const bad of ["{not json", "[1, 2]", '"a string"']) {
      const s = mem();
      s.m.set(KEYMAP_KEY, bad);
      const map = readKeymap(false, s);
      expect(keymapError(s)).toBe("this browser's saved keys are not readable");
      for (const a of ACTIONS) expect(map[a.id]).toEqual({ combos: [], stored: true, error: keymapError(s) });
      expect(actionFor(ev("KeyK", { ctrl: true }), map, false)).toBeNull();
      expect(s.m.get(KEYMAP_KEY)).toBe(bad); // reading never rewrites it
    }
    const s = mem();
    s.m.set(KEYMAP_KEY, "{not json");
    expect(writeKey("keys", "default", false, s)).toBeNull(); // the user's explicit Default replaces it
    expect(keymapError(s)).toBeNull();
    expect(readKeymap(false, s).search.combos).toEqual([key("KeyK", { ctrl: true })]);
    expect(mem().getItem(KEYMAP_KEY)).toBeNull();
    expect(keymapError(mem())).toBeNull();
  });

  it("key caps write a punctuation key by its character, like the cheatsheet (design m11)", () => {
    expect(keyCaps(key("Slash", { ctrl: true }), false)).toEqual(["Ctrl", "/"]);
    expect(keyCaps(key("KeyK", { ctrl: true, shift: true }), false)).toEqual(["Ctrl", "Shift", "K"]);
    expect(keyCaps(key("Slash", { meta: true }), true)).toEqual(["⌘", "/"]);
  });
});
