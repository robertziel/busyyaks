// The skin choice in the settings menu (Settings.tsx): Light · Dark (the default) · Auto (follow the system) · any
// other skin file of the repo (skins/<key>.yml, card #361) over public/static/skin.js, which owns the choice (this
// browser's localStorage) and puts the skin on <html data-skin> before first paint. This only drives it.
import { useEffect, useState } from "react";
import { t } from "../i18n/shell";

// "light" | "dark" | "auto" | another skin file's key
export type SkinChoice = string;
type SkinApi = { choices: SkinChoice[]; label(c: SkinChoice): string; get(): SkinChoice; set(c: SkinChoice): void };

declare global {
  interface Window {
    busyyaksSkin?: SkinApi;
  }
}

function api(): SkinApi {
  const a = window.busyyaksSkin;
  if (!a) throw new Error("busyyaks: /static/skin.js did not load — the skin switch has nothing to drive");
  return a;
}

// the current choice's label ("Light", "Auto", …), for summaries (the /hello Ready step)
export function skinName(): string {
  const skin = api();
  return choiceLabel(skin, skin.get());
}

// "Auto" and the two base skins every install has (skins/light.yml, dark.yml) are the page's words, translated here
// (card 683); any other skin file's label is its own (data: a name its author chose)
const choiceLabel = (skin: SkinApi, c: SkinChoice): string =>
  c === "auto" ? t("skin.auto") : c === "light" ? t("skin.light") : c === "dark" ? t("skin.dark") : skin.label(c);

export function SkinSwitch() {
  const skin = api();
  const [choice, setChoice] = useState<SkinChoice>(skin.get());
  useEffect(() => {
    const on = (e: Event) => setChoice((e as CustomEvent<{ choice: SkinChoice }>).detail.choice);
    document.addEventListener("busyyaks:skin", on);
    return () => document.removeEventListener("busyyaks:skin", on);
  }, []);
  return (
    <div className="seg skin-switch" role="radiogroup" aria-label={t("skin.label")}>
      {skin.choices.map((c) => (
        <button
          key={c}
          type="button"
          role="radio"
          aria-checked={choice === c}
          className={choice === c ? "on" : undefined}
          onClick={() => skin.set(c)}
        >
          {choiceLabel(skin, c)}
        </button>
      ))}
    </div>
  );
}
