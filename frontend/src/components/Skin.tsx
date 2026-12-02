// The skin choice in the settings menu (Settings.tsx) and the /hello Skin step: Light · Dark (the default) · Auto
// (follow the system) · any other skin file (skins/<key>.yml or the deployment's own, card #361). A click saves the
// deployment's Appearance (lib/appearance: a database revision every browser shares, card #752); skin.js shows it.
import { useEffect, useState } from "react";
import { ApiError } from "../api";
import { t } from "../i18n/shell";
import { saveAppearance, skinApi, type SkinApi, type SkinChoice } from "../lib/appearance";

export type { SkinChoice } from "../lib/appearance";

// the current choice's label ("Light", "Auto", …), for summaries (the /hello Ready step)
export function skinName(): string {
  const skin = skinApi();
  return choiceLabel(skin, skin.get());
}

// "Auto" and the two base skins every install has (skins/light.yml, dark.yml) are the page's words, translated here
// (card 683); any other skin file's label is its own (data: a name its author chose)
export const choiceLabel = (skin: Pick<SkinApi, "label">, c: SkinChoice): string =>
  c === "auto" ? t("skin.auto") : c === "light" ? t("skin.light") : c === "dark" ? t("skin.dark") : skin.label(c);

// the shown choice, live: skin.js's `busyyaks:skin` event (a save here, on the Appearance page or in another place)
export function useSkinChoice(): SkinChoice {
  const [choice, setChoice] = useState<SkinChoice>(skinApi().get());
  useEffect(() => {
    const on = (e: Event) => setChoice((e as CustomEvent<{ choice: SkinChoice }>).detail.choice);
    document.addEventListener("busyyaks:skin", on);
    return () => document.removeEventListener("busyyaks:skin", on);
  }, []);
  return choice;
}

export function SkinSwitch() {
  const skin = skinApi();
  const choice = useSkinChoice();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const choose = async (c: SkinChoice) => {
    if (busy || c === choice) return;
    setBusy(true);
    setError(null);
    try {
      await saveAppearance({ skin: c });
    } catch (err) {
      setError(err instanceof ApiError ? `${err.status} · ${err.message}` : String(err));
    } finally {
      setBusy(false);
    }
  };
  return (
    <>
      <div className="seg skin-switch" role="radiogroup" aria-label={t("skin.label")} aria-busy={busy || undefined}>
        {skin.choices.map((c) => (
          <button
            key={c}
            type="button"
            role="radio"
            aria-checked={choice === c}
            className={choice === c ? "on" : undefined}
            onClick={() => void choose(c)}
          >
            {choiceLabel(skin, c)}
          </button>
        ))}
      </div>
      {error && (
        <span className="skin-error" role="alert">
          {t("skin.saveFailed", { error })}
        </span>
      )}
    </>
  );
}
