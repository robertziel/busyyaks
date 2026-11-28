// The operator's language (card 683), owned by public/static/lang.js (render-blocking in the shell's <head>: this
// browser's localStorage `busyyaks.lang`; nothing stored = Auto: the browser's languages, the first busyyaks has, else
// English — the operator's rule 2026-11-28). Read once at boot
// (main.tsx, before the first render) into the engine's setLocale; a change stores the choice and reloads the page, so
// every word, date and number is in the new language at once.
import { isLocale, setLocale, type Locale } from "../vendor/agents_kanban";

type LangApi = {
  locales: string[];
  get(): string | null;
  error: string | null;
  storage: boolean;
  auto: boolean;
  browser: string;
  set(l: string): void;
};

declare global {
  interface Window {
    busyyaksLang?: LangApi;
  }
}

function api(): LangApi {
  const a = window.busyyaksLang;
  if (!a) throw new Error("busyyaks: /static/lang.js did not load — the page has no language");
  return a;
}

// the stored choice that is no locale (lang.js `error`): the page asks for a language instead of starting — never English
export function langError(): string | null {
  return api().error;
}

// false: this browser keeps no choice (localStorage refused) — English, and the switch says why it is off
export function langStorage(): boolean {
  return api().storage;
}

export function initLang(): Locale {
  const l = api().get();
  if (!isLocale(l)) throw new Error(`busyyaks: lang.js answered ${JSON.stringify(l)}, no locale of the bundle`);
  setLocale(l);
  return l;
}

// no pick stored: the page follows the browser's language (`browserLang`)
export function langAuto(): boolean {
  return api().auto;
}

// what Auto resolves to in this browser (a locale: lang.js picks only LOCALES, else English)
export function browserLang(): Locale {
  const b = api().browser;
  if (!isLocale(b)) throw new Error(`busyyaks: lang.js resolved the browser to ${JSON.stringify(b)}, no locale`);
  return b;
}

// a locale (stored for this browser) or "auto" (the stored pick removed: the browser's language)
export function chooseLang(l: Locale | "auto"): void {
  api().set(l);
  window.location.reload();
}
