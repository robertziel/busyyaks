// Customize mode (cards #752, #776): the header's switch turns it on on every page — the navbar is always there to
// rearrange (components/NavBar), and a page with widgets (routes/Today.tsx registers itself) rearranges those too.
// While it is on the header and the page show a DRAFT (the navbar's links reordered, hidden, added; the page's widgets
// reordered, resized, hidden) and nothing is saved; leaving the mode saves the draft as ONE layout revision
// (lib/layout), or drops it (Cancel). A 409 leaves the mode with the newest layout shown; any other failure keeps the
// mode and the draft — also when the page is left: the draft is parked and comes back on the page's return, or the
// next time the mode is switched on. The look carousel (components/SkinCarousel) adds a skin to the draft: shown at
// once (skin.js, over the Appearance revision the mode started from), saved with the layout as an Appearance revision
// (lib/appearance), put back on Cancel and while a draft is parked.
// Switching the mode on or off glides (lib/morph: a view transition), never jumps.
import { useSyncExternalStore } from "react";
import { ApiError } from "../api";
import { saveAppearance, skinApi, type AppearanceDoc } from "./appearance";
import { morph, morphing } from "./morph";
import { layoutState, sameNav, sameSlots, saveLayout, type LayoutDoc, type NavItem, type Slot } from "./layout";

// a skin picked in the mode: the Appearance shown when the first one was picked (what Cancel puts back) and the choice
export type Look = { start: { revision: number; doc: AppearanceDoc }; skin: string };
// the draft: the page the mode was switched on over (null: one without widgets), every widget page's slots, the
// navbar, and the skin picked (null: none — the Appearance shown stays as it is)
export type Draft = { page: string | null; doc: LayoutDoc; nav: NavItem[]; look: Look | null };
// what leaving the mode saved: the layout revision and the Appearance revision (null: not changed)
export type Saved = { layout: number | null; look: number | null };
export type Customize = {
  page: string | null; // the page shown that has widgets, or null
  editing: Draft | null; // the mode is on
  saving: boolean;
  parked: Draft | null; // a draft whose save failed as its page was left: back on return
};

let state: Customize = { page: null, editing: null, saving: false, parked: null };
const listeners = new Set<() => void>();
const set = (next: Partial<Customize>) => {
  state = { ...state, ...next };
  listeners.forEach((l) => l());
};
const subscribe = (cb: () => void) => {
  listeners.add(cb);
  return () => listeners.delete(cb);
};

export const customizeState = (): Customize => state;
export const useCustomize = (): Customize => useSyncExternalStore(subscribe, customizeState);

// a page with widgets is shown (its route mounted) → the cleanup for when it goes. A draft still open then is the
// caller's to finish first (components/Customize: useCustomizable saves it).
export function registerPage(page: string): () => void {
  if (state.page && state.page !== page)
    throw new Error(`busyyaks: two customizable pages at once (${state.page}, ${page})`);
  const back = state.parked?.page === page ? state.parked : null;
  if (back?.look) preview(back.look);
  set(back ? { page, editing: back, parked: null } : { page });
  return () => set({ page: null });
}

// On, over the page shown: a parked draft comes back (its widget pages and navbar), the page's widgets now the ones
// edited; else the layout shown.
export function enterCustomize(): void {
  if (state.editing || morphing()) return;
  const page = state.page;
  const { doc, nav } = state.parked ?? layoutState();
  const look = state.parked?.look ?? null;
  if (page && !doc[page]) throw new Error(`busyyaks: the layout has no page ${page}`);
  morph(() => {
    if (look) preview(look);
    set({ editing: { page, doc, nav, look }, parked: null });
  });
}

// skin.js shows the picked skin over the Appearance the mode started from (nothing is saved)
const preview = (look: Look) => skinApi().show(look.start.revision, { ...look.start.doc, skin: look.skin });
// …and the Appearance the mode started from again
const putBack = (look: Look | null) => {
  if (look) skinApi().show(look.start.revision, look.start.doc);
};

// a skin picked in the look carousel: shown at once, saved on leaving
export function pickSkin(skin: string): void {
  const e = state.editing;
  if (!e) throw new Error("busyyaks: customize mode is off");
  const look = { start: e.look?.start ?? skinApi().appearance(), skin };
  preview(look);
  set({ editing: { ...e, look } });
}

// the page's widgets changed (the mode on over a widget page)
export function editDraft(change: (slots: Slot[]) => Slot[]): void {
  const e = state.editing;
  if (!e) throw new Error("busyyaks: customize mode is off");
  if (!e.page) throw new Error("busyyaks: this page has no widgets to customize");
  set({ editing: { ...e, doc: { ...e.doc, [e.page]: change(e.doc[e.page]!) } } });
}

// the navbar changed
export function editNav(change: (nav: NavItem[]) => NavItem[]): void {
  const e = state.editing;
  if (!e) throw new Error("busyyaks: customize mode is off");
  set({ editing: { ...e, nav: change(e.nav) } });
}

// the draft back to the default: the navbar and the page's widgets (saved like any other change, on leaving)
export function resetDraft(): void {
  const e = state.editing;
  if (!e) throw new Error("busyyaks: customize mode is off");
  const def = layoutState();
  const slots = e.page ? def.default[e.page] : undefined;
  if (e.page && !slots) throw new Error(`busyyaks: the default layout has no page ${e.page}`);
  set({ editing: { ...e, nav: def.defaultNav, doc: e.page ? { ...e.doc, [e.page]: slots! } : e.doc } });
}

// whether the draft differs from the layout and the Appearance shown before the mode
export function draftChanged(): boolean {
  return layoutChanged() || lookChanged(state.editing?.look ?? null);
}
const lookChanged = (look: Look | null) => look !== null && look.skin !== look.start.doc.skin;
function layoutChanged(): boolean {
  const e = state.editing;
  if (!e) return false;
  const shown = layoutState();
  const pages = new Set([...Object.keys(e.doc), ...Object.keys(shown.doc)]);
  return !sameNav(e.nav, shown.nav) || [...pages].some((p) => !sameSlots(e.doc[p] ?? [], shown.doc[p] ?? []));
}

// Leave the mode. save: a changed layout becomes one layout revision, a changed skin one Appearance revision → their
// ids (null: not changed; the whole answer null: nothing saved). Cancel puts the skin shown before back. A 409 leaves
// the mode too (the newest is shown) and throws; any other failure throws with the mode and the draft still on — a
// layout saved before an Appearance that failed is the shown one then, so the next try saves the skin alone.
export async function leaveCustomize(save: boolean): Promise<Saved | null> {
  const e = state.editing;
  if (!e || state.saving || morphing()) return null;
  if (!save || !draftChanged()) {
    morph(() => {
      putBack(e.look);
      set({ editing: null });
    });
    return null;
  }
  set({ saving: true });
  try {
    const layout = layoutChanged() ? (await saveLayout(e.doc, e.nav)).revision.id : null;
    const look = lookChanged(e.look) ? (await saveAppearance({ skin: e.look!.skin })).revision.id : null;
    set({ saving: false });
    morph(() => set({ editing: null }));
    return { layout, look };
  } catch (err) {
    const stale = err instanceof ApiError && err.status === 409;
    if (stale) putBack(e.look); // the newest is shown: a skin picked and not saved goes too (an older revision: ignored)
    set({ saving: false, ...(stale ? { editing: null } : {}) });
    throw err;
  }
}

// the page a draft belongs to is gone and its save failed (the mode is still on): the draft is kept for the page's
// return (registerPage) or the next switch-on (enterCustomize), the mode off meanwhile
export function parkDraft(): void {
  if (!state.editing) return;
  putBack(state.editing.look);
  set({ parked: state.editing, editing: null });
}

// back to nothing (tests)
export function resetCustomizeForTest() {
  state = { page: null, editing: null, saving: false, parked: null };
}
