// Customize mode (card #752): the header's switch turns it on for the page shown — when that page has widgets
// (routes/Today.tsx registers itself). While it is on the page shows a DRAFT of its widgets (reordered, resized,
// hidden) and nothing is saved; leaving the mode saves the draft as ONE layout revision (lib/layout), or drops it
// (Cancel). A 409 leaves the mode with the newest layout shown; any other failure keeps the mode and the draft — also
// when the page is left: the draft is parked and the page's return opens the mode on it again.
import { useSyncExternalStore } from "react";
import { ApiError } from "../api";
import { layoutState, saveLayout, sameSlots, type Slot } from "./layout";

export type Customize = {
  page: string | null; // the page shown that can be customized, or null
  editing: { page: string; draft: Slot[] } | null; // the mode is on: that page's draft
  saving: boolean;
  parked: { page: string; draft: Slot[] } | null; // a draft whose save failed as its page was left: back on return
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
  set(back ? { page, editing: back, parked: null } : { page });
  return () => set({ page: null });
}

export function enterCustomize(): void {
  if (!state.page) throw new Error("busyyaks: this page has nothing to customize");
  if (state.editing) return;
  const slots = layoutState().doc[state.page];
  if (!slots) throw new Error(`busyyaks: the layout has no page ${state.page}`);
  set({ editing: { page: state.page, draft: slots } });
}

export function editDraft(change: (slots: Slot[]) => Slot[]): void {
  if (!state.editing) throw new Error("busyyaks: customize mode is off");
  set({ editing: { ...state.editing, draft: change(state.editing.draft) } });
}

// the draft back to the default layout of its page (saved like any other change, on leaving)
export function resetDraft(): void {
  if (!state.editing) throw new Error("busyyaks: customize mode is off");
  const slots = layoutState().default[state.editing.page];
  if (!slots) throw new Error(`busyyaks: the default layout has no page ${state.editing.page}`);
  set({ editing: { ...state.editing, draft: slots } });
}

// whether the draft differs from the layout shown
export function draftChanged(): boolean {
  const e = state.editing;
  return !!e && !sameSlots(e.draft, layoutState().doc[e.page] ?? []);
}

// Leave the mode. save: a changed draft becomes one revision → its id (null: nothing changed, or not saved). A 409
// leaves the mode too (the newest layout is shown) and throws; any other failure throws with the mode still on.
export async function leaveCustomize(save: boolean): Promise<number | null> {
  const e = state.editing;
  if (!e || state.saving) return null;
  if (!save || !draftChanged()) {
    set({ editing: null });
    return null;
  }
  set({ saving: true });
  try {
    const saved = await saveLayout({ ...layoutState().doc, [e.page]: e.draft });
    set({ editing: null, saving: false });
    return saved.revision.id;
  } catch (err) {
    set({ saving: false, ...(err instanceof ApiError && err.status === 409 ? { editing: null } : {}) });
    throw err;
  }
}

// the page a draft belongs to is gone and its save failed (the mode is still on): the draft is kept for the page's
// return (registerPage), the mode off meanwhile
export function parkDraft(): void {
  if (state.editing) set({ parked: state.editing, editing: null });
}

// back to nothing (tests)
export function resetCustomizeForTest() {
  state = { page: null, editing: null, saving: false, parked: null };
}
