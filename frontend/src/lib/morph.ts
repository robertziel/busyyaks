// A change of the whole screen that glides instead of jumping (card #776): Customize switched on or off turns the
// navbar's links into chips and back, the bar comes or goes and the page's tiles get or drop their controls — run
// inside a view transition, the browser morphs the old screen into the new one (styles/customize.css names the
// navbar and the bar, so each keeps its own box and moves; the rest cross-fades). The change itself runs as one
// synchronous React commit (flushSync) inside it; until it has run, `morphing()` is true. A change that throws is
// left unhandled — the browser reports it — never swallowed. Under `prefers-reduced-motion: reduce`, or in a browser
// without view transitions, the change is made at once: only the motion is left out, never the change.
import { flushSync } from "react-dom";

type Transition = { updateCallbackDone: Promise<void> };
type WithTransitions = Document & { startViewTransition?: (update: () => void) => Transition };

let pending: Promise<void> | null = null;

// true from the call until the change has run: the browser runs it a frame later, so a second click meanwhile would
// read the state from before it (enter twice instead of leaving) — the caller ignores that click
export const morphing = (): boolean => pending !== null;

export function morph(change: () => void): void {
  const doc = document as WithTransitions;
  if (typeof doc.startViewTransition !== "function" || window.matchMedia("(prefers-reduced-motion: reduce)").matches) {
    change();
    return;
  }
  const done = doc
    .startViewTransition(() => flushSync(change))
    .updateCallbackDone.finally(() => {
      if (pending === done) pending = null;
    });
  pending = done;
}
