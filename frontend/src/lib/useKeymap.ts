// The app's one keydown listener (card #752): the registry's combos (lib/keymap, this browser's choices, re-read when
// Settings → Shortcuts saves one) run their action. A key a page already handled (defaultPrevented) is left alone.
import { useEffect, useState } from "react";
import { isMac } from "../vendor/agents_kanban";
import { actionFor, KEYMAP_CHANGED, readKeymap, runAction, type Keymap } from "./keymap";

const inField = (el: EventTarget | null): boolean =>
  el instanceof HTMLElement && (el.isContentEditable || /^(INPUT|TEXTAREA|SELECT)$/.test(el.tagName));

export function useKeymap(): Keymap {
  const mac = isMac(navigator.platform);
  const [map, setMap] = useState<Keymap>(() => readKeymap(mac));
  useEffect(() => {
    const changed = () => setMap(readKeymap(mac));
    document.addEventListener(KEYMAP_CHANGED, changed);
    return () => document.removeEventListener(KEYMAP_CHANGED, changed);
  }, [mac]);
  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      if (e.defaultPrevented || e.repeat) return;
      const id = actionFor(e, map, inField(e.target));
      if (!id) return;
      e.preventDefault();
      runAction(id);
    };
    document.addEventListener("keydown", onKey);
    return () => document.removeEventListener("keydown", onKey);
  }, [map]);
  return map;
}
