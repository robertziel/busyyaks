// One skin drawn small (card #752; shared with Customize's look carousel, card #776): its ground (and the wallpaper the
// Appearance doc gives it), a panel, two ink lines and an accent pill, from the skin's own swatch and corners. `sample`
// = the panel's two letters, in the caller's catalogue. Styles: styles/appearance.css (.ap-preview, .ap-pv-*).
import type { CSSProperties } from "react";
import { wallpaperOf, type AppearanceDoc, type SkinView } from "../lib/appearance";

const RADIUS: Record<string, string> = { none: "0px", sharp: "4px", soft: "12px", round: "18px" };

type Props = { s: SkinView; doc: AppearanceDoc; fonts: Record<string, string>; sample: string };

export function SkinPreview({ s, doc, fonts, sample }: Props) {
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
        <span className="ap-pv-title">{sample}</span>
        <span className="ap-pv-line" />
        <span className="ap-pv-line short" />
        <span className="ap-pv-pill" />
      </span>
    </span>
  );
}

// "Auto" drawn: the two base skins side by side (the system's scheme picks one)
export function AutoPreview({ skins, ...rest }: Omit<Props, "s"> & { skins: SkinView[] }) {
  return (
    <span className="ap-preview ap-auto" aria-hidden="true">
      {skins
        .filter((x) => x.key === "light" || x.key === "dark")
        .map((x) => (
          <SkinPreview key={x.key} s={x} {...rest} />
        ))}
    </span>
  );
}
