// Custom select: a trigger + a frosted listbox portalled to <body> (so no overflow clips it). Keyboard: arrows,
// Home/End, Enter/Space, Escape, Tab, type-ahead. One open at a time; closes on outside pointer, scroll, resize.
// (public/static/projects.js's Select, ported.) The app's one dropdown (card 747): every form uses it, never the browser's
// own select element, so a menu looks and behaves the same in both skins. Options may be disabled (shown, never chosen) and
// grouped (a header where the group changes).
import {
  useCallback,
  useEffect,
  useId,
  useLayoutEffect,
  useRef,
  useState,
  type KeyboardEvent,
  type ReactNode,
} from "react";
import { createPortal } from "react-dom";
import { firstEnabled, groupStarts, menuScroll, openAt, step, typeahead as findTyped } from "../lib/selectNav";

export type Option = { value: string; label: string; disabled?: boolean; group?: string };
type Props = {
  options: Option[];
  value: string;
  onChange: (value: string) => void;
  ariaLabel?: string;
  ariaLabelledBy?: string;
  ariaDescribedBy?: string;
  id?: string; // the trigger's id (a <label htmlFor>)
  placeholder?: string; // shown when the value matches no option
  align?: "start" | "end";
  className?: string; // trigger class: "sel-btn" (default) or "btn primary small split-menu"
  disabled?: boolean;
  children?: ReactNode; // trigger content; default = selected label + chevron
};

let closeOpen: (() => void) | null = null;

export function Select({
  options,
  value,
  onChange,
  ariaLabel,
  ariaLabelledBy,
  ariaDescribedBy,
  id: triggerId,
  placeholder = "—",
  align = "start",
  className = "sel-btn",
  disabled,
  children,
}: Props) {
  const id = useId();
  const btn = useRef<HTMLButtonElement>(null);
  const menu = useRef<HTMLUListElement>(null);
  const [open, setOpen] = useState(false);
  const [active, setActive] = useState(-1);
  const [pos, setPos] = useState<{ left: number; top: number; minWidth: number } | null>(null);
  const typed = useRef({ s: "", at: 0 });
  const current = options.find((o) => o.value === value);
  const heads = groupStarts(options);

  const closeRef = useRef<() => void>(() => undefined);
  const close = useCallback((refocus: boolean) => {
    setOpen(false);
    setPos(null);
    setActive(-1);
    if (closeOpen === closeRef.current) closeOpen = null;
    if (refocus) btn.current?.focus({ preventScroll: true });
  }, []);
  useEffect(() => {
    closeRef.current = () => close(false);
  }, [close]);

  const openMenu = () => {
    if (disabled || open) return;
    closeOpen?.();
    closeOpen = closeRef.current;
    setOpen(true);
    setActive(openAt(options, value));
  };

  useLayoutEffect(() => {
    if (!open || !btn.current || !menu.current) return;
    const r = btn.current.getBoundingClientRect();
    const m = menu.current;
    const minWidth = Math.max(160, Math.round(r.width));
    m.style.minWidth = `${minWidth}px`;
    const mw = m.offsetWidth;
    const mh = m.offsetHeight;
    let left = align === "end" ? r.right - mw : r.left;
    left = Math.max(8, Math.min(left, window.innerWidth - mw - 8));
    let top = r.bottom + 4;
    if (top + mh > window.innerHeight - 8 && r.top - mh - 4 > 8) top = r.top - mh - 4;
    setPos({ left: Math.round(left + window.scrollX), top: Math.round(top + window.scrollY), minWidth });
  }, [open, align]);

  // focus moves into the menu once it is placed: until then it is visibility:hidden, which takes no focus, and the
  // keys (arrows, Enter, Escape) would go nowhere (card 747)
  useEffect(() => {
    if (open && pos) menu.current?.focus({ preventScroll: true });
  }, [open, pos]);

  useEffect(() => {
    if (!open) return;
    const onDown = (e: PointerEvent) => {
      const t = e.target as Node;
      if (!menu.current?.contains(t) && !btn.current?.contains(t)) close(false);
    };
    const onScroll = (e: Event) => {
      if (!(e.target instanceof Element && menu.current?.contains(e.target))) close(false);
    };
    const onResize = () => close(false);
    document.addEventListener("pointerdown", onDown);
    document.addEventListener("scroll", onScroll, true);
    window.addEventListener("resize", onResize);
    return () => {
      document.removeEventListener("pointerdown", onDown);
      document.removeEventListener("scroll", onScroll, true);
      window.removeEventListener("resize", onResize);
    };
  }, [open, close]);

  useEffect(() => {
    // the menu scrolls itself, once placed: scrollIntoView would scroll the page too (before placing: to the menu's
    // parking spot at the top of <body>), and a page scroll closes the menu
    const m = menu.current;
    const it = document.getElementById(`${id}-${active}`);
    if (!open || !pos || !m || !it) return;
    m.scrollTop = menuScroll({ top: it.offsetTop, height: it.offsetHeight }, m.scrollTop, m.clientHeight);
  }, [active, open, pos, id]);

  const choose = (i: number) => {
    const o = options[i];
    if (!o || o.disabled) return;
    onChange(o.value);
    close(true);
  };

  const typeahead = (ch: string) => {
    const now = Date.now();
    const t = typed.current;
    t.s = now - t.at > 500 ? ch : t.s + ch;
    t.at = now;
    const same = t.s.length > 1 && t.s.split("").every((c) => c === t.s[0]);
    const i = findTyped(options, active, same ? t.s[0]! : t.s);
    if (i >= 0) setActive(i);
  };

  const onMenuKey = (e: KeyboardEvent<HTMLUListElement>) => {
    switch (e.key) {
      case "ArrowDown":
        e.preventDefault();
        setActive((a) => step(options, a, 1));
        break;
      case "ArrowUp":
        e.preventDefault();
        setActive((a) => step(options, a, -1));
        break;
      case "Home":
      case "PageUp":
        e.preventDefault();
        setActive(firstEnabled(options, 1));
        break;
      case "End":
      case "PageDown":
        e.preventDefault();
        setActive(firstEnabled(options, -1));
        break;
      case "Enter":
      case " ":
        e.preventDefault();
        choose(active);
        break;
      case "Escape":
        e.preventDefault();
        e.stopPropagation();
        close(true);
        break;
      case "Tab":
        close(false);
        break;
      default:
        if (e.key.length === 1 && !e.ctrlKey && !e.metaKey && !e.altKey) {
          e.preventDefault();
          typeahead(e.key.toLowerCase());
        }
    }
  };

  return (
    <>
      <button
        ref={btn}
        id={triggerId}
        type="button"
        className={className}
        aria-haspopup="listbox"
        aria-expanded={open}
        aria-controls={`${id}-menu`}
        aria-label={ariaLabel}
        aria-labelledby={ariaLabelledBy}
        aria-describedby={ariaDescribedBy}
        disabled={disabled}
        onClick={() => (open ? close(true) : openMenu())}
        onKeyDown={(e) => {
          if (e.key === "ArrowDown" || e.key === "ArrowUp") {
            e.preventDefault();
            openMenu();
          }
        }}
      >
        {children ?? (
          <>
            <span className="sel-label">{current?.label ?? placeholder}</span>
            <span className="chev" aria-hidden="true" />
          </>
        )}
      </button>
      {open &&
        createPortal(
          <ul
            ref={menu}
            id={`${id}-menu`}
            className="menu"
            role="listbox"
            aria-label={ariaLabel}
            tabIndex={-1}
            aria-activedescendant={active >= 0 ? `${id}-${active}` : undefined}
            style={
              pos ? { left: pos.left, top: pos.top, minWidth: pos.minWidth } : { left: 0, top: 0, visibility: "hidden" }
            }
            onKeyDown={onMenuKey}
            onBlur={(e) => {
              const t = e.relatedTarget as Node | null;
              if (!t || (!menu.current?.contains(t) && t !== btn.current)) close(false);
            }}
          >
            {options.map((o, i) => [
              heads[i] && (
                <li key={`g-${i}`} role="presentation" className="menu-group">
                  {heads[i]}
                </li>
              ),
              <li
                key={`o-${i}`} // by place: an unsaved form may hold two options of one value for a moment
                id={`${id}-${i}`}
                role="option"
                className={`item${i === active ? " active" : ""}`}
                aria-selected={o.value === value}
                aria-disabled={o.disabled || undefined}
                tabIndex={-1}
                onMouseMove={() => !o.disabled && active !== i && setActive(i)}
                onClick={(e) => {
                  e.preventDefault();
                  choose(i);
                }}
              >
                {o.label}
              </li>,
            ])}
          </ul>,
          document.body,
        )}
    </>
  );
}
