// The deployment's page layouts (card #752, Customize mode): which widgets a page shows, in which order and how wide —
// a database revision (Busyyaks::LayoutSettings) every browser and device shares. The page's head carries the current
// one (<meta name="layout"> {revision, doc, default}), so a page renders its saved widgets at once; a save posts ONE new
// revision based on the one the page shows. Someone saved in between (409): the newest is read and shown, the error is
// thrown. The server decides what a widget missing from a stored revision gets (after the stored ones, as the default
// has it) — here a document that does not name exactly a page's widgets is a broken page, thrown, never patched.
import { useSyncExternalStore } from "react";
import { ApiError, apiGet, apiPost } from "../api";

export const LAYOUT = "/api/settings/layout";
export const SIZES = ["full", "half"] as const;
export type WidgetSize = (typeof SIZES)[number];
export type Slot = { id: string; size: WidgetSize; hidden: boolean };
export type LayoutDoc = Record<string, Slot[]>;
export type LayoutState = { revision: number; doc: LayoutDoc; default: LayoutDoc };
export type LayoutData = {
  revision: { id: number; author: string; at: number };
  doc: LayoutDoc;
  added: Record<string, string[]>;
  default: LayoutDoc;
  sizes: WidgetSize[];
  history: { id: number; author: string; at: number }[];
  revisions: number;
};

// the Today page's widgets (routes/Today.tsx renders each): the ids Busyyaks::LayoutSettings::PAGES names
export const TODAY_WIDGETS = ["stats", "commits", "merged", "report", "daily", "year", "week", "projects"] as const;
export type TodayWidget = (typeof TODAY_WIDGETS)[number];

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

// <meta name="layout">'s content → {revision, doc, default}; a malformed one is a broken page
export function parseLayout(raw: string): LayoutState {
  const v = JSON.parse(raw) as Partial<LayoutState> | null;
  if (!v || typeof v.revision !== "number" || !isDoc(v.doc) || !isDoc(v.default))
    throw new Error(`busyyaks: bad layout ${raw}`);
  return { revision: v.revision, doc: v.doc, default: v.default };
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

export const shownSlots = (slots: Slot[]): Slot[] => slots.filter((s) => !s.hidden);
export const hiddenSlots = (slots: Slot[]): Slot[] => slots.filter((s) => s.hidden);
export const sameSlots = (a: Slot[], b: Slot[]): boolean =>
  a.length === b.length && a.every((s, i) => s.id === b[i]!.id && s.size === b[i]!.size && s.hidden === b[i]!.hidden);

const indexOf = (slots: Slot[], id: string): number => {
  const i = slots.findIndex((s) => s.id === id);
  if (i < 0) throw new Error(`busyyaks: no widget ${id} in ${slots.map((s) => s.id).join(", ")}`);
  return i;
};

// `id` one place up (-1) or down (1) among the widgets SHOWN (a hidden one in between is stepped over); at the edge
// the same list is returned
export function moveSlot(slots: Slot[], id: string, by: -1 | 1): Slot[] {
  const from = indexOf(slots, id);
  let to = from + by;
  while (slots[to]?.hidden) to += by;
  const target = slots[to];
  return target ? dropOnto(slots, id, target.id) : slots;
}

// `id` takes `target`'s place (a drag over it): after it when it came from before, before it when from after
export function dropOnto(slots: Slot[], id: string, target: string): Slot[] {
  const from = indexOf(slots, id);
  const to = indexOf(slots, target);
  if (from === to) return slots;
  const out = slots.slice();
  const [moved] = out.splice(from, 1);
  out.splice(to, 0, moved!);
  return out;
}

const patch = (slots: Slot[], id: string, over: Partial<Slot>): Slot[] => {
  const i = indexOf(slots, id);
  return slots.map((s, j) => (j === i ? { ...s, ...over } : s));
};
export const setHidden = (slots: Slot[], id: string, hidden: boolean): Slot[] => patch(slots, id, { hidden });
export const setSize = (slots: Slot[], id: string, size: WidgetSize): Slot[] => patch(slots, id, { size });

// "position n of total" among the shown widgets (1-based), for the move announcement
export function placeOf(slots: Slot[], id: string): { n: number; total: number } {
  const shown = shownSlots(slots);
  return { n: indexOf(shown, id) + 1, total: shown.length };
}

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
  state = { revision: data.revision.id, doc: data.doc, default: data.default };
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

// Save `doc` over the revision the page shows → the saved data. 409: the newest is read and shown, then the error is
// thrown for the caller to report.
export async function saveLayout(doc: LayoutDoc): Promise<LayoutData> {
  try {
    const saved = await apiPost<LayoutData>(LAYOUT, { base: layoutState().revision, doc });
    show(saved);
    return saved;
  } catch (err) {
    if (err instanceof ApiError && err.status === 409) show(await apiGet<LayoutData>(LAYOUT));
    throw err;
  }
}
