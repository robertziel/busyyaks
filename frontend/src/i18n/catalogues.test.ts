import { expect, test } from "vitest";
import { readdirSync, readFileSync, statSync } from "node:fs";
import { join } from "node:path";
import { catalogueProblems } from "../vendor/agents_kanban";
import { untranslated } from "../vendor/agents_kanban/lib/i18nScan";
import { catalogues as hello } from "./hello";
import { catalogues as project } from "./project";
import { catalogues as settings } from "./settings";
import { catalogues as shell } from "./shell";
import { catalogues as today } from "./today";

// every locale has every English key, no other, none empty, the same placeholders, its own plural forms
test("busyyaks's catalogues are complete in every locale", () => {
  expect([
    ...catalogueProblems("shell", shell),
    ...catalogueProblems("today", today),
    ...catalogueProblems("project", project),
    ...catalogueProblems("settings", settings),
    ...catalogueProblems("hello", hello),
  ]).toEqual([]);
});

// every word a page shows comes from a catalogue (the vendored engine checks its own components)
test("no component writes its own words", () => {
  const root = join(import.meta.dirname, "..");
  const found: string[] = [];
  const walk = (dir: string) => {
    for (const f of readdirSync(join(root, dir))) {
      const rel = join(dir, f);
      if (statSync(join(root, rel)).isDirectory()) {
        if (f !== "vendor" && f !== "i18n") walk(rel);
      } else if (f.endsWith(".tsx") && !f.includes(".test."))
        found.push(...untranslated(rel, readFileSync(join(root, rel), "utf8")));
    }
  };
  walk(".");
  expect(found).toEqual([]);
});
