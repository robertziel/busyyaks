// The language switch (card 683): Auto (the browser's language, named) then every locale by its own name; a choice is
// stored for this browser and the page reloads in it (lib/lang.ts); Auto removes the stored pick. Shown in the settings menu and on /hello. `refusal`: why a change would lose something
// now (an unsaved draft) — every choice is off, the reason shown under the switch.
import { locale, LOCALE_NAMES, LOCALES } from "../vendor/agents_kanban";
import { t } from "../i18n/shell";
import { browserLang, chooseLang, langAuto, langStorage } from "../lib/lang";

export function LangSwitch({ refusal: given = null }: { refusal?: string | null }) {
  const auto = langAuto();
  const current = auto ? null : locale();
  const refusal = given ?? (langStorage() ? null : t("lang.noStorage"));
  return (
    <>
      <div className="seg lang-switch" role="radiogroup" aria-label={t("lang.label")}>
        <button
          type="button"
          role="radio"
          aria-checked={auto}
          className={auto ? "on" : undefined}
          disabled={refusal != null && !auto}
          title={t("lang.autoTitle")}
          onClick={() => !auto && chooseLang("auto")}
        >
          {t("lang.auto", { name: LOCALE_NAMES[browserLang()] })}
        </button>
        {LOCALES.map((l) => (
          <button
            key={l}
            type="button"
            role="radio"
            lang={l}
            aria-checked={current === l}
            className={current === l ? "on" : undefined}
            disabled={refusal != null && current !== l}
            onClick={() => current !== l && chooseLang(l)}
          >
            {LOCALE_NAMES[l]}
          </button>
        ))}
      </div>
      {refusal && <p className="muted lang-refusal">{refusal}</p>}
    </>
  );
}

// The page instead of the app when the stored language is no locale (lib/lang.ts langError): the reason as lang.js
// wrote it, and every language by its own name — a click stores it and reloads. No catalogue is read here: there is
// no language to read it in.
export function LangBroken({ error }: { error: string }) {
  return (
    <main className="wrap lang-broken" role="alert">
      <p lang="en">{error}</p>
      <div className="seg lang-switch">
        {LOCALES.map((l) => (
          <button key={l} type="button" lang={l} onClick={() => chooseLang(l)}>
            {LOCALE_NAMES[l]}
          </button>
        ))}
      </div>
    </main>
  );
}
