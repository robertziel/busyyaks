// What a finger's tap reaches is decided by the browser, not only by the box under it: Chromium takes a 20–32 px
// square around the touch and moves the tap onto the best "tap target" in it
// (third_party/blink/renderer/core/page/touch_adjustment.cc). A target is an element that is focusable, has a click
// listener — or whose style a :hover / :active rule can change. A rule that tests :hover or :active on EVERY element
// therefore makes every box a target: the innermost box under the finger wins over the control around it, so a near
// miss lands on a plain <div> (the tap does nothing) or on the neighbour, and a control's own touch box (touch.css)
// stops counting as soon as the control has an element inside.
// So a selector that tests :hover or :active names what it tests — a tag, a class, an id or an attribute — unless its
// rule is closed to every screen a finger can touch. What a tap reaches is measured in a browser with a change to the
// touch boxes; this file keeps the one cause that undoes them all out of the stylesheets.
import { readdirSync, readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";

const NO_FINGER = "@media not all and (any-pointer: coarse)";
const TESTS = /:(?:hover|active)\b/i; // a pseudo-class name is the same in any case

const here = (path: string) => new URL(path, import.meta.url);
// every source file of the SPA that is not a test (frontend/src, folders opened)
function sources(folder: string): string[] {
  return readdirSync(here(folder), { withFileTypes: true }).flatMap((entry) => {
    if (entry.isDirectory()) return sources(`${folder}${entry.name}/`);
    return /\.tsx?$/.test(entry.name) && !/\.test\.tsx?$/.test(entry.name) ? [folder + entry.name] : [];
  });
}
// the stylesheets a page loads: every one a source file imports — the SPA's own and the engine's by their path, a
// package's (the terminal's) from frontend/node_modules — and the shell's app.css. Every .css of the two style
// folders is read too, imported yet or not.
const IMPORT = /^import "([^"]+\.css)";/gm;
const imported = sources("../").flatMap((file) =>
  [...readFileSync(here(file), "utf8").matchAll(IMPORT)].map(
    (m) => (m[1]!.startsWith(".") ? new URL(m[1]!, here(file)) : here(`../../node_modules/${m[1]!}`)).href,
  ),
);
const listed = ["../styles/", "../vendor/agents_kanban/styles/"].flatMap((d) =>
  readdirSync(here(d))
    .filter((f) => f.endsWith(".css"))
    .map((f) => here(d + f).href),
);
const sheets = [...new Set([...listed, ...imported, here("../../../public/static/app.css").href])];
// a sheet by its path in the checkout
const name = (href: string) => href.replace(/^.*\/(?=(?:frontend|public)\/)/, "");
const read = (href: string) => readFileSync(new URL(href), "utf8").replace(/\/\*[\s\S]*?\*\//g, "");

// text cut at its top level: never inside ( ) or [ ]
function cut(text: string, at: string): string[] {
  const out: string[] = [];
  let depth = 0;
  let piece = "";
  for (const ch of text) {
    if (ch === "(" || ch === "[") depth++;
    if (ch === ")" || ch === "]") depth--;
    if (depth === 0 && at.includes(ch)) {
      if (piece.trim()) out.push(piece.trim());
      piece = "";
    } else piece += ch;
  }
  if (piece.trim()) out.push(piece.trim());
  return out;
}
const alternatives = (list: string) => cut(list, ",");
const compounds = (complex: string) => cut(complex, " \n\t>+~");

// a compound taken apart: its functional pseudo-classes (:is(…), :not(…), …) and what stands beside them
function parts(compound: string): { fns: { name: string; args: string }[]; rest: string } {
  const fns: { name: string; args: string }[] = [];
  let rest = "";
  for (let i = 0; i < compound.length;) {
    const fn = /^::?([\w-]+)\(/.exec(compound.slice(i));
    if (!fn) {
      rest += compound[i++];
      continue;
    }
    let depth = 1;
    let end = i + fn[0].length;
    for (; depth > 0 && end < compound.length; end++) {
      if (compound[end] === "(") depth++;
      if (compound[end] === ")") depth--;
    }
    fns.push({ name: fn[1]!, args: compound.slice(i + fn[0].length, end - 1) });
    i = end;
  }
  return { fns, rest };
}

// a compound names what it matches: a tag, a class, an id or an attribute of its own (:root is one element), or an
// :is() / :where() whose every alternative ends in a compound that does
function names(compound: string): boolean {
  const { fns, rest } = parts(compound);
  const own = rest
    .replace(/:root\b/g, "html")
    .replace(/::?[\w-]+/g, "")
    .replace(/[*&]/g, "");
  if (/[\w#.[]/.test(own)) return true;
  return fns.some(
    (f) => (f.name === "is" || f.name === "where") && alternatives(f.args).every((a) => names(compounds(a).at(-1)!)),
  );
}

// the compounds of a selector that test :hover or :active on whatever element comes, at any depth of :is() / :where()
// / :not() / :has(). `named`: the element is already named by the compound this selector is an argument of.
function everyElementTests(complex: string, named = false): string[] {
  const all = compounds(complex);
  return all.flatMap((compound, i) => {
    const { fns, rest } = parts(compound);
    const here = (named && i === all.length - 1) || names(compound);
    const inner = fns.flatMap((f) =>
      alternatives(f.args).flatMap((a) => everyElementTests(a, here && f.name !== "has")),
    );
    return TESTS.test(rest) && !here ? [compound, ...inner] : inner;
  });
}

// every style rule of a stylesheet with the @rules around it
function styleRules(sheet: string): { selector: string; at: string[] }[] {
  const out: { selector: string; at: string[] }[] = [];
  const open: string[] = [];
  let head = "";
  for (const ch of sheet) {
    if (ch === "{") {
      const h = head.trim().replace(/\s+/g, " ");
      if (!h.startsWith("@")) out.push({ selector: h, at: open.filter((o) => o.startsWith("@")) });
      open.push(h);
      head = "";
    } else if (ch === "}") {
      open.pop();
      head = "";
    } else if (ch === ";") head = "";
    else head += ch;
  }
  if (open.length) throw new Error("a block left open");
  return out;
}

describe("the reader of selectors", () => {
  it("finds a :hover / :active test on every element, at any depth", () => {
    const found = (selector: string) => alternatives(selector).flatMap((a) => everyElementTests(a));
    expect(found(":hover")).toEqual([":hover"]);
    expect(found("*:active")).toEqual(["*:active"]);
    expect(found(":not(:root):hover")).toEqual([":not(:root):hover"]);
    expect(found(":where(:not(:root):hover, :not(:root):focus-within)")).toEqual([":not(:root):hover"]);
    expect(found(".card :hover")).toEqual([":hover"]);
    expect(found("tr:has(:hover) td")).toEqual([":hover"]);
    expect(found("a:is(:hover b, :focus)")).toEqual([":hover"]);
    expect(found("*:HOVER, :not(:root):Active")).toEqual(["*:HOVER", ":not(:root):Active"]);
  });
  it("lets a test pass that names its element", () => {
    const found = (selector: string) => alternatives(selector).flatMap((a) => everyElementTests(a));
    for (const selector of [
      "a:hover",
      ".btn:hover:not(:disabled)",
      "[data-open]:active",
      ":root:hover",
      "a:is(:hover, :focus-visible)",
      ".md :is(h2, h3):hover .anchor",
      "table.tree tr:hover .ak-launch .btn.primary:not(:disabled), .x:active > *",
      "tr:has(a:hover)",
    ])
      expect(found(selector), selector).toEqual([]);
  });
});

describe("tap targets", () => {
  it("reads every stylesheet the pages load", () => {
    expect(sheets.length).toBeGreaterThan(20);
    const names = sheets.map(name);
    expect(names).toContain("frontend/src/vendor/agents_kanban/styles/kanban.css");
    expect(names).toContain("frontend/node_modules/@xterm/xterm/css/xterm.css"); // a package's sheet is a page's too
    expect(names).toContain("public/static/app.css");
    // every stylesheet a source file's code names (its comments apart) is an import the reader follows: not a lazy
    // import(), not a URL
    const code = (text: string) => text.replace(/\/\*[\s\S]*?\*\//g, "").replace(/^\s*\/\/.*$/gm, "");
    const mentions = sources("../").flatMap((f) => code(readFileSync(here(f), "utf8")).match(/\.css["'`]/g) ?? []);
    expect(imported).toHaveLength(mentions.length);
    expect(imported.length).toBeGreaterThan(30);
    // and no sheet pulls in another one this reader would not open
    expect(sheets.filter((s) => /@import\b/.test(read(s))).map(name)).toEqual([]);
    const tests = sheets.flatMap((s) => styleRules(read(s))).filter((r) => TESTS.test(r.selector));
    expect(tests.length).toBeGreaterThan(100);
  });
  it("no stylesheet tests :hover or :active on every element where a finger can touch the screen", () => {
    const open: string[] = [];
    const closed: string[] = [];
    for (const s of sheets)
      for (const rule of styleRules(read(s))) {
        const hits = alternatives(rule.selector).flatMap((a) => everyElementTests(a));
        for (const hit of hits)
          (rule.at.includes(NO_FINGER) ? closed : open).push(`${name(s)}: ${rule.selector} → ${hit}`);
      }
    expect(open).toEqual([]);
    // and the reader sees the closed ones: the scrollbars' stronger thumb under the pointer (app.css) is such a rule
    expect(closed).toContain("public/static/app.css: :where(:not(:root):hover) → :not(:root):hover");
  });
});
