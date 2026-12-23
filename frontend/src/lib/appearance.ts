// The deployment's Appearance (card #752): which skin every page shows and the font / text size / density / wallpaper over it — a
// database revision (Busyyaks::AppearanceSettings) every browser and device shares. public/static/skin.js shows it
// before first paint (window.busyyaksSkin); a save here posts a new revision based on the one the page shows, then
// hands the saved one to skin.js. Someone saved in between (409): the newest is read and shown, the error is thrown.
import { ApiError, apiGet, apiPost } from "../api";

export const APPEARANCE = "/api/settings/appearance";

export type AppearanceDoc = {
  skin: string; // "auto" or a skin's key
  font: string | null; // null = the skin's own
  text: string | null;
  density: string; // comfortable (each skin as it is) | compact (more rows a screen), over any skin
  backgrounds: Record<string, string>; // skin key → a backgrounds/ file or "none"
};
export type SkinStyle = { font: string; radius: string; text: string; glass: boolean };
export type SkinView = {
  key: string;
  label: string;
  base: "light" | "dark";
  source: "busyyaks" | "deployment";
  style: SkinStyle;
  swatch: Record<string, string>;
  backgrounds: { file: string; url: string }[];
};
export type AppearanceData = {
  revision: { id: number; author: string; at: number };
  doc: AppearanceDoc;
  skins: SkinView[];
  fonts: Record<string, string>; // name → its CSS font stack
  texts: Record<string, string>; // name → its size (13px …)
  densities: string[]; // the names a revision's density may be
  skins_error: string | null;
  skins_css: string; // the skins' CSS as every page's <style id="skins-css"> has it (skin.js load())
  // the deployment's own CSS (custom/styles/*.css): the files every page carries, and why the newest did not load
  styles: { files: { file: string; bytes: number }[]; error: string | null };
  history: { id: number; author: string; at: number }[];
  revisions: number;
};

// "light" | "dark" | "auto" | another skin file's key
export type SkinChoice = string;
// a name the saved Appearance holds that no loaded skin has (skin.js): reported on every page until chosen again or
// forgotten — never dropped silently
export type Problem =
  | { kind: "skin"; skin: string }
  | { kind: "font"; name: string }
  | { kind: "text"; name: string }
  | { kind: "wallpaper"; skin: string; file: string } // a file of a loaded skin, gone
  | { kind: "wallpaperSkin"; skin: string; file: string }; // an entry for a skin that is gone
export type SkinMeta = { key: string; label: string; base: string; backgrounds: { file: string; url: string }[] };
export type SkinApi = {
  choices: SkinChoice[];
  skins: SkinMeta[];
  label(c: SkinChoice): string;
  get(): SkinChoice;
  appearance(): { revision: number; doc: AppearanceDoc };
  problems(): Problem[];
  show(revision: number, doc: AppearanceDoc): void;
  load(skins: SkinMeta[], css: string): void;
};

declare global {
  interface Window {
    busyyaksSkin?: SkinApi;
  }
}

export function skinApi(): SkinApi {
  const a = window.busyyaksSkin;
  if (!a) throw new Error("busyyaks: /static/skin.js did not load — the skin switch has nothing to drive");
  return a;
}

export const NONE = "none";

// the save that forgets a problem: a wallpaper entry removed, the font / text size back to the skin's own (a missing
// skin has none: a skin is chosen again in the grid)
export function forgetPatch(p: Problem, doc: AppearanceDoc): Partial<AppearanceDoc> | null {
  if (p.kind === "font") return { font: null };
  if (p.kind === "text") return { text: null };
  if (p.kind === "skin") return null;
  return { backgrounds: Object.fromEntries(Object.entries(doc.backgrounds).filter(([k]) => k !== p.skin)) };
}

// the wallpaper skin `s` shows under `doc`: the file named, none, or (nothing named) its first file
export function wallpaperOf(s: Pick<SkinView, "key" | "backgrounds">, doc: AppearanceDoc): string | null {
  const named = doc.backgrounds[s.key];
  if (named === NONE) return null;
  return named ?? s.backgrounds[0]?.file ?? null;
}

// the next wallpaper of skin `s` after the one shown (wraps)
export function nextWallpaper(s: Pick<SkinView, "key" | "backgrounds">, doc: AppearanceDoc): string | null {
  const files = s.backgrounds.map((b) => b.file);
  if (!files.length) return null;
  const now = wallpaperOf(s, doc);
  return files[(now === null ? -1 : files.indexOf(now)) + 1] ?? files[0]!;
}

// Save `patch` over the revision the page shows → the saved data (skin.js shows it). 409: the newest is read and
// shown, then the error is thrown for the caller to report.
export async function saveAppearance(patch: Partial<AppearanceDoc>): Promise<AppearanceData> {
  const skin = skinApi();
  const { revision, doc } = skin.appearance();
  try {
    const saved = await apiPost<AppearanceData>(APPEARANCE, { base: revision, doc: { ...doc, ...patch } });
    skin.show(saved.revision.id, saved.doc);
    return saved;
  } catch (err) {
    if (err instanceof ApiError && err.status === 409) {
      const newest = await apiGet<AppearanceData>(APPEARANCE);
      skin.show(newest.revision.id, newest.doc);
    }
    throw err;
  }
}

// The skin / wallpaper cycle, from the keys or the palette: the next skin choice (light, dark, auto, the
// others, wrapping) and the shown skin's next wallpaper
export function nextSkin(): Promise<AppearanceData> {
  const skin = skinApi();
  const c = skin.choices;
  return saveAppearance({ skin: c[(c.indexOf(skin.get()) + 1) % c.length]! });
}

export function nextShownWallpaper(): Promise<AppearanceData> | null {
  const skin = skinApi();
  const shown = skin.skins.find((s) => s.key === document.documentElement.getAttribute("data-skin-key"));
  if (!shown || !shown.backgrounds.length) return null;
  const { doc } = skin.appearance();
  return saveAppearance({ backgrounds: { ...doc.backgrounds, [shown.key]: nextWallpaper(shown, doc) ?? NONE } });
}
