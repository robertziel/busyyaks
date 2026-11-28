/* busyyaks language (card 683): this browser's choice, localStorage `busyyaks.lang` = one of LOCALES; nothing stored =
   Auto: the browser's own languages (navigator.languages, in its order), the first whose primary subtag is one of
   LOCALES ("pl-PL" → pl); none of them → English (the operator's rule, 2026-11-28: "take default language settings from
   browser or computer, allow change in settings cog"). A pick in the settings menu / on /hello is stored (English too);
   Auto clears it. A stored value that is no locale is an error the page shows (never read as English). Loaded render-blocking in <head> of the shell, so
   <html lang> is right before first paint, and the shell's loading line (shown while the bundle downloads, before any
   catalogue is loaded) is in the language: its words are here, one entry per locale — the bundle's catalogues
   (frontend/src/i18n/) hold every other word. frontend lib/lang.ts reads the choice through window.busyyaksLang;
   lang.test.ts checks LOCALES and SHELL against the bundle's locales. */
(function () {
  "use strict";
  var KEY = "busyyaks.lang";
  var DEFAULT = "en";
  var LOCALES = ["en", "pl", "ja", "de", "es", "fr", "ko"];
  // the loading line: [while loading, still loading after 20 s, the reload link]
  var SHELL = {
    en: ["loading busyyaks…", "Still loading — a slow or dropped connection?", "Reload the page"],
    pl: ["Ładowanie busyyaks…", "Nadal trwa ładowanie — wolne lub zerwane połączenie?", "Proszę odświeżyć stronę"],
    ja: ["busyyaks を読み込んでいます…", "まだ読み込み中です。接続が遅いか切れていませんか？", "ページを再読み込み"],
    de: ["busyyaks wird geladen…", "Lädt noch — ist die Verbindung langsam oder unterbrochen?", "Seite neu laden"],
    es: ["Cargando busyyaks…", "Sigue cargando: ¿conexión lenta o interrumpida?", "Recargar la página"],
    fr: ["Chargement de busyyaks…", "Toujours en cours : connexion lente ou interrompue ?", "Recharger la page"],
    ko: ["busyyaks 로드 중…", "아직 로드 중입니다. 연결이 느리거나 끊어졌습니까?", "페이지 새로 고침"],
  };

  // the first of the browser's languages busyyaks has (primary subtag: "pt-BR" → pt, "zh-Hant-TW" → zh), else English
  function browserLang() {
    var list = navigator.languages && navigator.languages.length ? navigator.languages : [navigator.language];
    for (var i = 0; i < list.length; i++) {
      var primary = String(list[i] || "")
        .toLowerCase()
        .split("-")[0];
      if (LOCALES.indexOf(primary) >= 0) return primary;
    }
    return DEFAULT;
  }

  // what this browser holds: {lang, auto: true} (nothing stored: the browser's language), {storage: false} when
  // localStorage refuses (nothing can be stored: Auto, and the switch says why it is off), {lang, auto: false} (a pick),
  // or {error} when the stored value is no locale — never read as English or the browser's language: the page shows
  // the error and asks for a language instead of starting (frontend main.tsx), the value left until the operator picks
  function read() {
    var v = null;
    try {
      v = localStorage.getItem(KEY);
    } catch (e) {
      return { lang: BROWSER, auto: true, storage: false };
    }
    if (v == null) return { lang: BROWSER, auto: true, storage: true };
    if (LOCALES.indexOf(v) < 0)
      return {
        lang: null,
        auto: false,
        storage: true,
        error:
          "busyyaks: the stored language " +
          JSON.stringify(v) +
          " (localStorage " +
          KEY +
          ") is not one of " +
          LOCALES.join(", "),
      };
    return { lang: v, auto: false, storage: true };
  }

  var BROWSER = browserLang();
  var state = read();
  var lang = state.lang;
  if (state.error) console.error(state.error);
  else document.documentElement.setAttribute("lang", lang);

  // the shell's loading line, once the body is parsed (before the bundle runs and replaces it)
  function shell() {
    var words = SHELL[lang];
    var els = document.querySelectorAll("[data-shell-text]");
    for (var i = 0; i < els.length; i++) els[i].textContent = words[Number(els[i].getAttribute("data-shell-text"))];
  }
  if (lang && lang !== DEFAULT) {
    if (document.readyState === "loading") document.addEventListener("readystatechange", shell, { once: true });
    else shell();
  }

  window.busyyaksLang = {
    locales: LOCALES.slice(),
    shell: SHELL,
    // the language, or null while `error` says why there is none
    get: function () {
      return lang;
    },
    error: state.error || null,
    // true: no pick stored — the language is the browser's (`browser`)
    auto: state.auto,
    browser: BROWSER,
    // false: this browser keeps nothing (the switch is off, saying so)
    storage: state.storage,
    // a locale (stored, English too) or "auto" (the key removed: the browser's language again)
    set: function (next) {
      if (next !== "auto" && LOCALES.indexOf(next) < 0)
        throw new Error("busyyaks: unknown language " + JSON.stringify(next));
      try {
        if (next === "auto") localStorage.removeItem(KEY);
        else localStorage.setItem(KEY, next);
      } catch (e) {
        throw new Error("busyyaks: this browser keeps no language choice (localStorage refused)");
      }
      lang = next === "auto" ? BROWSER : next;
    },
  };
})();
