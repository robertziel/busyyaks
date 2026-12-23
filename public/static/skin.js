/* busyyaks skins (card #361) and the deployment's Appearance (card #752). Every skin is a file — skins/<key>.yml of this
   checkout or the deployment's own (SKINS_LOCAL_DIR) — listed by the page in <meta name="skins"> ({key, label, base,
   backgrounds}), their colours and style in the page's <style id="skins-css">: a base skin's on
   :root[data-skin="<base>"], any other's on :root[data-skin-key="<key>"] (Busyyaks::Skins). The skin shown is the
   deployment's Appearance — <meta name="appearance"> {revision, doc: {skin, font, text, density, backgrounds}, fonts,
   texts, densities}:
   a database revision every browser and device shares (it replaced each browser's localStorage choice).
   A skin is shown as data-skin=<its base> + data-skin-key=<key>, so every rule for its base applies too; the font and
   text-size overrides and the wallpaper go on <html>'s own style (--sans, --text-size, --wallpaper); the density is
   <html data-density> (comfortable = each skin as it is; compact = frontend/src/styles/density.css, over any skin).
   Loaded render-blocking in <head> of every page so the look is on <html> before first paint. Every name the saved
   Appearance holds that no loaded skin has (the skin, any skin's wallpaper entry — shown or not — a font or text size:
   a file removed since) is a PROBLEM: reported in the console, on <html data-appearance-error> and in the event (the
   SPA's banner says each, Settings → Appearance offers to choose again or forget it); a missing skin shows the dark
   base — the page never guesses another one. The SPA (Skin.tsx, the Appearance page) saves a revision and calls
   window.busyyaksSkin.show(revision, doc); the Appearance page hands it the skins of the moment with load(list, css)
   (a skin file added or removed since the page loaded, no reload needed); listeners get the `busyyaks:skin` event. */
(function () {
  "use strict";
  var BASES = ["light", "dark"];
  var AUTO = "auto";
  var NONE = "none";
  var SHOWN_ON_ERROR = "dark"; // what a saved skin no file has any more shows, with the error on <html>
  var mq = window.matchMedia("(prefers-color-scheme: dark)");

  function meta(name) {
    var tag = document.querySelector('meta[name="' + name + '"]');
    if (!tag) throw new Error('busyyaks: the page has no <meta name="' + name + '"> (app/templates/*.html.erb)');
    return JSON.parse(tag.getAttribute("content"));
  }

  function find(key) {
    for (var i = 0; i < skins.length; i++) if (skins[i].key === key) return skins[i];
    return null;
  }

  // a skins list ({key, label, base, backgrounds}): a malformed one is broken — thrown, never "no skins"
  function checked(list) {
    if (!Array.isArray(list)) throw new Error("busyyaks: skins must be a list of {key, label, base, backgrounds}");
    list.forEach(function (s) {
      if (!s || typeof s.key !== "string" || typeof s.label !== "string" || BASES.indexOf(s.base) < 0)
        throw new Error("busyyaks: bad skin " + JSON.stringify(s));
      if (s.key === AUTO) throw new Error("busyyaks: no skin may be called auto");
      if (!Array.isArray(s.backgrounds)) throw new Error("busyyaks: skin " + s.key + " has no backgrounds list");
    });
    BASES.forEach(function (b) {
      var found = list.some(function (s) {
        return s.key === b;
      });
      if (!found) throw new Error("busyyaks: the page lists no " + b + " skin (skins/" + b + ".yml)");
    });
    return list;
  }

  // the switch's order: light, dark (the base shown on an error), auto, then the other skins as the list has them
  function choicesOf(list) {
    return BASES.concat(
      [AUTO],
      list
        .filter(function (s) {
          return BASES.indexOf(s.key) < 0;
        })
        .map(function (s) {
          return s.key;
        }),
    );
  }

  // the page's skins and Appearance: a page without them, or a malformed one, is broken — thrown
  var skins = checked(meta("skins"));
  var look = meta("appearance");
  if (
    !look ||
    typeof look.revision !== "number" ||
    !look.doc ||
    !look.fonts ||
    !look.texts ||
    !Array.isArray(look.densities)
  )
    throw new Error("busyyaks: bad appearance " + JSON.stringify(look));

  function hasFile(s, file) {
    for (var i = 0; i < s.backgrounds.length; i++) if (s.backgrounds[i].file === file) return s.backgrounds[i];
    return null;
  }

  // the wallpaper of skin `s` under `doc`: the one named, "none", or (nothing named) the skin's first file; null when
  // none or the named file is gone (a problem, said by problems())
  function wallpaper(s, doc) {
    var named = doc.backgrounds[s.key];
    if (named === NONE || (named === undefined && !s.backgrounds.length)) return null;
    return hasFile(s, named === undefined ? s.backgrounds[0].file : named);
  }

  var own = Object.prototype.hasOwnProperty;

  // every name `doc` holds that no loaded skin has: [{kind: skin | font | text | wallpaper | wallpaperSkin, …}]
  function problemsOf(doc) {
    var out = [];
    var key = doc.skin === AUTO ? (mq.matches ? "dark" : "light") : doc.skin;
    if (!find(key)) out.push({ kind: "skin", skin: key });
    if (doc.font !== null && !own.call(look.fonts, doc.font)) out.push({ kind: "font", name: doc.font });
    if (doc.text !== null && !own.call(look.texts, doc.text)) out.push({ kind: "text", name: doc.text });
    Object.keys(doc.backgrounds).forEach(function (k) {
      var file = doc.backgrounds[k];
      var s = find(k);
      if (!s) out.push({ kind: "wallpaperSkin", skin: k, file: file });
      else if (file !== NONE && !hasFile(s, file)) out.push({ kind: "wallpaper", skin: k, file: file });
    });
    return out;
  }

  // a problem as one line of the console / data-appearance-error (the banner words it in the page's language)
  function said(p) {
    if (p.kind === "skin") return "saved skin " + p.skin + " is no skin file any more";
    if (p.kind === "font") return "unknown font " + p.name;
    if (p.kind === "text") return "unknown text size " + p.name;
    if (p.kind === "wallpaperSkin")
      return "wallpaper " + p.file + " is saved for skin " + p.skin + ", no skin any more";
    return "wallpaper " + p.file + " of skin " + p.skin + " is no file of it any more";
  }

  // the font / text-size override on <html>: the named one, or none (the skin's own, or a name no set has)
  function override(root, prop, set, name) {
    if (name !== null && own.call(set, name)) root.style.setProperty(prop, set[name]);
    else root.style.removeProperty(prop);
  }

  function apply() {
    var doc = look.doc;
    var root = document.documentElement;
    // a closed set the server checks on every read and save: a name outside it is a broken page, never another density
    if (look.densities.indexOf(doc.density) < 0)
      throw new Error(
        "busyyaks: density " + JSON.stringify(doc.density) + " is not one of " + look.densities.join(", "),
      );
    root.setAttribute("data-density", doc.density);
    var problems = problemsOf(doc);
    var errors = problems.map(said);
    var key = doc.skin === AUTO ? (mq.matches ? "dark" : "light") : doc.skin;
    var shown = find(key) || find(SHOWN_ON_ERROR);
    root.setAttribute("data-skin", shown.base);
    root.setAttribute("data-skin-key", shown.key);
    root.setAttribute("data-skin-choice", doc.skin);
    root.style.colorScheme = shown.base;
    override(root, "--sans", look.fonts, doc.font);
    override(root, "--text-size", look.texts, doc.text);
    var w = { bg: wallpaper(shown, doc) };
    if (w.bg) {
      root.style.setProperty("--wallpaper", 'url("' + w.bg.url + '")');
      root.setAttribute("data-wallpaper", w.bg.file);
    } else {
      root.style.removeProperty("--wallpaper");
      root.removeAttribute("data-wallpaper");
    }
    if (errors.length) {
      console.error("busyyaks appearance (revision " + look.revision + "): " + errors.join("; "));
      root.setAttribute("data-appearance-error", errors.join("; "));
    } else root.removeAttribute("data-appearance-error");
    document.dispatchEvent(
      new CustomEvent("busyyaks:skin", {
        detail: {
          choice: doc.skin,
          skin: shown.key,
          revision: look.revision,
          doc: doc,
          errors: errors,
          problems: problems,
        },
      }),
    );
  }

  mq.addEventListener("change", function () {
    if (look.doc.skin === AUTO) apply();
  });

  // the per-browser choice of before card #752: gone (the deployment's Appearance decides)
  try {
    localStorage.removeItem("busyyaks.skin");
  } catch (e) {
    /* this browser keeps nothing */
  }

  window.busyyaksSkin = {
    choices: choicesOf(skins),
    skins: skins.slice(),
    label: function (c) {
      return c === AUTO ? "Auto" : find(c).label;
    },
    get: function () {
      return look.doc.skin;
    },
    // {revision, doc}: what the page shows now (the base a save sends)
    appearance: function () {
      return { revision: look.revision, doc: look.doc };
    },
    // every name of the shown Appearance no loaded skin has (see problemsOf)
    problems: function () {
      return problemsOf(look.doc);
    },
    // the skins of the moment (GET /api/settings/appearance: its skins and skins_css): a skin file added or removed
    // since the page loaded shows at once — the list, the switch's choices and the page's skin CSS replaced
    load: function (list, css) {
      if (typeof css !== "string") throw new Error("busyyaks: load(skins, css)");
      skins = checked(list);
      window.busyyaksSkin.choices = choicesOf(skins);
      window.busyyaksSkin.skins = skins.slice();
      var tag = document.getElementById("skins-css");
      if (!tag) throw new Error('busyyaks: the page has no <style id="skins-css"> (app/templates/*.html.erb)');
      tag.textContent = css;
      apply();
    },
    // show a revision the SPA saved (or read): the newer one wins, an older one is ignored
    show: function (revision, doc) {
      if (typeof revision !== "number" || !doc) throw new Error("busyyaks: show(revision, doc)");
      if (revision < look.revision) return;
      look = { revision: revision, doc: doc, fonts: look.fonts, texts: look.texts, densities: look.densities };
      apply();
    },
  };

  apply();
})();
