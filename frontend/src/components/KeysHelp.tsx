// The keyboard cheatsheet (card #752): every key the app binds, from the registry (lib/keymap) as
// this browser has them, the dictation key, and the board's own keys (the engine's list, live on a board page). Opened
// by its key (Ctrl+/ · ⌘/ by default), the palette or the help button; Esc or a click outside closes it. A modal: Tab
// stays inside it, its Esc is its own (taken before the page's — Customize mode stays on), and the focus goes back to
// what had it when it opened.
import { useEffect, useRef, useState } from "react";
import { createPortal } from "react-dom";
import { Link } from "react-router-dom";
import { t } from "../i18n/shell";
import { readShortcut } from "../lib/dictationShortcut";
import { ACTIONS, keyText, onAction, type Group, type Keymap } from "../lib/keymap";
import { isMac, shortcuts as boardShortcuts } from "../vendor/agents_kanban";

const GROUPS: Group[] = ["app", "go", "look"];
const FOCUSABLE = 'a[href], button:not([disabled]), input:not([disabled]), [tabindex]:not([tabindex="-1"])';

export function KeysHelp({ keymap }: { keymap: Keymap }) {
  const [open, setOpen] = useState(false);
  const panel = useRef<HTMLDivElement>(null);
  const mac = isMac(navigator.platform);

  useEffect(() => onAction("keys", () => setOpen((o) => !o)), []);
  useEffect(() => {
    if (!open) return;
    const opener = document.activeElement instanceof HTMLElement ? document.activeElement : null;
    panel.current?.focus();
    // capture: the cheatsheet's keys come before any page's (an Esc here never also leaves Customize mode)
    const onKey = (e: KeyboardEvent) => {
      if (e.key === "Escape") {
        e.preventDefault();
        e.stopPropagation();
        setOpen(false);
        return;
      }
      const box = panel.current;
      if (e.key !== "Tab" || !box) return;
      const stops = [...box.querySelectorAll<HTMLElement>(FOCUSABLE)];
      if (!stops.length) return;
      const [first, last] = [stops[0]!, stops[stops.length - 1]!];
      const at = document.activeElement;
      const out = !box.contains(at);
      if (e.shiftKey && (out || at === first || at === box)) {
        e.preventDefault();
        last.focus();
      } else if (!e.shiftKey && (out || at === last)) {
        e.preventDefault();
        first.focus();
      }
    };
    document.addEventListener("keydown", onKey, true);
    return () => {
      document.removeEventListener("keydown", onKey, true);
      if (opener?.isConnected) opener.focus();
    };
  }, [open]);
  if (!open) return null;

  const dictation = readShortcut().combo;
  return createPortal(
    <div className="keys-help" onMouseDown={(e) => e.target === e.currentTarget && setOpen(false)}>
      <div className="keys-panel" role="dialog" aria-modal="true" aria-labelledby="keys-h" tabIndex={-1} ref={panel}>
        <div className="keys-head">
          <h2 id="keys-h">{t("keys.title")}</h2>
          <button type="button" className="btn small" onClick={() => setOpen(false)}>
            {t("keys.close")}
          </button>
        </div>
        <div className="keys-cols">
          {GROUPS.map((g) => (
            <section key={g} aria-labelledby={`keys-${g}`}>
              <h3 id={`keys-${g}`}>{t(`keys.group.${g}`)}</h3>
              <dl>
                {ACTIONS.filter((a) => a.group === g).map((a) => (
                  <div key={a.id} className={keymap[a.id].error ? "bad" : undefined}>
                    <dt>
                      {keymap[a.id].combos.length
                        ? keymap[a.id].combos.map((c) => <kbd key={keyText(c, mac)}>{keyText(c, mac)}</kbd>)
                        : "—"}
                    </dt>
                    <dd>{a.label()}</dd>
                  </div>
                ))}
                {g === "app" && (
                  <div>
                    <dt>{dictation ? <kbd>{keyText(dictation, mac)}</kbd> : "—"}</dt>
                    <dd>{t("keys.dictation")}</dd>
                  </div>
                )}
              </dl>
            </section>
          ))}
          <section aria-labelledby="keys-board">
            <h3 id="keys-board">{t("keys.group.board")}</h3>
            <dl>
              {boardShortcuts().map(([key, what]) => (
                <div key={key}>
                  <dt>
                    <kbd>{key}</kbd>
                  </dt>
                  <dd>{what}</dd>
                </div>
              ))}
            </dl>
          </section>
        </div>
        <p className="muted keys-foot">
          <Link to="/settings/shortcuts" onClick={() => setOpen(false)}>
            {t("keys.edit")}
          </Link>
        </p>
      </div>
    </div>,
    document.body,
  );
}
