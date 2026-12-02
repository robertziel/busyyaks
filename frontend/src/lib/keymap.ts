// The app's keyboard shortcuts in one registry (card #752): every action the app binds — its
// default combo(s) and the one this browser chose over them (Settings → Shortcuts). A keyboard belongs to a device, so
// the choices are this browser's (localStorage `busyyaks.keymap`, like the dictation key, lib/dictationShortcut): a
// stored value that is no usable combo is said on the settings page and binds nothing — never silently replaced. A
// stored map that is not readable at all (no JSON object) binds no app key and is said the same way, on every action;
// only an explicit Record / Off / Default replaces it.
// One listener (useKeymap, in Layout) runs an action by firing the `busyyaks:action` event; the cheatsheet
// (KeysHelp) and the command palette (Search) read this list. The board's own keys are the engine's (`?` on a board).
import { t } from "../i18n/shell";
import { comboKeys, comboLabel, comboRefusal, matchesCombo, parseCombo, type KeyCombo } from "../vendor/agents_kanban";
import { readShortcut } from "./dictationShortcut";

export const KEYMAP_KEY = "busyyaks.keymap";
export const ACTION_EVENT = "busyyaks:action";
export const KEYMAP_CHANGED = "busyyaks:keymap";

export type ActionId =
  | "search"
  | "keys"
  | "nav.today"
  | "nav.projects"
  | "nav.reports"
  | "nav.github"
  | "nav.appearance"
  | "skin.next"
  | "wallpaper.next"
  | "customize";
export type Group = "app" | "go" | "look";
export type Action = { id: ActionId; group: Group; label: () => string; defaults: (mac: boolean) => KeyCombo[] };

const k = (code: string, mods: Partial<Omit<KeyCombo, "code">> = {}): KeyCombo => ({
  code,
  alt: false,
  ctrl: false,
  meta: false,
  shift: false,
  ...mods,
});
// ⌘ on a Mac, Ctrl elsewhere — and Ctrl on a Mac too, as the search key always took both
const primary = (code: string) => (mac: boolean) =>
  mac ? [k(code, { meta: true }), k(code, { ctrl: true })] : [k(code, { ctrl: true })];
const altShift = (code: string) => () => [k(code, { alt: true, shift: true })];

export const ACTIONS: Action[] = [
  { id: "search", group: "app", label: () => t("keys.search"), defaults: primary("KeyK") },
  { id: "keys", group: "app", label: () => t("keys.cheatsheet"), defaults: primary("Slash") },
  { id: "nav.today", group: "go", label: () => t("nav.today"), defaults: altShift("Digit1") },
  { id: "nav.projects", group: "go", label: () => t("nav.projects"), defaults: altShift("Digit2") },
  { id: "nav.reports", group: "go", label: () => t("nav.reports"), defaults: altShift("Digit3") },
  { id: "nav.github", group: "go", label: () => t("nav.github"), defaults: altShift("Digit4") },
  { id: "nav.appearance", group: "go", label: () => t("settings.appearance"), defaults: altShift("Digit0") },
  { id: "skin.next", group: "look", label: () => t("keys.skinNext"), defaults: altShift("KeyT") },
  { id: "wallpaper.next", group: "look", label: () => t("keys.wallpaperNext"), defaults: altShift("KeyW") },
  { id: "customize", group: "look", label: () => t("keys.customize"), defaults: altShift("KeyC") },
];
export const ROUTES: Partial<Record<ActionId, string>> = {
  "nav.today": "/",
  "nav.projects": "/projects",
  "nav.reports": "/reports",
  "nav.github": "/github",
  "nav.appearance": "/settings/appearance",
};

type Storage = Pick<globalThis.Storage, "getItem" | "setItem">;
const store = (): Storage | null => {
  try {
    return window.localStorage;
  } catch {
    return null;
  }
};

// one action's keys: the combos it answers (none = unbound), whether this browser chose them, and why a stored choice
// binds nothing
export type Binding = { combos: KeyCombo[]; stored: boolean; error: string | null };
export type Keymap = Record<ActionId, Binding>;

// the stored choices: {map} (nothing stored, or storage blocked: none), or {error} when what is stored is no JSON object
type Raw = { map: Record<string, unknown>; error: string | null };
function readRaw(s: Storage | null): Raw {
  let raw: string | null = null;
  try {
    raw = s ? s.getItem(KEYMAP_KEY) : null;
  } catch {
    raw = null;
  }
  if (raw === null) return { map: {}, error: null };
  let v: unknown;
  try {
    v = JSON.parse(raw);
  } catch {
    return { map: {}, error: t("keys.unreadable") };
  }
  return v && typeof v === "object" && !Array.isArray(v)
    ? { map: v as Record<string, unknown>, error: null }
    : { map: {}, error: t("keys.unreadable") };
}

// why this browser's stored keys are not readable at all, or null (Settings → Shortcuts says it once)
export const keymapError = (s: Storage | null = store()): string | null => readRaw(s).error;

export function readKeymap(mac: boolean, s: Storage | null = store()): Keymap {
  const { map: raw, error } = readRaw(s);
  const out = {} as Keymap;
  for (const a of ACTIONS) {
    if (error) {
      out[a.id] = { combos: [], stored: true, error };
      continue;
    }
    if (!(a.id in raw)) {
      out[a.id] = { combos: a.defaults(mac), stored: false, error: null };
      continue;
    }
    const v = raw[a.id];
    if (v === "none") {
      out[a.id] = { combos: [], stored: true, error: null };
      continue;
    }
    const combo = parseCombo(v);
    const why = combo && comboRefusal(combo);
    out[a.id] =
      combo && !why
        ? { combos: [combo], stored: true, error: null }
        : { combos: [], stored: true, error: why ? t("keys.notUsableWhy", { why }) : t("keys.notUsable") };
  }
  return out;
}

const same = (a: KeyCombo, b: KeyCombo) =>
  a.code === b.code && a.alt === b.alt && a.ctrl === b.ctrl && a.meta === b.meta && a.shift === b.shift;

// the action (or the dictation key) a combo is already bound to, other than `except`
export function takenBy(c: KeyCombo, map: Keymap, except: ActionId | null): string | null {
  for (const a of ACTIONS) if (a.id !== except && map[a.id].combos.some((x) => same(x, c))) return a.label();
  const dictation = readShortcut().combo;
  if (dictation && same(dictation, c)) return t("keys.dictation");
  return null;
}

// combo = the new key; null = unbound; "default" = forget the choice. → why it is refused, or null when saved
export function writeKey(
  id: ActionId,
  v: KeyCombo | null | "default",
  mac: boolean,
  s: Storage | null = store(),
): string | null {
  if (v && v !== "default") {
    const why = comboRefusal(v);
    if (why) return why;
    const other = takenBy(v, readKeymap(mac, s), id);
    if (other) return t("keys.takenBy", { action: other });
  }
  if (!s) return t("keys.storageBlocked");
  // an unreadable stored map is replaced by this explicit choice (the others back to their defaults)
  const raw = readRaw(s).map;
  if (v === "default") delete raw[id];
  else raw[id] = v === null ? "none" : v;
  try {
    s.setItem(KEYMAP_KEY, JSON.stringify(raw));
  } catch {
    return t("keys.storageBlocked");
  }
  document.dispatchEvent(new CustomEvent(KEYMAP_CHANGED));
  return null;
}

type KeyEventLike = Pick<KeyboardEvent, "code" | "altKey" | "ctrlKey" | "metaKey" | "shiftKey">;

// the action a keydown runs, or null. In a text field only a combo with Ctrl / ⌘ runs (Alt+Shift+… types there).
export function actionFor(e: KeyEventLike, map: Keymap, inField: boolean): ActionId | null {
  for (const a of ACTIONS) {
    const hit = map[a.id].combos.find((c) => matchesCombo(e, c));
    if (hit && (!inField || hit.ctrl || hit.meta)) return a.id;
  }
  return null;
}

export const runAction = (id: ActionId) => document.dispatchEvent(new CustomEvent(ACTION_EVENT, { detail: id }));

// subscribe to one action (from the keys, the palette or the cheatsheet)
export function onAction(id: ActionId, fn: () => void): () => void {
  const h = (e: Event) => {
    if ((e as CustomEvent<ActionId>).detail === id) fn();
  };
  document.addEventListener(ACTION_EVENT, h);
  return () => document.removeEventListener(ACTION_EVENT, h);
}

// a combination as text: the engine's label, a punctuation key by its character ("Ctrl+/", not "Ctrl+Slash")
const PUNCT: Record<string, string> = {
  Slash: "/",
  Backslash: "\\",
  Period: ".",
  Comma: ",",
  Semicolon: ";",
  Quote: "'",
  BracketLeft: "[",
  BracketRight: "]",
  Minus: "-",
  Equal: "=",
  Backquote: "`",
};
export const keyText = (c: KeyCombo, mac: boolean): string => {
  const ch = PUNCT[c.code];
  if (!ch) return comboLabel(c, mac);
  const mods = comboLabel({ ...c, code: "" }, mac);
  return mac ? mods + ch : mods ? `${mods}+${ch}` : ch;
};
// the same as key caps (Settings → Shortcuts): ["Ctrl", "/"], never ["Ctrl", "Slash"]
export const keyCaps = (c: KeyCombo, mac: boolean): string[] => {
  const ch = PUNCT[c.code];
  return ch ? [...comboKeys({ ...c, code: "" }, mac), ch] : comboKeys(c, mac);
};

// a page's own "/" (focus its filter) is the bare key only: Ctrl+/ / ⌘/ is the keyboard cheatsheet
export const bareSlash = (e: Pick<KeyboardEvent, "key" | "ctrlKey" | "metaKey" | "altKey">): boolean =>
  e.key === "/" && !e.ctrlKey && !e.metaKey && !e.altKey;
