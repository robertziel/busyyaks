// /settings/appearance — Appearance (card #752): the deployment's look, shared by every browser
// and device. A grid of the skins (busyyaks's skins/ and the deployment's own, each drawn from its colours, style and
// first wallpaper), the font and text size over the skin, the shown skin's wallpapers (with Next
// cycle), the revisions kept. Every choice is saved at once as a new revision (lib/appearance) and shown live by
// skin.js; a refusal or a newer revision (409) is shown in the section it came from, never a guess. The skins are the
// server's of the moment (handed to skin.js too: a skin file added since the page loaded is in the grid and can be
// shown, no reload). Every saved name no skin has any more is listed with Forget (the banner on every page says them
// meanwhile). Skin files that no longer load are reported beside the last good ones (the server's skins_error); so are
// the deployment's own CSS files (styles).
import { useEffect, useState, type CSSProperties } from "react";
import { ApiError, useResource } from "../api";
import { ErrorState, Loading } from "../components/States";
import { choiceLabel, useSkinChoice } from "../components/Skin";
import { problemText, useProblems } from "../components/AppearanceBanner";
import { ago, at } from "../lib/format";
import { useTitle } from "../lib/title";
import { t } from "../i18n/settings";
import {
  APPEARANCE,
  forgetPatch,
  NONE,
  nextWallpaper,
  saveAppearance,
  skinApi,
  wallpaperOf,
  type AppearanceData,
  type AppearanceDoc,
  type SkinView,
} from "../lib/appearance";

type Where = "skin" | "font" | "wall" | "stale";
const BASE_KEYS = ["light", "dark"];

const RADIUS: Record<string, string> = { none: "0px", sharp: "4px", soft: "12px", round: "18px" };

// one skin drawn small: its ground (and wallpaper), a panel, two ink lines and an accent pill
function Preview({ s, doc, fonts }: { s: SkinView; doc: AppearanceDoc; fonts: Record<string, string> }) {
  const wall = wallpaperOf(s, doc);
  const url = s.backgrounds.find((b) => b.file === wall)?.url;
  const style = {
    "--pv-bg": s.swatch["--bg"],
    "--pv-panel": s.swatch["--panel"],
    "--pv-ink": s.swatch["--ink"],
    "--pv-dim": s.swatch["--ink-dim"],
    "--pv-accent": s.swatch["--accent"],
    "--pv-line": s.swatch["--line"],
    "--pv-radius": RADIUS[s.style.radius] ?? "0px",
    backgroundImage: url ? `url("${url}")` : undefined,
    fontFamily: fonts[doc.font ?? s.style.font],
  } as CSSProperties;
  return (
    <span className="ap-preview" style={style} aria-hidden="true">
      <span className="ap-pv-panel">
        <span className="ap-pv-title">{t("appearance.sample")}</span>
        <span className="ap-pv-line" />
        <span className="ap-pv-line short" />
        <span className="ap-pv-pill" />
      </span>
    </span>
  );
}

export function AppearanceSettings() {
  useTitle(t("appearance.tabTitle"));
  const { data, error, loading, reload } = useResource<AppearanceData>(APPEARANCE);
  const choice = useSkinChoice();
  const [doc, setDoc] = useState<AppearanceDoc | null>(null);
  const [saving, setSaving] = useState<Where | null>(null);
  const [status, setStatus] = useState<{
    at: Where;
    ok: boolean;
    text: string;
  } | null>(null);
  const problems = useProblems();

  // the page follows what skin.js shows (a save here, in the cog, or the newest after a 409)
  useEffect(() => {
    const on = (e: Event) => {
      setDoc((e as CustomEvent<{ doc: AppearanceDoc }>).detail.doc);
    };
    document.addEventListener("busyyaks:skin", on);
    setDoc(skinApi().appearance().doc);
    return () => document.removeEventListener("busyyaks:skin", on);
  }, []);
  // the skins of the moment to skin.js: the cog, the palette and the banner follow the same list as this grid
  useEffect(() => {
    if (data) skinApi().load(data.skins, data.skins_css);
  }, [data]);

  if (loading) return <Loading what={t("appearance.what")} />;
  if (error && !data) return <ErrorState error={error} what={t("appearance.what")} retry={reload} />;
  if (!data || !doc) return null;

  // `at`: the section the choice was made in — its result is said there, in view
  const save = async (at: Where, patch: Partial<AppearanceDoc>) => {
    if (saving) return;
    setSaving(at);
    setStatus(null);
    try {
      const saved = await saveAppearance(patch);
      setStatus({ at, ok: true, text: t("appearance.saved", { id: saved.revision.id }) });
    } catch (err) {
      const conflict = err instanceof ApiError && err.status === 409;
      const text = conflict
        ? t("appearance.conflict")
        : err instanceof ApiError
          ? `${err.status} · ${err.message}`
          : String(err);
      setStatus({ at, ok: false, text });
    } finally {
      setSaving(null);
      void reload();
    }
  };
  const said = (at: Where) => (
    <p className="ap-status" role="status" aria-live="polite">
      {saving === at ? (
        <span className="muted">{t("common.saving")}</span>
      ) : status?.at === at ? (
        <span className={status.ok ? "ap-ok" : "ap-bad"}>{status.text}</span>
      ) : null}
    </p>
  );

  const skin = skinApi();
  const shownKey =
    choice === "auto"
      ? (document.documentElement.getAttribute("data-skin-key") ?? "dark")
      : (data.skins.find((s) => s.key === choice)?.key ?? null);
  const shown = data.skins.find((s) => s.key === shownKey) ?? null;
  const wall = shown ? wallpaperOf(shown, doc) : null;
  // light, dark, auto, then the other skins of the moment (the server's list, not the one the page loaded with)
  const choices: { key: string; s: SkinView | null }[] = [
    ...BASE_KEYS,
    "auto",
    ...data.skins.map((s) => s.key).filter((k) => !BASE_KEYS.includes(k)),
  ].map((c) => ({ key: c, s: data.skins.find((s) => s.key === c) ?? null }));
  const label = (key: string) =>
    BASE_KEYS.includes(key) || key === "auto"
      ? choiceLabel(skin, key)
      : (data.skins.find((s) => s.key === key)?.label ?? key);
  const fontNames = Object.keys(data.fonts);
  const textNames = Object.keys(data.texts);

  return (
    <div className="ap">
      <h1>
        {t("appearance.heading")} <span className="tag mono">{t("appearance.rev", { n: data.revision.id })}</span>
      </h1>
      <p className="muted ap-meta">
        {data.revision.author} · {at(data.revision.at)} · {t("common.kept", { n: data.revisions })} ·{" "}
        {t("appearance.counts", {
          n: data.skins.length,
          d: data.skins.filter((s) => s.source === "deployment").length,
        })}
      </p>
      {data.skins_error && (
        <div className="flash bad" role="alert">
          <i className="dot bad" />
          <span>{t("appearance.skinsError", { error: data.skins_error })}</span>
        </div>
      )}

      {data.styles.error && (
        <div className="flash bad" role="alert">
          <i className="dot bad" />
          <span>{t("appearance.stylesError", { error: data.styles.error })}</span>
        </div>
      )}
      {data.styles.files.length > 0 && (
        <p className="muted ap-meta mono">
          {t("appearance.styles", { files: data.styles.files.map((f) => f.file).join(", ") })}
        </p>
      )}

      <section className="card ap-section" aria-labelledby="ap-skin-h">
        <h2 id="ap-skin-h">{t("appearance.skin")}</h2>
        <div
          className="ap-grid"
          role="radiogroup"
          aria-labelledby="ap-skin-h"
          aria-busy={saving === "skin" || undefined}
        >
          {choices.map(({ key, s }) => (
            <button
              key={key}
              type="button"
              role="radio"
              aria-checked={choice === key}
              className={`ap-skin${choice === key ? " on" : ""}`}
              onClick={() => void save("skin", { skin: key })}
            >
              {s ? (
                <Preview s={s} doc={doc} fonts={data.fonts} />
              ) : (
                <span className="ap-preview ap-auto" aria-hidden="true">
                  {data.skins
                    .filter((x) => x.key === "light" || x.key === "dark")
                    .map((x) => (
                      <Preview key={x.key} s={x} doc={doc} fonts={data.fonts} />
                    ))}
                </span>
              )}
              <span className="ap-name">{label(key)}</span>
              <span className="ap-tags mono">
                {s
                  ? [
                      s.base,
                      s.source === "deployment" ? t("appearance.deployment") : null,
                      [s.style.font, s.style.radius, s.style.glass ? t("appearance.glass") : null]
                        .filter(Boolean)
                        .join(" · "),
                      s.backgrounds.length ? t("appearance.wallpapers", { n: s.backgrounds.length }) : null,
                    ]
                      .filter(Boolean)
                      .join(" · ")
                  : t("appearance.autoTags")}
              </span>
            </button>
          ))}
        </div>
        {said("skin")}
      </section>

      {problems.length > 0 && (
        <section className="card ap-section ap-stale" aria-labelledby="ap-stale-h">
          <h2 id="ap-stale-h">{t("appearance.staleHeading")}</h2>
          <p className="muted">{t("appearance.staleAbout")}</p>
          <ul className="ap-stale-list">
            {problems.map((p) => {
              const patch = forgetPatch(p, doc);
              return (
                <li key={JSON.stringify(p)}>
                  <span>{problemText(p)}</span>
                  {patch ? (
                    <button type="button" className="btn small" onClick={() => void save("stale", patch)}>
                      {t("appearance.forget")}
                    </button>
                  ) : (
                    <span className="muted">{t("appearance.chooseAbove")}</span>
                  )}
                </li>
              );
            })}
          </ul>
          {said("stale")}
        </section>
      )}

      <section className="card ap-section" aria-labelledby="ap-font-h">
        <h2 id="ap-font-h">{t("appearance.font")}</h2>
        <div className="seg ap-seg" role="radiogroup" aria-labelledby="ap-font-h">
          {[null, ...fontNames].map((f) => (
            <button
              key={f ?? "skin"}
              type="button"
              role="radio"
              aria-checked={doc.font === f}
              className={doc.font === f ? "on" : undefined}
              style={f ? { fontFamily: data.fonts[f] } : undefined}
              onClick={() => void save("font", { font: f })}
            >
              {f
                ? t(`appearance.font.${f}` as "appearance.font.system")
                : t("appearance.fromSkin", { v: shown?.style.font ?? "—" })}
            </button>
          ))}
        </div>
        <h2 id="ap-text-h">{t("appearance.text")}</h2>
        <div className="seg ap-seg" role="radiogroup" aria-labelledby="ap-text-h">
          {[null, ...textNames].map((x) => (
            <button
              key={x ?? "skin"}
              type="button"
              role="radio"
              aria-checked={doc.text === x}
              className={doc.text === x ? "on" : undefined}
              onClick={() => void save("font", { text: x })}
            >
              {x
                ? `${t(`appearance.text.${x}` as "appearance.text.small")} · ${data.texts[x]}`
                : t("appearance.fromSkin", { v: shown?.style.text ?? "—" })}
            </button>
          ))}
        </div>
        {said("font")}
      </section>

      {shown && (
        <section className="card ap-section" aria-labelledby="ap-wall-h">
          <h2 id="ap-wall-h">
            {t("appearance.wallpaper", { skin: label(shown.key) })}{" "}
            <span className="muted mono">{wall ?? t("appearance.none")}</span>
          </h2>
          {shown.backgrounds.length ? (
            <>
              <div className="ap-walls" role="radiogroup" aria-labelledby="ap-wall-h">
                <button
                  type="button"
                  role="radio"
                  aria-checked={wall === null}
                  className={`ap-wall ap-wall-none${wall === null ? " on" : ""}`}
                  onClick={() => void save("wall", { backgrounds: { ...doc.backgrounds, [shown.key]: NONE } })}
                >
                  {t("appearance.none")}
                </button>
                {shown.backgrounds.map((b) => (
                  <button
                    key={b.file}
                    type="button"
                    role="radio"
                    aria-checked={wall === b.file}
                    aria-label={b.file}
                    title={b.file}
                    className={`ap-wall${wall === b.file ? " on" : ""}`}
                    style={{ backgroundImage: `url("${b.url}")` }}
                    onClick={() =>
                      void save("wall", {
                        backgrounds: { ...doc.backgrounds, [shown.key]: b.file },
                      })
                    }
                  />
                ))}
              </div>
              <button
                type="button"
                className="btn small"
                onClick={() =>
                  void save("wall", {
                    backgrounds: { ...doc.backgrounds, [shown.key]: nextWallpaper(shown, doc) ?? NONE },
                  })
                }
              >
                {t("appearance.next")}
              </button>
            </>
          ) : (
            // always the deployment's folder: skins/ is busyyaks's and never edited (a skin there is copied over)
            <p className="muted">{t("appearance.noWallpapers", { key: shown.key })}</p>
          )}
          {said("wall")}
        </section>
      )}

      <section className="card ap-history" aria-labelledby="ap-history-h">
        <h2 id="ap-history-h">
          {t("common.history", { n: data.revisions })}
          {data.revisions > data.history.length && t("common.historyNewest", { n: data.history.length })}
        </h2>
        <ol className="ap-revs">
          {data.history.map((h) => (
            <li
              key={h.id}
              className={h.id === data.revision.id ? "current" : undefined}
              aria-current={h.id === data.revision.id || undefined}
            >
              <b className="mono">{h.id}</b>
              <span>{h.author}</span>
              <time className="mono" dateTime={new Date(h.at * 1000).toISOString()}>
                {at(h.at)}
              </time>
              <span className="muted mono">{ago(h.at)}</span>
            </li>
          ))}
        </ol>
      </section>
    </div>
  );
}
