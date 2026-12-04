// Customize mode (cards #752, #776, lib/customize): the header's switch, the bar every page shows while it is on (what
// is hidden, Reset, Cancel, Done; the navbar's own controls are components/NavBar's) and the grid of widgets itself —
// rows of one full widget or two half ones (one column on a phone); two halves side by side share their row by their
// weights (a page's own proportions, e.g. Today's commits 1.25 : merged 1). While the mode is on a widget lifts and
// gets its controls: a − badge (hide), a handle to drag it (a mouse at once; a finger after a press-and-hold, so a
// swipe over it still scrolls the page), move up / down buttons (the keyboard's way), a half / full width choice (on a
// wide screen: a phone has one column). Entering the mode fades the controls in (nothing slides); a widget then glides
// to a new place or size (FLIP, the board's easing), lifts while dragged, fades when hidden or added back; nothing
// moves under `prefers-reduced-motion: reduce`. The focus never drops to the page: a hidden widget hands it to the next
// one, one added back takes it. Nothing is saved until the mode is left: Done or the switch save ONE revision (Esc,
// like Cancel, drops the changes); a save that fails when the page is left keeps the draft for the page's return
// (lib/customize parkDraft).
import {
  useCallback,
  useEffect,
  useLayoutEffect,
  useRef,
  useState,
  type CSSProperties,
  type PointerEvent,
  type ReactNode,
} from "react";
import { flushSync } from "react-dom";
import { useLocation } from "react-router-dom";
import { ApiError } from "../api";
import { t } from "../i18n/shell";
import {
  customizeState,
  editDraft,
  enterCustomize,
  leaveCustomize,
  parkDraft,
  registerPage,
  resetDraft,
  useCustomize,
} from "../lib/customize";
import {
  dropOnto,
  hiddenSlots,
  moveSlot,
  pageSlots,
  placeOf,
  setHidden,
  setSize,
  shownSlots,
  SIZES,
  useLayout,
  type Slot,
  type WidgetSize,
} from "../lib/layout";
import { GLIDE } from "../vendor/agents_kanban/lib/glide";
import { useFlash } from "./Flash";
import { SkinCarousel } from "./SkinCarousel";

const REDUCED = "(prefers-reduced-motion: reduce)";
const still = () => window.matchMedia(REDUCED).matches;
const MOVE_MS = 260; // a widget glides to its new place
const FADE_MS = 180; // one hidden fades out, one added back fades in
const EDGE_PX = 72; // a drag this close to the top (below the sticky header and bar) / bottom of the window scrolls
const SCROLL_PX = 14; // … by this much a frame
const ARM_PX = 8; // … once the pointer has moved this far toward that edge since the pickup (never on the pickup)
export const HOLD_MS = 350; // a finger lifts a widget after holding this long without moving
const SLOP_PX = 8; // … a finger that moves this far first is a scroll: no lift
const sizeLabel = (size: WidgetSize) => (size === "half" ? t("customize.size.half") : t("customize.size.full"));

// Leave the mode from anywhere (the switch, Esc, the bar, the page going away): the result is flashed — saved with its
// revision, a 409 (the newest layout is shown), any other refusal with its reason.
export function useFinishCustomize(): (save: boolean) => Promise<void> {
  const { setFlash } = useFlash();
  return useCallback(
    async (save: boolean) => {
      try {
        const saved = await leaveCustomize(save);
        if (saved?.layout != null && saved.look != null)
          setFlash({ ok: true, text: t("customize.savedBoth", { id: saved.layout, look: saved.look }) });
        else if (saved?.layout != null) setFlash({ ok: true, text: t("customize.saved", { id: saved.layout }) });
        else if (saved?.look != null) setFlash({ ok: true, text: t("customize.savedLook", { look: saved.look }) });
      } catch (err) {
        const error = err instanceof ApiError ? `${err.status} · ${err.message}` : String(err);
        const stale = err instanceof ApiError && err.status === 409;
        setFlash({ ok: false, text: t(stale ? "customize.stale" : "customize.failed", { error }) });
      }
    },
    [setFlash],
  );
}

// Leaving a page without widgets with the mode on saves the draft, like the switch (a page with widgets saves its own
// as it goes: useCustomizable); a save that fails parks it for the next switch-on. components/Layout runs it.
export function useLeaveSaves(): void {
  const { pathname } = useLocation();
  const finish = useFinishCustomize();
  const shown = useRef(pathname);
  useEffect(() => {
    if (shown.current === pathname) return;
    shown.current = pathname;
    const e = customizeState().editing;
    if (e && e.page === null) void finish(true).finally(parkDraft);
  }, [pathname, finish]);
}

// The header's switch: an icon (a phone shows only it and the track), the word, the track — on every page (the navbar
// is always there to rearrange). Esc leaves the mode dropping the changes (like Cancel — Esc backs out; only Done or
// the switch save a layout every device follows) unless a dialog is open over the page or something else took the key
// (the cheatsheet's Esc closes the cheatsheet only).
export function CustomizeSwitch() {
  const { editing, saving } = useCustomize();
  const finish = useFinishCustomize();
  const on = editing !== null;
  useEffect(() => {
    if (!on) return;
    const onKey = (e: KeyboardEvent) => {
      if (e.key !== "Escape" || e.defaultPrevented) return;
      if (document.querySelector('dialog[open], [role="dialog"][aria-modal="true"]')) return;
      void finish(false);
    };
    document.addEventListener("keydown", onKey);
    return () => document.removeEventListener("keydown", onKey);
  }, [on, finish]);
  return (
    <button
      type="button"
      role="switch"
      className="cz-switch"
      aria-checked={on}
      aria-busy={saving || undefined}
      disabled={saving}
      title={t("customize.switchTitle")}
      onClick={() => (on ? void finish(true) : enterCustomize())}
    >
      <i className="cz-ico" aria-hidden="true" />
      <span className="cz-switch-label">{t("customize.switch")}</span>
      <span className="cz-track" aria-hidden="true">
        <span className="cz-thumb" />
      </span>
    </button>
  );
}

// A page with widgets: registers it for the switch while mounted, and gives its widgets as they show now — the draft
// while the mode is on, else the saved layout (checked against `ids`: exactly this page's widgets). Leaving the page
// with the mode on saves the draft, like the switch; when that save fails the draft is kept (parked) and the page's
// return opens the mode on it again — never dropped behind a flash.
export function useCustomizable(page: string, ids: readonly string[]): { on: boolean; slots: Slot[]; saving: boolean } {
  const layout = useLayout();
  const { editing, saving } = useCustomize();
  const finish = useFinishCustomize();
  useEffect(() => {
    const unregister = registerPage(page);
    return () => {
      void finish(true).finally(parkDraft);
      unregister();
    };
  }, [page, finish]);
  const on = editing?.page === page;
  return { on, slots: on ? pageSlots(editing.doc, page, ids) : pageSlots(layout.doc, page, ids), saving };
}

// The bar over a page being customized: what to do, the page's hidden widgets (a click adds one back) when it has
// widgets, Reset (the default navbar and widgets), Cancel (drop the changes), Done (save). A page without widgets shows
// it from the frame (components/Layout) with no tray: its navbar is all there is to rearrange.
export function CustomizeBar({ slots, names }: { slots?: Slot[]; names?: Record<string, string> }) {
  const { saving } = useCustomize();
  const finish = useFinishCustomize();
  const hidden = slots ? hiddenSlots(slots) : [];
  // the look carousel, opened from the bar (its skins are read only then; a skin picked stays picked when it closes)
  const [looks, setLooks] = useState(false);
  return (
    <section className="cz-bar" aria-label={t("customize.switch")}>
      <p className="cz-hint">{slots ? t("customize.hint") : t("customize.hintNav")}</p>
      <button
        type="button"
        className={`btn small cz-look${looks ? " on" : ""}`}
        aria-expanded={looks}
        aria-controls="sk-car"
        onClick={() => setLooks((v) => !v)}
      >
        <span className="cz-look-dot" aria-hidden="true" /> {t("customize.look.title")}
      </button>
      {looks && <SkinCarousel />}
      {slots && names && (
        <div className="cz-tray">
          <span className="cz-tray-label">{t("customize.hidden", { n: hidden.length })}</span>
          {hidden.map((s) => (
            <button
              key={s.id}
              type="button"
              className="cz-add"
              aria-label={t("customize.add", { name: names[s.id]! })}
              title={t("customize.add", { name: names[s.id]! })}
              data-add={s.id}
              onClick={() => {
                // the widget is back in the grid: the focus goes onto it (its − button), never to the page
                flushSync(() => editDraft((d) => setHidden(d, s.id, false)));
                document.querySelector<HTMLElement>(`[data-widget="${s.id}"] .wg-hide`)?.focus();
              }}
            >
              <span aria-hidden="true">+</span> {names[s.id]}
            </button>
          ))}
        </div>
      )}
      <div className="cz-actions">
        <button type="button" className="btn small" disabled={saving} onClick={resetDraft}>
          {t("customize.reset")}
        </button>
        <button type="button" className="btn small" disabled={saving} onClick={() => void finish(false)}>
          {t("common.cancel")}
        </button>
        <button type="button" className="btn small primary" disabled={saving} onClick={() => void finish(true)}>
          {saving ? t("customize.saving") : t("customize.done")}
        </button>
      </div>
    </section>
  );
}

type Spot = { left: number; top: number; width: number; height: number };
type Drag = {
  id: string;
  el: HTMLElement;
  grabX: number;
  grabY: number;
  x: number;
  y: number;
  startY: number;
  held: string | null;
};
// a finger down on a handle, not yet a drag: lifted after HOLD_MS still, dropped when it moves (the page scrolls)
type Press = { id: string; handle: HTMLElement; pointerId: number; x: number; y: number; timer: number };

const glide = (el: HTMLElement, frames: Keyframe[], ms: number) =>
  el.animate(frames, { duration: ms, easing: GLIDE.ease });

// how each shown widget sits in its row: a full one alone; two halves in a row share it by their weights; a half one
// with no half beside it takes half the row
export type Fit = { kind: "full" } | { kind: "pair"; weight: number } | { kind: "lone" };
export function rowsOf(shown: Slot[], weights: Partial<Record<string, number>>): Map<string, Fit> {
  const out = new Map<string, Fit>();
  for (let i = 0; i < shown.length; i++) {
    const s = shown[i]!;
    const next = shown[i + 1];
    if (s.size === "full") out.set(s.id, { kind: "full" });
    else if (next?.size === "half") {
      out.set(s.id, { kind: "pair", weight: weights[s.id] ?? 1 });
      out.set(next.id, { kind: "pair", weight: weights[next.id] ?? 1 });
      i++;
    } else out.set(s.id, { kind: "lone" });
  }
  return out;
}

// The widgets of a page, in the layout's order. `children` maps a widget's id to what it shows; `names` to its name in
// the controls; `weights` to its share of a row it shares with another half widget (none named: equal shares). Outside
// the mode a hidden widget is not rendered at all.
export function WidgetGrid({
  slots,
  on,
  names,
  weights = {},
  children,
}: {
  slots: Slot[];
  on: boolean;
  names: Record<string, string>;
  weights?: Partial<Record<string, number>>;
  children: Record<string, ReactNode>;
}) {
  const shown = shownSlots(slots);
  const fits = rowsOf(shown, weights);
  const grid = useRef<HTMLDivElement>(null);
  const spots = useRef(new Map<string, Spot>());
  const arranged = useRef<string | null>(null);
  const drag = useRef<Drag | null>(null);
  const frame = useRef(0);
  const press = useRef<Press | null>(null);
  const refocus = useRef<{ id: string; move: "up" | "down" } | null>(null);
  // while a widget is dragged the DOM keeps the order the drag started with (a moved node would lose the pointer) and
  // CSS `order` shows the draft's; the drop puts the DOM in the draft's order again
  const [dragging, setDragging] = useState<{ id: string; dom: string[] } | null>(null);
  const [said, setSaid] = useState("");
  const dom = dragging ? dragging.dom.filter((id) => shown.some((s) => s.id === id)) : shown.map((s) => s.id);
  const items = () =>
    new Map(
      [...(grid.current?.querySelectorAll<HTMLElement>(":scope > [data-widget]") ?? [])].map((el) => [
        el.dataset.widget!,
        el,
      ]),
    );

  // the dragged widget follows the pointer: its layout place may change under it (a reorder, a scroll)
  const follow = () => {
    const d = drag.current;
    const box = grid.current?.getBoundingClientRect();
    if (!d || !box) return;
    const dx = d.x - d.grabX - (box.left + d.el.offsetLeft);
    const dy = d.y - d.grabY - (box.top + d.el.offsetTop);
    d.el.style.transform = `translate(${dx}px, ${dy}px)`;
  };

  // the widget under the pointer gives its place to the dragged one — once, until the pointer has left it (a wide
  // widget still under the pointer after the swap would otherwise swap back at once)
  const swap = () => {
    const d = drag.current;
    const box = grid.current?.getBoundingClientRect();
    if (!d || !box) return;
    const x = d.x - box.left;
    const y = d.y - box.top;
    let over: string | null = null;
    for (const [id, el] of items()) {
      if (id === d.id) continue;
      const inX = x >= el.offsetLeft && x <= el.offsetLeft + el.offsetWidth;
      if (inX && y >= el.offsetTop && y <= el.offsetTop + el.offsetHeight) over = id;
    }
    if (over === d.held) return;
    d.held = over;
    if (over) editDraft((draft) => dropOnto(draft, d.id, over));
  };

  // what covers the window's top: the sticky header and the mode's bar (each counted only where it is)
  const covered = () =>
    Math.max(
      0,
      ...[...document.querySelectorAll<HTMLElement>("header.top, .cz-bar")].map(
        (el) => el.getBoundingClientRect().bottom,
      ),
    );
  // near the window's top (below what covers it) or bottom edge the page scrolls under the dragged widget — once the
  // pointer has moved toward that edge since the pickup (a widget picked up near an edge does not run away)
  const tick = () => {
    const d = drag.current;
    if (!d) return;
    const up = d.y < covered() + EDGE_PX && d.y < d.startY - ARM_PX;
    const down = d.y > window.innerHeight - EDGE_PX && d.y > d.startY + ARM_PX;
    const by = up ? -SCROLL_PX : down ? SCROLL_PX : 0;
    if (by) {
      window.scrollBy(0, by);
      follow();
      swap();
    }
    frame.current = requestAnimationFrame(tick);
  };

  // the drag itself: the widget follows the pointer from here
  const lift = (id: string, handle: HTMLElement, pointerId: number, x: number, y: number) => {
    const el = items().get(id);
    const box = grid.current?.getBoundingClientRect();
    if (!el || !box) return;
    handle.setPointerCapture(pointerId);
    drag.current = {
      id,
      el,
      grabX: x - (box.left + el.offsetLeft),
      grabY: y - (box.top + el.offsetTop),
      x,
      y,
      startY: y,
      held: null,
    };
    setDragging({ id, dom: shown.map((s) => s.id) });
    frame.current = requestAnimationFrame(tick);
  };
  const unpress = () => {
    const p = press.current;
    if (!p) return;
    window.clearTimeout(p.timer);
    press.current = null;
    items().get(p.id)?.classList.remove("wg-pressing");
  };
  // a mouse or a pen lifts at once; a finger only after holding still (the handle lets a swipe scroll the page)
  const start = (e: PointerEvent<HTMLElement>, id: string) => {
    if (e.button !== 0 || drag.current || press.current) return;
    const handle = e.currentTarget;
    if (e.pointerType !== "touch") {
      e.preventDefault();
      lift(id, handle, e.pointerId, e.clientX, e.clientY);
      return;
    }
    const { pointerId, clientX: x, clientY: y } = e;
    items().get(id)?.classList.add("wg-pressing");
    press.current = {
      id,
      handle,
      pointerId,
      x,
      y,
      timer: window.setTimeout(() => {
        const p = press.current;
        unpress();
        if (p) lift(p.id, p.handle, p.pointerId, p.x, p.y);
      }, HOLD_MS),
    };
  };
  const move = (e: PointerEvent<HTMLElement>) => {
    const p = press.current;
    if (p && Math.hypot(e.clientX - p.x, e.clientY - p.y) > SLOP_PX) unpress();
    const d = drag.current;
    if (!d) return;
    d.x = e.clientX;
    d.y = e.clientY;
    follow();
    swap();
  };
  // the drop (or a cancelled pointer): the widget settles into the place the draft gives it, scrolled out from under
  // the sticky header and bar when it landed there
  const end = () => {
    unpress();
    const d = drag.current;
    if (!d) return;
    cancelAnimationFrame(frame.current);
    drag.current = null;
    const from = d.el.style.transform;
    d.el.style.transform = "";
    if (from && !still()) glide(d.el, [{ transform: from }, { transform: "none" }], GLIDE.shift);
    flushSync(() => setDragging(null));
    const under = d.el.getBoundingClientRect().top - (covered() + ARM_PX);
    if (under < 0) window.scrollBy({ top: under, behavior: still() ? "auto" : "smooth" });
    const { n, total } = placeOf(slots, d.id);
    setSaid(t("customize.moved", { name: names[d.id]!, n, total }));
  };
  useEffect(
    () => () => {
      cancelAnimationFrame(frame.current);
      if (press.current) window.clearTimeout(press.current.timer);
    },
    [],
  );
  // a lifted widget's finger never scrolls the page (touch-action lets a swipe that is no drag scroll): the moves of a
  // drag are taken — a listener that may cancel them (React's touch listeners are passive)
  useEffect(() => {
    const el = grid.current;
    if (!el) return;
    const hold = (e: TouchEvent) => {
      if (drag.current && e.cancelable) e.preventDefault();
    };
    el.addEventListener("touchmove", hold, { passive: false });
    return () => el.removeEventListener("touchmove", hold);
  }, []);

  // FLIP: after a commit that rearranged the widgets each one glides from where it was — and from the size it had (a
  // width change: translate + scale from its top-left corner, over its neighbours); one that was not there fades in.
  // A commit that only changed what a widget shows (live data) moves nothing; neither does entering or leaving the
  // mode (its controls fade in by CSS: every widget changing place at once would cross the others).
  useLayoutEffect(() => {
    const key = `${on}|${shown.map((s) => `${s.id}:${s.size}`).join(",")}`;
    const before = spots.current;
    const now = new Map<string, Spot>();
    const was = arranged.current;
    const moved = was !== null && was !== key && was.startsWith(`${on}|`) && !still();
    for (const [id, el] of items()) {
      const spot = { left: el.offsetLeft, top: el.offsetTop, width: el.offsetWidth, height: el.offsetHeight };
      now.set(id, spot);
      if (!moved || id === drag.current?.id) continue;
      const from = before.get(id);
      if (!from) {
        glide(
          el,
          [
            { opacity: 0, transform: `scale(${GLIDE.enterScale})` },
            { opacity: 1, transform: "none" },
          ],
          FADE_MS,
        );
        continue;
      }
      const dx = from.left - spot.left;
      const dy = from.top - spot.top;
      const resized = Math.abs(from.width - spot.width) > GLIDE.still;
      if (!resized && Math.abs(dx) <= GLIDE.still && Math.abs(dy) <= GLIDE.still) continue;
      const scale =
        resized && spot.width && spot.height ? ` scale(${from.width / spot.width}, ${from.height / spot.height})` : "";
      if (resized) el.classList.add("wg-gliding"); // over the widgets it passes
      const g = glide(
        el,
        [
          { transformOrigin: "0 0", transform: `translate(${dx}px, ${dy}px)${scale}` },
          { transformOrigin: "0 0", transform: "none" },
        ],
        MOVE_MS,
      );
      if (resized) g.onfinish = g.oncancel = () => el.classList.remove("wg-gliding");
    }
    spots.current = now;
    arranged.current = key;
    follow();
    // a keyboard move re-places the widget's node: the focus goes back on its button (the other one at an edge)
    const f = refocus.current;
    if (f) {
      refocus.current = null;
      const btns = [...(items().get(f.id)?.querySelectorAll<HTMLButtonElement>("[data-move]") ?? [])];
      (btns.find((b) => b.dataset.move === f.move && !b.disabled) ?? btns.find((b) => !b.disabled))?.focus();
    }
  });

  const step = (id: string, by: -1 | 1) => {
    const next = moveSlot(slots, id, by);
    if (next === slots) return;
    refocus.current = { id, move: by < 0 ? "up" : "down" };
    editDraft(() => next);
    const { n, total } = placeOf(next, id);
    setSaid(t("customize.moved", { name: names[id]!, n, total }));
  };
  // a hidden widget fades out first, then leaves the grid for the bar's tray; the focus goes to the next widget's −
  // (the previous one's at the end), or to the widget's chip in the tray when it was the last one shown
  const hide = (id: string) => {
    const gone = () => {
      const at = shown.findIndex((s) => s.id === id);
      const next = shown[at + 1] ?? shown[at - 1];
      flushSync(() => editDraft((d) => setHidden(d, id, true)));
      setSaid(t("customize.hiddenNow", { name: names[id]! }));
      const target = next
        ? items().get(next.id)?.querySelector<HTMLElement>(".wg-hide")
        : document.querySelector<HTMLElement>(`.cz-add[data-add="${id}"]`);
      target?.focus();
    };
    const el = items().get(id);
    if (!el || still()) return gone();
    glide(
      el,
      [
        { opacity: 1, transform: "none" },
        { opacity: 0, transform: `scale(${GLIDE.enterScale})` },
      ],
      FADE_MS,
    ).onfinish = gone;
  };

  return (
    <div className={`wg${on ? " wg-on" : ""}${dragging ? " wg-dragging" : ""}`} ref={grid}>
      {dom.map((id) => {
        const slot = shown.find((s) => s.id === id)!;
        const at = shown.indexOf(slot);
        const name = names[id]!;
        const fit = fits.get(id)!;
        const style = { order: at, ...(fit.kind === "pair" ? { "--wg-w": fit.weight } : {}) } as CSSProperties;
        return (
          <div
            key={id}
            className={`wg-item wg-${slot.size} wg-${fit.kind}${dragging?.id === id ? " wg-lifted" : ""}`}
            data-widget={id}
            style={style}
          >
            {on && (
              <div className="wg-chrome">
                <button
                  type="button"
                  className="wg-hide"
                  aria-label={t("customize.hide", { name })}
                  title={t("customize.hide", { name })}
                  onClick={() => hide(id)}
                >
                  <span aria-hidden="true">−</span>
                </button>
                <span
                  className="wg-handle"
                  title={t("customize.drag", { name })}
                  onPointerDown={(e) => start(e, id)}
                  onPointerMove={move}
                  onPointerUp={end}
                  onPointerCancel={end}
                  onContextMenu={(e) => e.preventDefault()}
                >
                  <i className="wg-grip" aria-hidden="true" />
                  <b>{name}</b>
                </span>
                <span className="wg-tools">
                  <button
                    type="button"
                    className="wg-btn"
                    data-move="up"
                    disabled={at === 0}
                    aria-label={t("customize.up", { name })}
                    title={t("customize.up", { name })}
                    onClick={() => step(id, -1)}
                  >
                    <span aria-hidden="true">↑</span>
                  </button>
                  <button
                    type="button"
                    className="wg-btn"
                    data-move="down"
                    disabled={at === shown.length - 1}
                    aria-label={t("customize.down", { name })}
                    title={t("customize.down", { name })}
                    onClick={() => step(id, 1)}
                  >
                    <span aria-hidden="true">↓</span>
                  </button>
                  <span className="wg-size" role="radiogroup" aria-label={t("customize.width", { name })}>
                    {[...SIZES].reverse().map((size) => (
                      <button
                        key={size}
                        type="button"
                        role="radio"
                        aria-checked={slot.size === size}
                        aria-label={sizeLabel(size)}
                        title={sizeLabel(size)}
                        className={slot.size === size ? "on" : undefined}
                        onClick={() => editDraft((d) => setSize(d, id, size))}
                      >
                        <i className={`wg-size-ico wg-size-${size}`} aria-hidden="true" />
                      </button>
                    ))}
                  </span>
                </span>
              </div>
            )}
            <div className="wg-body" ref={(el) => void (el && (el.inert = on))}>
              {children[id]}
            </div>
          </div>
        );
      })}
      {on && (
        <p className="wg-said" role="status" aria-live="polite">
          {said}
        </p>
      )}
    </div>
  );
}
