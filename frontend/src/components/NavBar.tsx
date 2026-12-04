// The header's navbar (card #776): the deployment's links in the layout's order (lib/layout `nav`) — the built-in pages
// and its own in-app links between them. Off the Customize mode: a segmented control of links, hidden ones not there.
// On (lib/customize): each link turns into a chip with its controls — dragged by its name (a mouse at once; a finger
// after a press-and-hold), moved left / right by its buttons (the keyboard's way), − hides a built-in link (it waits
// at the end, + adds it back), × removes an own link, ✎ edits one; "+ Link" adds one (a name and a path of this
// dashboard, the current page's to start with). On a phone a chip shows its name and − / × only: its ‹ › ✎ open while
// it holds the focus (a tap on its name, or Tab onto them), so the chips share rows. Nothing is saved until the mode is
// left (the bar's Done / the switch).
import { useEffect, useRef, useState, type FormEvent, type KeyboardEvent, type PointerEvent } from "react";
import { flushSync } from "react-dom";
import { NavLink, useLocation } from "react-router-dom";
import { t } from "../i18n/shell";
import { editNav, useCustomize } from "../lib/customize";
import {
  dropOnto,
  hiddenSlots,
  isBuiltinLink,
  LINKS_MAX,
  linkProblem,
  moveSlot,
  NAV_LINKS,
  newLinkId,
  ownLinks,
  placeOf,
  putLink,
  removeLink,
  setHidden,
  shownSlots,
  useLayout,
  type NavItem,
  type NavLinkId,
} from "../lib/layout";
import { HOLD_MS } from "./Customize";

const LABEL_INPUT_MAX = 60; // the input stops a runaway paste; linkProblem says when it is over the real limit
const SLOP_PX = 8; // a finger that moves this far before HOLD_MS is a scroll of the bar: no lift

const BUILTIN_NAMES: Record<NavLinkId, () => string> = {
  today: () => t("nav.today"),
  projects: () => t("nav.projects"),
  reports: () => t("nav.reports"),
  github: () => t("nav.github"),
  "session-boards": () => t("nav.sessionBoards"),
};
export const linkName = (item: NavItem): string => (isBuiltinLink(item.id) ? BUILTIN_NAMES[item.id]() : item.label!);
const linkPath = (item: NavItem): string => (isBuiltinLink(item.id) ? NAV_LINKS[item.id] : item.path!);

export function NavBar() {
  const layout = useLayout();
  const { editing } = useCustomize();
  if (!editing)
    return (
      <nav aria-label={t("nav.label")}>
        {shownSlots(layout.nav).map((item) => (
          <NavLink key={item.id} to={linkPath(item)} end={item.id === "today"}>
            {linkName(item)}
          </NavLink>
        ))}
      </nav>
    );
  return <NavEditor nav={editing.nav} />;
}

type Form = {
  id: string | null;
  label: string;
  path: string;
  problem: "label" | "path" | null;
};
type Press = {
  id: string;
  handle: HTMLElement;
  pointerId: number;
  x: number;
  y: number;
  timer: number;
};

function NavEditor({ nav }: { nav: NavItem[] }) {
  const location = useLocation();
  const bar = useRef<HTMLElement>(null);
  const [dragging, setDragging] = useState<string | null>(null);
  const [form, setForm] = useState<Form | null>(null);
  const [said, setSaid] = useState("");
  const press = useRef<Press | null>(null);
  const shown = shownSlots(nav);
  const hidden = hiddenSlots(nav);
  const full = ownLinks(nav).length >= LINKS_MAX;
  const focus = (sel: string) => bar.current?.querySelector<HTMLElement>(sel)?.focus();

  useEffect(() => () => void (press.current && window.clearTimeout(press.current.timer)), []);

  const step = (id: string, by: -1 | 1) => {
    const next = moveSlot(nav, id, by);
    if (next === nav) return;
    flushSync(() => editNav(() => next));
    const { n, total } = placeOf(next, id);
    setSaid(
      t("customize.moved", {
        name: linkName(nav.find((s) => s.id === id)!),
        n,
        total,
      }),
    );
    const btns = [...(bar.current?.querySelectorAll<HTMLButtonElement>(`[data-nav="${id}"] [data-move]`) ?? [])];
    const want = by < 0 ? "left" : "right";
    (btns.find((b) => b.dataset.move === want && !b.disabled) ?? btns.find((b) => !b.disabled))?.focus();
  };
  // a link hidden (built-in) or removed (own): the focus goes to the next link's chip, the previous one's at the end
  const drop = (item: NavItem) => {
    const at = shown.findIndex((s) => s.id === item.id);
    const next = shown[at + 1] ?? shown[at - 1];
    const own = !isBuiltinLink(item.id);
    flushSync(() => editNav((d) => (own ? removeLink(d, item.id) : setHidden(d, item.id, true))));
    setSaid(
      t(own ? "customize.removed" : "customize.hiddenNow", {
        name: linkName(item),
      }),
    );
    if (next) focus(`[data-nav="${next.id}"] .nv-drop`);
    else focus(own ? ".nv-new" : `.nv-add[data-add="${item.id}"]`);
  };

  // dragging: the link under the pointer gives its place to the dragged one
  const lift = (id: string, handle: HTMLElement, pointerId: number) => {
    handle.setPointerCapture(pointerId);
    setDragging(id);
  };
  const unpress = () => {
    if (press.current) window.clearTimeout(press.current.timer);
    press.current = null;
  };
  const start = (e: PointerEvent<HTMLElement>, id: string) => {
    if (e.button !== 0 || dragging || press.current) return;
    const handle = e.currentTarget;
    if (e.pointerType !== "touch") {
      e.preventDefault();
      lift(id, handle, e.pointerId);
      return;
    }
    const { pointerId, clientX: x, clientY: y } = e;
    press.current = {
      id,
      handle,
      pointerId,
      x,
      y,
      timer: window.setTimeout(() => {
        const p = press.current;
        unpress();
        if (p) lift(p.id, p.handle, p.pointerId);
      }, HOLD_MS),
    };
  };
  const move = (e: PointerEvent<HTMLElement>) => {
    const p = press.current;
    if (p && Math.hypot(e.clientX - p.x, e.clientY - p.y) > SLOP_PX) unpress();
    if (!dragging) return;
    for (const el of bar.current?.querySelectorAll<HTMLElement>("[data-nav]") ?? []) {
      const r = el.getBoundingClientRect();
      const over = e.clientX >= r.left && e.clientX <= r.right && e.clientY >= r.top && e.clientY <= r.bottom;
      if (over && el.dataset.nav !== dragging) editNav((d) => dropOnto(d, dragging, el.dataset.nav!));
    }
  };
  const end = () => {
    unpress();
    if (!dragging) return;
    const { n, total } = placeOf(nav, dragging);
    setSaid(
      t("customize.moved", {
        name: linkName(nav.find((s) => s.id === dragging)!),
        n,
        total,
      }),
    );
    setDragging(null);
  };

  const openForm = (item: NavItem | null) =>
    setForm(
      item
        ? { id: item.id, label: item.label!, path: item.path!, problem: null }
        : {
            id: null,
            label: "",
            path: `${location.pathname}${location.search}${location.hash}`,
            problem: null,
          },
    );
  const submit = (e: FormEvent) => {
    e.preventDefault();
    if (!form) return;
    const problem = linkProblem(form.label, form.path);
    if (problem) return setForm({ ...form, problem });
    const id = form.id ?? newLinkId(nav);
    flushSync(() => editNav((d) => putLink(d, { id, label: form.label, path: form.path })));
    setForm(null);
    focus(`[data-nav="${id}"] .nv-edit`);
  };
  // Esc closes the form only: the mode stays on (the switch's Esc skips a key already taken)
  const formKey = (e: KeyboardEvent) => {
    if (e.key !== "Escape") return;
    e.preventDefault();
    const back = form?.id ? `[data-nav="${form.id}"] .nv-edit` : ".nv-new";
    flushSync(() => setForm(null));
    focus(back);
  };

  return (
    <nav className={`nv-on${dragging ? " nv-dragging" : ""}`} aria-label={t("nav.label")} ref={bar}>
      {shown.map((item, at) => {
        const name = linkName(item);
        const own = !isBuiltinLink(item.id);
        return (
          <span key={item.id} className={`nv-item${dragging === item.id ? " nv-lifted" : ""}`} data-nav={item.id}>
            <button
              type="button"
              className="nv-btn nv-drop"
              aria-label={t(own ? "customize.removeLink" : "customize.hide", { name })}
              title={t(own ? "customize.removeLink" : "customize.hide", { name })}
              onClick={() => drop(item)}
            >
              <span aria-hidden="true">{own ? "×" : "−"}</span>
            </button>
            {/* focusable by a tap (never by Tab): on a phone the chip's tools open while it holds the focus */}
            <span
              className="nv-handle"
              tabIndex={-1}
              title={t("customize.drag", { name })}
              onPointerDown={(e) => start(e, item.id)}
              onPointerMove={move}
              onPointerUp={end}
              onPointerCancel={end}
              onContextMenu={(e) => e.preventDefault()}
            >
              {name}
            </span>
            <span className="nv-tools">
              <button
                type="button"
                className="nv-btn"
                data-move="left"
                disabled={at === 0}
                aria-label={t("customize.left", { name })}
                title={t("customize.left", { name })}
                onClick={() => step(item.id, -1)}
              >
                <span aria-hidden="true">‹</span>
              </button>
              <button
                type="button"
                className="nv-btn"
                data-move="right"
                disabled={at === shown.length - 1}
                aria-label={t("customize.right", { name })}
                title={t("customize.right", { name })}
                onClick={() => step(item.id, 1)}
              >
                <span aria-hidden="true">›</span>
              </button>
              {own && (
                <button
                  type="button"
                  className="nv-btn nv-edit"
                  aria-label={t("customize.editLink", { name })}
                  title={t("customize.editLink", { name })}
                  aria-expanded={form?.id === item.id}
                  onClick={() => openForm(item)}
                >
                  <span aria-hidden="true">✎</span>
                </button>
              )}
            </span>
          </span>
        );
      })}
      {hidden.map((item) => (
        <button
          key={item.id}
          type="button"
          className="nv-add"
          data-add={item.id}
          aria-label={t("customize.add", { name: linkName(item) })}
          title={t("customize.add", { name: linkName(item) })}
          onClick={() => {
            flushSync(() => editNav((d) => setHidden(d, item.id, false)));
            focus(`[data-nav="${item.id}"] .nv-drop`);
          }}
        >
          <span aria-hidden="true">+</span> {linkName(item)}
        </button>
      ))}
      <button
        type="button"
        className="nv-new"
        disabled={full}
        aria-expanded={form?.id === null}
        title={full ? t("customize.link.full", { n: LINKS_MAX }) : t("customize.link.newTitle")}
        onClick={() => openForm(null)}
      >
        <span aria-hidden="true">+</span> {t("customize.link.new")}
      </button>
      {form && (
        <form
          className="nv-form"
          aria-label={form.id ? t("customize.editLink", { name: form.label }) : t("customize.link.newTitle")}
          onSubmit={submit}
          onKeyDown={formKey}
          noValidate
        >
          <label>
            <span>{t("customize.link.label")}</span>
            <input
              autoFocus
              value={form.label}
              maxLength={LABEL_INPUT_MAX}
              aria-invalid={form.problem === "label" || undefined}
              onChange={(e) => setForm({ ...form, label: e.target.value, problem: null })}
            />
          </label>
          <label>
            <span>{t("customize.link.path")}</span>
            <input
              value={form.path}
              spellCheck={false}
              autoCapitalize="off"
              aria-invalid={form.problem === "path" || undefined}
              onChange={(e) => setForm({ ...form, path: e.target.value, problem: null })}
            />
          </label>
          <p className={`nv-form-note${form.problem ? " bad" : ""}`} role={form.problem ? "alert" : undefined}>
            {form.problem === "label"
              ? t("customize.link.badLabel")
              : form.problem === "path"
                ? t("customize.link.badPath")
                : t("customize.link.pathHint")}
          </p>
          <div className="nv-form-actions">
            <button type="button" className="btn small" onClick={() => setForm(null)}>
              {t("common.cancel")}
            </button>
            <button type="submit" className="btn small primary">
              {form.id ? t("customize.link.save") : t("customize.link.add")}
            </button>
          </div>
        </form>
      )}
      <span className="nv-said" role="status" aria-live="polite">
        {said}
      </span>
    </nav>
  );
}
