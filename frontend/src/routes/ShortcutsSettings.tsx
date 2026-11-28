// /settings/shortcuts — Shortcuts: the key that starts / stops dictation in an open card. Record = press
// the combination; one the browser, the OS or the editor owns is refused with the reason. Kept in this browser.
// The shortcut is shown as key caps in a well; while recording the well listens (a ring) and shows the modifiers held
// so far; a refused combination shakes it, a saved one settles in.
import { Fragment, useEffect, useState } from "react";
import { useTitle } from "../lib/title";
import { t } from "../i18n/settings";
import {
  cancelLabel,
  CHANGED,
  comboOf,
  DEFAULT_SHORTCUT,
  heldOf,
  readShortcut,
  takenHint,
  touchScreen,
  type ShortcutState,
  writeShortcut,
} from "../lib/dictationShortcut";
import { comboKeys, comboLabel, comboRefusal, isMac, type KeyCombo } from "../vendor/agents_kanban";

// one cap per key; elsewhere than on a Mac the keys are joined by "+" (the well reads "Alt+R", as the label does)
function Caps({ combo, mac }: { combo: KeyCombo; mac: boolean }) {
  return comboKeys(combo, mac).map((key, i) => (
    <Fragment key={key}>
      {i > 0 && !mac && <span className="sc-plus">+</span>}
      <span className="sc-cap">{key}</span>
    </Fragment>
  ));
}

export function ShortcutsSettings() {
  useTitle(t("shortcuts.tabTitle"));
  const mac = isMac(navigator.platform);
  const [touch] = useState(touchScreen);
  const [state, setState] = useState<ShortcutState>(readShortcut);
  const [recording, setRecording] = useState(false);
  const [msg, setMsg] = useState<{ bad: boolean; text: string } | null>(null);
  const [held, setHeld] = useState<KeyCombo | null>(null); // recording: the modifiers down, the key still to come
  const [refusals, setRefusals] = useState(0); // each refused combination shakes the well again

  useEffect(() => {
    const on = () => setState(readShortcut());
    document.addEventListener(CHANGED, on);
    return () => document.removeEventListener(CHANGED, on);
  }, []);

  useEffect(() => {
    if (!recording) return;
    const onKey = (e: KeyboardEvent) => {
      e.preventDefault();
      e.stopPropagation();
      if (e.code === "Escape" && !e.altKey && !e.ctrlKey && !e.metaKey && !e.shiftKey) {
        setRecording(false);
        setMsg(null);
        return;
      }
      const c = comboOf(e);
      if (!c) {
        setHeld(heldOf(e)); // a modifier on its own: wait for the key
        return;
      }
      const why = comboRefusal(c);
      if (why) {
        setMsg({ bad: true, text: t("shortcuts.refused", { combo: comboLabel(c, mac), why }) });
        setRefusals((n) => n + 1);
        return;
      }
      const err = writeShortcut(c);
      setRecording(false);
      setMsg(
        err ? { bad: true, text: err } : { bad: false, text: t("shortcuts.saved", { combo: comboLabel(c, mac) }) },
      );
    };
    const onUp = (e: KeyboardEvent) => setHeld(heldOf(e));
    window.addEventListener("keydown", onKey, true);
    window.addEventListener("keyup", onUp, true);
    return () => {
      window.removeEventListener("keydown", onKey, true);
      window.removeEventListener("keyup", onUp, true);
      setHeld(null);
    };
  }, [recording, mac]);

  const set = (v: Parameters<typeof writeShortcut>[0], ok: string) => {
    const err = writeShortcut(v);
    setMsg(err ? { bad: true, text: err } : { bad: false, text: ok });
  };

  return (
    <>
      <h1>{t("shortcuts.heading")}</h1>
      <p className="muted as-meta">{t("shortcuts.meta")}</p>
      <section className="card as-section shortcuts">
        <h2>{t("shortcuts.holdHeading")}</h2>
        <p className="muted">{t("shortcuts.holdAbout")}</p>
        <div className="sc-row">
          <kbd
            key={refusals}
            className={`sc-key${recording ? " rec" : ""}${recording && refusals > 0 ? " refused" : ""}${msg && !msg.bad ? " saved" : ""}`}
            aria-label={t("shortcuts.current")}
          >
            {recording ? (
              held ? (
                <>
                  <Caps combo={held} mac={mac} />
                  <span className="sc-hint">…</span>
                </>
              ) : (
                <span className="sc-hint">{t("shortcuts.pressKeys")}</span>
              )
            ) : state.combo ? (
              <Caps combo={state.combo} mac={mac} />
            ) : (
              <span className="sc-hint">{t("shortcuts.none")}</span>
            )}
          </kbd>
          <button
            type="button"
            className={`btn${recording ? " primary" : ""}`}
            aria-pressed={recording}
            onClick={() => {
              setMsg(null);
              setRefusals(0);
              setRecording((r) => !r);
            }}
          >
            {recording ? cancelLabel(touch) : t("shortcuts.record")}
          </button>
          <button
            type="button"
            className="btn"
            disabled={recording || (!state.stored && !state.error)}
            onClick={() => set("default", t("shortcuts.reset", { combo: comboLabel(DEFAULT_SHORTCUT, mac) }))}
          >
            {t("shortcuts.resetTo", { combo: comboLabel(DEFAULT_SHORTCUT, mac) })}
          </button>
          <button
            type="button"
            className="btn"
            disabled={recording || (state.stored && state.combo === null && !state.error)}
            onClick={() => set(null, t("shortcuts.noShortcut"))}
          >
            {t("shortcuts.noneButton")}
          </button>
        </div>
        {state.error && (
          <div className="flash bad" role="alert">
            <i className="dot bad" />
            {t("shortcuts.errorFix", { error: state.error })}
          </div>
        )}
        {msg && (
          <p className={`sc-msg ${msg.bad ? "err" : "ok"}`} role={msg.bad ? "alert" : "status"}>
            {msg.text}
          </p>
        )}
        {recording && held && (
          // shown only when the key still has not come after a moment (CSS delay): a combination another app on this
          // computer takes (a global hotkey) never reaches the browser — only its modifiers do
          <p className="sc-msg sc-taken muted" role="status">
            {takenHint(held, mac)}
          </p>
        )}
      </section>
    </>
  );
}
