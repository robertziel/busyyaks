/// <reference types="node" />
// public/static/lang.js (the render-blocking language choice, outside the bundle) run in a stub browser: nothing stored
// = Auto, the browser's first language busyyaks has (else English); a pick is stored (English too), Auto clears it; a
// stored value that is no locale is an error, never a language; the shell's loading line is filled in the language —
// and its locales and loading words are the bundle's locales, each non-empty (card 683).
import { readFileSync } from "node:fs";
import { runInNewContext } from "node:vm";
import { describe, expect, it } from "vitest";
import { LOCALES } from "../vendor/agents_kanban";

const SOURCE = readFileSync(new URL("../../../public/static/lang.js", import.meta.url), "utf8");
const KEY = "busyyaks.lang";
type Lang = {
  locales: string[];
  shell: Record<string, string[]>;
  get(): string | null;
  error: string | null;
  storage: boolean;
  auto: boolean;
  browser: string;
  set(l: string): void;
};

// `browser`: navigator.languages (null = a browser with only navigator.language, given as `language`)
function boot(stored: string | null, throws = false, browser: string[] | null = ["en-US"], language = "en-US") {
  const store = new Map<string, string>(stored == null ? [] : [[KEY, stored]]);
  const attrs = new Map<string, string>();
  const errors: string[] = [];
  const els = [0, 1, 2].map((i) => ({ textContent: "en", getAttribute: () => String(i) }));
  const window: { busyyaksLang?: Lang } = {};
  runInNewContext(SOURCE, {
    window,
    navigator: { languages: browser, language },
    localStorage: {
      getItem: (k: string) => {
        if (throws) throw new Error("SecurityError");
        return store.get(k) ?? null;
      },
      setItem: (k: string, v: string) => {
        if (throws) throw new Error("QuotaExceededError");
        store.set(k, v);
      },
      removeItem: (k: string) => void store.delete(k),
    },
    document: {
      readyState: "interactive",
      documentElement: { setAttribute: (k: string, v: string) => attrs.set(k, v) },
      querySelectorAll: () => els,
      addEventListener: () => {},
    },
    console: { error: (m: string) => errors.push(m) },
  });
  if (!window.busyyaksLang) throw new Error("lang.js set no window.busyyaksLang");
  return { lang: window.busyyaksLang, store, attrs, errors, els };
}

describe("lang.js", () => {
  it("follows the browser when nothing is stored: English browser → English, the loading line as the server wrote it", () => {
    const b = boot(null);
    expect(b.lang.get()).toBe("en");
    expect(b.lang.auto).toBe(true);
    expect(b.lang.storage).toBe(true);
    expect(b.lang.error).toBeNull();
    expect(b.attrs.get("lang")).toBe("en");
    expect(b.els.map((e) => e.textContent)).toEqual(["en", "en", "en"]);
  });
  it("takes the browser's first language busyyaks has, by its primary subtag", () => {
    const b = boot(null, false, ["pt-BR", "ja-JP", "de"]);
    expect(b.lang.get()).toBe("ja");
    expect(b.lang.browser).toBe("ja");
    expect(b.lang.auto).toBe(true);
    expect(b.attrs.get("lang")).toBe("ja");
    expect(b.els.map((e) => e.textContent)).toEqual(b.lang.shell.ja);
  });
  it("reads navigator.language when the browser lists no languages", () => {
    expect(boot(null, false, null, "ko-KR").lang.get()).toBe("ko");
    expect(boot(null, false, [], "fr").lang.get()).toBe("fr");
  });
  it("is English when none of the browser's languages is one busyyaks has", () => {
    const b = boot(null, false, ["pt-BR", "it"]);
    expect(b.lang.get()).toBe("en");
    expect(b.lang.browser).toBe("en");
  });
  it("a stored pick beats the browser", () => {
    const b = boot("ja", false, ["de-DE"]);
    expect(b.lang.get()).toBe("ja");
    expect(b.lang.auto).toBe(false);
    expect(b.lang.browser).toBe("de");
    expect(b.attrs.get("lang")).toBe("ja");
    expect(b.els.map((e) => e.textContent)).toEqual(b.lang.shell.ja);
  });
  it("never reads a stored value that is no locale as English or the browser's: no language, the error named, the value kept", () => {
    const b = boot("xx", false, ["de"]);
    expect(b.lang.get()).toBeNull();
    expect(b.lang.error).toContain('"xx"');
    expect(b.attrs.has("lang")).toBe(false);
    expect(b.store.get(KEY)).toBe("xx");
    expect(b.errors[0]).toContain('"xx"');
    b.lang.set("pl"); // the operator's pick on the error page replaces it
    expect(b.store.get(KEY)).toBe("pl");
  });
  it("stores every pick, English too; Auto clears it and goes back to the browser's; an unknown one throws", () => {
    const b = boot("pl", false, ["de"]);
    b.lang.set("en");
    expect(b.store.get(KEY)).toBe("en");
    b.lang.set("auto");
    expect(b.store.has(KEY)).toBe(false);
    expect(b.lang.get()).toBe("de");
    expect(() => b.lang.set("xx")).toThrow(/unknown language/);
  });
  it("says so when the browser keeps nothing: Auto, storage false", () => {
    const b = boot(null, true, ["es-ES"]);
    expect(b.lang.get()).toBe("es");
    expect(b.lang.auto).toBe(true);
    expect(b.lang.storage).toBe(false);
    expect(b.lang.error).toBeNull();
    expect(() => b.lang.set("pl")).toThrow(/keeps no language/);
  });
  it("knows exactly the bundle's locales, each with its three loading words", () => {
    const { lang } = boot(null);
    expect(lang.locales).toEqual([...LOCALES]);
    expect(Object.keys(lang.shell).sort()).toEqual([...LOCALES].sort());
    for (const l of LOCALES) {
      expect(lang.shell[l]).toHaveLength(3);
      for (const w of lang.shell[l] ?? []) expect(w.trim()).not.toBe("");
    }
  });
});
