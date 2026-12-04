// The deployment's page layouts (card #752, Customize mode): which widgets a page shows, in which order and how wide —
// a database revision (Busyyaks::LayoutSettings) every browser and device shares. The page's head carries the current
// one (<meta name="layout"> {revision, doc, default}), so a page renders its saved widgets at once; a save posts ONE new
// revision based on the one the page shows. Someone saved in between (409): the newest is read and shown, the error is
// thrown. The server decides what a widget missing from a stored revision gets (after the stored ones, as the default
// has it) — here a document that does not name exactly a page's widgets is a broken page, thrown, never patched.
// The header's navbar (card #776) is the document's `nav`: the built-in page links in their order (hidden or shown)
// and the deployment's own links between them ({id: "link-…", label, path}: an IN-APP path only) — kept apart from
// the widget pages here (LayoutState.nav), joined again for a save.
import { useSyncExternalStore } from "react";
import { ApiError, apiGet, apiPost } from "../api";

export const LAYOUT = "/api/settings/layout";
export const SIZES = ["full", "half"] as const;
export type WidgetSize = (typeof SIZES)[number];
export type Slot = { id: string; size: WidgetSize; hidden: boolean };
export type LayoutDoc = Record<string, Slot[]>;
// a navbar entry: a built-in link {id, hidden} or one of the deployment's own {id: "link-…", label, path, hidden}
export type NavItem = { id: string; hidden: boolean; label?: string; path?: string };
export type LayoutState = {
  revision: number;
  doc: LayoutDoc;
  nav: NavItem[];
  default: LayoutDoc;
  defaultNav: NavItem[];
};
type WireDoc = Record<string, unknown[]>; // the server's document: the widget pages and `nav`
export type LayoutData = {
  revision: { id: number; author: string; at: number };
  doc: WireDoc;
  added: Record<string, string[]>;
  default: WireDoc;
  sizes: WidgetSize[];
  history: { id: number; author: string; at: number }[];
  revisions: number;
};

// the Today page's widgets (routes/Today.tsx renders each): the ids Busyyaks::LayoutSettings::PAGES names
export const TODAY_WIDGETS = ["stats", "commits", "merged", "report", "daily", "year", "week", "projects"] as const;
export type TodayWidget = (typeof TODAY_WIDGETS)[number];

// the built-in navbar links (Busyyaks::LayoutSettings SEED["nav"]) → where each goes; an own link's id, the limits
export const NAV_LINKS = {
  today: "/",
  projects: "/projects",
  reports: "/reports",
  github: "/github",
  "session-boards": "/session-boards",
} as const;
export type NavLinkId = keyof typeof NAV_LINKS;
export const isBuiltinLink = (id: string): id is NavLinkId => Object.hasOwn(NAV_LINKS, id);
export const LINK_ID = /^link-[a-z0-9]{1,16}$/;
export const LABEL_MAX = 40;
export const PATH_MAX = 300;
export const LINKS_MAX = 12;

const isSlot = (s: unknown): s is Slot => {
  if (!s || typeof s !== "object") return false;
  const { id, size, hidden } = s as Record<string, unknown>;
  return typeof id === "string" && SIZES.includes(size as WidgetSize) && typeof hidden === "boolean";
};
const isDoc = (d: unknown): d is LayoutDoc =>
  !!d &&
  typeof d === "object" &&
  !Array.isArray(d) &&
  Object.values(d).every((l) => Array.isArray(l) && l.every(isSlot));

const isNavItem = (s: unknown): s is NavItem => {
  if (!s || typeof s !== "object") return false;
  const { id, hidden, label, path } = s as Record<string, unknown>;
  if (typeof id !== "string" || typeof hidden !== "boolean") return false;
  return isBuiltinLink(id)
    ? label === undefined && path === undefined
    : LINK_ID.test(id) && typeof label === "string" && typeof path === "string";
};
// a server document → its widget pages and its navbar; anything else (no nav, a malformed entry) → null
function split(doc: unknown): { doc: LayoutDoc; nav: NavItem[] } | null {
  if (!doc || typeof doc !== "object" || Array.isArray(doc)) return null;
  const { nav, ...pages } = doc as Record<string, unknown>;
  if (!Array.isArray(nav) || !nav.every(isNavItem) || !isDoc(pages)) return null;
  return { doc: pages, nav };
}
const toState = (revision: unknown, doc: unknown, def: unknown): LayoutState | null => {
  const now = split(doc);
  const was = split(def);
  if (typeof revision !== "number" || !now || !was) return null;
  return { revision, doc: now.doc, nav: now.nav, default: was.doc, defaultNav: was.nav };
};

// <meta name="layout">'s content → {revision, doc, nav, default, defaultNav}; a malformed one is a broken page
export function parseLayout(raw: string): LayoutState {
  const v = JSON.parse(raw) as { revision?: unknown; doc?: unknown; default?: unknown } | null;
  const state = v && toState(v.revision, v.doc, v.default);
  if (!state) throw new Error(`busyyaks: bad layout ${raw}`);
  return state;
}

// a page's widgets in `doc`: exactly `ids`, each once — anything else is a page and a server of two versions
export function pageSlots(doc: LayoutDoc, page: string, ids: readonly string[]): Slot[] {
  const slots = doc[page];
  if (!slots) throw new Error(`busyyaks: the layout has no page ${page} (it has: ${Object.keys(doc).join(", ")})`);
  const got = slots.map((s) => s.id);
  const missing = ids.filter((id) => !got.includes(id));
  const unknown = got.filter((id, i) => !ids.includes(id) || got.indexOf(id) !== i);
  if (missing.length || unknown.length)
    throw new Error(
      `busyyaks: the ${page} layout does not match this page's widgets` +
        (missing.length ? ` — missing: ${missing.join(", ")}` : "") +
        (unknown.length ? ` — not a widget (or twice): ${unknown.join(", ")}` : "") +
        ": reload the page",
    );
  return slots;
}

type Entry = { id: string; hidden: boolean }; // a widget or a navbar link: what the order edits need
export const shownSlots = <T extends Entry>(slots: T[]): T[] => slots.filter((s) => !s.hidden);
export const hiddenSlots = <T extends Entry>(slots: T[]): T[] => slots.filter((s) => s.hidden);
export const sameSlots = (a: Slot[], b: Slot[]): boolean =>
  a.length === b.length && a.every((s, i) => s.id === b[i]!.id && s.size === b[i]!.size && s.hidden === b[i]!.hidden);

const indexOf = (slots: Entry[], id: string): number => {
  const i = slots.findIndex((s) => s.id === id);
  if (i < 0) throw new Error(`busyyaks: no entry ${id} in ${slots.map((s) => s.id).join(", ")}`);
  return i;
};

// `id` one place up (-1) or down (1) among the widgets SHOWN (a hidden one in between is stepped over); at the edge
// the same list is returned
export function moveSlot<T extends Entry>(slots: T[], id: string, by: -1 | 1): T[] {
  const from = indexOf(slots, id);
  let to = from + by;
  while (slots[to]?.hidden) to += by;
  const target = slots[to];
  return target ? dropOnto(slots, id, target.id) : slots;
}

// `id` takes `target`'s place (a drag over it): after it when it came from before, before it when from after
export function dropOnto<T extends Entry>(slots: T[], id: string, target: string): T[] {
  const from = indexOf(slots, id);
  const to = indexOf(slots, target);
  if (from === to) return slots;
  const out = slots.slice();
  const [moved] = out.splice(from, 1);
  out.splice(to, 0, moved!);
  return out;
}

const patch = <T extends Entry>(slots: T[], id: string, over: Partial<T>): T[] => {
  const i = indexOf(slots, id);
  return slots.map((s, j) => (j === i ? { ...s, ...over } : s));
};
export const setHidden = <T extends Entry>(slots: T[], id: string, hidden: boolean): T[] =>
  patch(slots, id, { hidden } as Partial<T>);
export const setSize = (slots: Slot[], id: string, size: WidgetSize): Slot[] => patch(slots, id, { size });

// "position n of total" among the shown widgets (1-based), for the move announcement
export function placeOf(slots: Entry[], id: string): { n: number; total: number } {
  const shown = shownSlots(slots);
  return { n: indexOf(shown, id) + 1, total: shown.length };
}

// ── the navbar's own links ─────────────────────────────────────────────────────────────────────────────────────
export const sameNav = (a: NavItem[], b: NavItem[]): boolean =>
  a.length === b.length &&
  a.every((s, i) => {
    const o = b[i]!;
    return s.id === o.id && s.hidden === o.hidden && s.label === o.label && s.path === o.path;
  });
export const ownLinks = (nav: NavItem[]): NavItem[] => nav.filter((s) => !isBuiltinLink(s.id));

// what is wrong with a link's label / path, as Busyyaks::LayoutSettings refuses it — or null. An in-app path: one "/"
// first (never "//" nor "/\": another site), no "\", space or control character anywhere.
export type LinkProblem = "label" | "path";
const control = (text: string) => [...text].some((c) => c.charCodeAt(0) < 0x20 || (c >= "\u007f" && c <= "\u009f"));
export function linkProblem(label: string, path: string): LinkProblem | null {
  const name = label.trim();
  if (!name || name.length > LABEL_MAX || control(name)) return "label";
  if (path.length > PATH_MAX || !/^\/(?![/\\])[^\s\\]*$/.test(path) || control(path)) return "path";
  return null;
}

// a new own link's id: not one the navbar has
export function newLinkId(nav: NavItem[], rand: () => number = Math.random): string {
  for (;;) {
    const id = `link-${Math.floor(rand() * 36 ** 6).toString(36)}`;
    if (LINK_ID.test(id) && !nav.some((s) => s.id === id)) return id;
  }
}

// an own link added (after the last shown entry) or changed in place; removed
export function putLink(nav: NavItem[], link: { id: string; label: string; path: string }): NavItem[] {
  const item: NavItem = { id: link.id, label: link.label.trim(), path: link.path, hidden: false };
  const at = nav.findIndex((s) => s.id === link.id);
  if (at >= 0) return nav.map((s, i) => (i === at ? item : s));
  const last = nav.map((s) => s.hidden).lastIndexOf(false);
  const out = nav.slice();
  out.splice(last + 1, 0, item);
  return out;
}
export const removeLink = (nav: NavItem[], id: string): NavItem[] => {
  indexOf(nav, id);
  return nav.filter((s) => s.id !== id);
};

// ── the layout the page shows: read once from the head, replaced by each save ────────────────────────────────────
let state: LayoutState | null = null;
const listeners = new Set<() => void>();

export function layoutState(): LayoutState {
  if (state) return state;
  const tag = document.querySelector<HTMLMetaElement>('meta[name="layout"]');
  if (!tag) throw new Error('busyyaks: the page has no <meta name="layout"> (app/templates/app.html.erb)');
  return (state = parseLayout(tag.content));
}

// show a revision saved or read here: the newer one wins, an older one is ignored
function show(data: LayoutData) {
  const now = layoutState();
  if (data.revision.id < now.revision) return;
  const next = toState(data.revision.id, data.doc, data.default);
  if (!next) throw new Error(`busyyaks: bad layout ${JSON.stringify(data)}`);
  state = next;
  listeners.forEach((l) => l());
}

const subscribe = (cb: () => void) => {
  listeners.add(cb);
  return () => listeners.delete(cb);
};
export const useLayout = (): LayoutState => useSyncExternalStore(subscribe, layoutState);

// forget what was read (tests: each starts from its own <meta>)
export function resetLayoutForTest() {
  state = null;
}

// Save `doc` and `nav` over the revision the page shows → the saved data. 409: the newest is read and shown, then the
// error is thrown for the caller to report.
export async function saveLayout(doc: LayoutDoc, nav: NavItem[]): Promise<LayoutData> {
  try {
    const saved = await apiPost<LayoutData>(LAYOUT, { base: layoutState().revision, doc: { ...doc, nav } });
    show(saved);
    return saved;
  } catch (err) {
    if (err instanceof ApiError && err.status === 409) show(await apiGet<LayoutData>(LAYOUT));
    throw err;
  }
}
