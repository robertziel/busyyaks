// The saved Appearance names what no loaded skin has (a skin or wallpaper file removed since, an unknown font / size):
// skin.js reports each PROBLEM (the shown skin's or any other's) and shows the dark base for a missing skin; this banner
// — on every page — says each in the page's language and links to Settings → Appearance, where it is chosen again or
// forgotten (card #752; never a silent stand-in, never dropped silently).
import { useEffect, useState } from "react";
import { Link } from "react-router-dom";
import { t } from "../i18n/shell";
import { skinApi, type Problem } from "../lib/appearance";
import { choiceLabel } from "./Skin";

// one problem in words ("Skin “ocean” is gone — showing Dark.")
export function problemText(p: Problem): string {
  switch (p.kind) {
    case "skin":
      return t("appearance.problem.skin", { skin: p.skin, shown: choiceLabel(skinApi(), "dark") });
    case "font":
      return t("appearance.problem.font", { name: p.name });
    case "text":
      return t("appearance.problem.text", { name: p.name });
    case "wallpaper":
      return t("appearance.problem.wallpaper", { file: p.file, skin: p.skin });
    case "wallpaperSkin":
      return t("appearance.problem.wallpaperSkin", { file: p.file, skin: p.skin });
  }
}

// skin.js's problems, live (every `busyyaks:skin`: a save, a newer skin list)
export function useProblems(): Problem[] {
  const [problems, setProblems] = useState<Problem[]>(() => skinApi().problems());
  useEffect(() => {
    const on = (e: Event) => setProblems((e as CustomEvent<{ problems: Problem[] }>).detail.problems);
    document.addEventListener("busyyaks:skin", on);
    return () => document.removeEventListener("busyyaks:skin", on);
  }, []);
  return problems;
}

export function AppearanceBanner() {
  const problems = useProblems();
  if (!problems.length) return null;
  return (
    <div className="flash bad appearance-banner" role="alert">
      <i className="dot bad" />
      <span>{problems.map(problemText).join(" ")}</span>
      <Link className="btn small" to="/settings/appearance">
        {t("appearance.bannerFix")}
      </Link>
    </div>
  );
}
