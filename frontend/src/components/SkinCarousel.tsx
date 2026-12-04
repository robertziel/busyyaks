// Customize's look carousel (card #776), opened from the bar's Skin button: every skin of the moment — Light · Dark · Auto, then the other skin files (the
// deployment's own too), as Settings → Appearance lists them — one card each, drawn small from its colours, corners and
// wallpaper (SkinPreview). A card picked is shown on the page at once and saved with Done (lib/customize pickSkin);
// Cancel puts the skin shown before back. The track scrolls sideways (a swipe on a phone, snapping to a card); ‹ ›
// page it while it has somewhere to go; the head counts the pick among the skins ("4 / 5": a phone shows no ‹ ›); the
// cards are one radio group: Tab lands on the picked card, ← → pick the one beside it. The picked card is
// kept in view (centred), without motion under prefers-reduced-motion. The skins come from the server (the Appearance
// API, as the settings page reads them); a failed read is said in place — beside the skins last read, if any.
import { useEffect, useRef, useState, type KeyboardEvent } from "react";
import { useResource } from "../api";
import { t } from "../i18n/shell";
import { APPEARANCE, skinApi, type AppearanceData, type SkinView } from "../lib/appearance";
import { pickSkin, useCustomize } from "../lib/customize";
import { choiceLabel } from "./Skin";
import { AutoPreview, SkinPreview } from "./SkinPreview";
import { ErrorState, Loading } from "./States";

const BASE_KEYS = ["light", "dark"];

// light, dark, auto, then the other skins, as the server lists them
export function lookChoices(skins: Pick<SkinView, "key">[]): string[] {
  return [...BASE_KEYS, "auto", ...skins.map((s) => s.key).filter((k) => !BASE_KEYS.includes(k))];
}

const still = () => window.matchMedia("(prefers-reduced-motion: reduce)").matches;

export function SkinCarousel() {
  const { data, error, reload } = useResource<AppearanceData>(APPEARANCE);
  const { editing } = useCustomize();
  const track = useRef<HTMLDivElement>(null);
  const [ends, setEnds] = useState({ start: true, end: true });
  const picked = editing?.look?.skin ?? skinApi().get();

  // the picked card in view, and whether ‹ › have anywhere to go
  useEffect(() => {
    const el = track.current;
    if (!el) return;
    const card = el.querySelector<HTMLElement>(`[data-look="${CSS.escape(picked)}"]`);
    // the track alone scrolls (scrollIntoView would scroll the page too, sideways on a phone)
    if (card)
      el.scrollTo?.({
        left: card.offsetLeft - (el.clientWidth - card.offsetWidth) / 2,
        behavior: still() ? "auto" : "smooth",
      });
  }, [picked, data]);
  useEffect(() => {
    const el = track.current;
    if (!el) return;
    const measure = () =>
      setEnds({ start: el.scrollLeft <= 1, end: el.scrollLeft + el.clientWidth >= el.scrollWidth - 1 });
    measure();
    el.addEventListener("scroll", measure, { passive: true });
    window.addEventListener("resize", measure);
    return () => {
      el.removeEventListener("scroll", measure);
      window.removeEventListener("resize", measure);
    };
  }, [data]);

  if (!data)
    return error ? (
      <ErrorState error={error} what={t("customize.look.what")} retry={reload} />
    ) : (
      <Loading what={t("customize.look.what")} inline />
    );

  const skin = skinApi();
  const keys = lookChoices(data.skins);
  // ‹ › only while the track has somewhere to scroll (every card fits: nothing to page)
  const scrolls = !(ends.start && ends.end);
  const doc = editing?.look?.start.doc ?? skin.appearance().doc;
  const label = (key: string) =>
    BASE_KEYS.includes(key) || key === "auto"
      ? choiceLabel(skin, key)
      : (data.skins.find((s) => s.key === key)?.label ?? key);
  const page = (dir: 1 | -1) => {
    const el = track.current!;
    el.scrollBy({ left: dir * el.clientWidth * 0.8, behavior: still() ? "auto" : "smooth" });
  };
  // a radio group's keys: ← → (and Home / End) pick the card beside and move the focus onto it
  const onKey = (e: KeyboardEvent<HTMLDivElement>) => {
    const i = keys.indexOf(picked);
    const last = keys.length - 1;
    const to: Record<string, number> = {
      ArrowRight: Math.min(i + 1, last),
      ArrowLeft: Math.max(i - 1, 0),
      Home: 0,
      End: last,
    };
    if (!(e.key in to)) return;
    e.preventDefault();
    const key = keys[to[e.key]!]!;
    pickSkin(key);
    track.current?.querySelector<HTMLElement>(`[data-look="${CSS.escape(key)}"]`)?.focus();
  };

  return (
    <section className="sk-car" id="sk-car" aria-labelledby="sk-car-h">
      <div className="sk-car-head">
        <h2 id="sk-car-h" className="sk-car-title">
          {t("customize.look.title")}
        </h2>
        <span className="sk-car-count" aria-hidden="true">
          {keys.indexOf(picked) + 1} / {keys.length}
        </span>
        <span className="sk-car-note">{t("customize.look.note")}</span>
      </div>
      {error && (
        <p className="sk-car-error" role="alert">
          {t("customize.look.stale", { error: `${error.status} · ${error.message}` })}
        </p>
      )}
      <div className="sk-car-row">
        {scrolls && (
          <button
            type="button"
            className="sk-car-nav"
            data-page="prev"
            aria-label={t("customize.look.prev")}
            title={t("customize.look.prev")}
            disabled={ends.start}
            onClick={() => page(-1)}
          >
            <span aria-hidden="true">‹</span>
          </button>
        )}
        <div className="sk-car-track" ref={track} role="radiogroup" aria-labelledby="sk-car-h" onKeyDown={onKey}>
          {keys.map((key) => {
            const s = data.skins.find((x) => x.key === key) ?? null;
            const on = key === picked;
            return (
              <button
                key={key}
                type="button"
                role="radio"
                aria-checked={on}
                tabIndex={on ? 0 : -1}
                className={`sk-card${on ? " on" : ""}`}
                data-look={key}
                onClick={() => pickSkin(key)}
              >
                {s ? (
                  <SkinPreview s={s} doc={doc} fonts={data.fonts} sample={t("customize.look.sample")} />
                ) : (
                  <AutoPreview skins={data.skins} doc={doc} fonts={data.fonts} sample={t("customize.look.sample")} />
                )}
                <span className="sk-card-name">
                  {on && (
                    <span className="sk-card-tick" aria-hidden="true">
                      ✓
                    </span>
                  )}
                  {label(key)}
                </span>
              </button>
            );
          })}
        </div>
        {scrolls && (
          <button
            type="button"
            className="sk-car-nav"
            data-page="next"
            aria-label={t("customize.look.next")}
            title={t("customize.look.next")}
            disabled={ends.end}
            onClick={() => page(1)}
          >
            <span aria-hidden="true">›</span>
          </button>
        )}
      </div>
    </section>
  );
}
