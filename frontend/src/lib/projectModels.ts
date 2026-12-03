// The project Settings tab's Models: which model each agent type and subagent runs on this board, per
// harness (launcher) — the global value (Settings → Agents & launchers) or this project's override. GET / POST
// /api/projects/<slug>/models {base, doc}; the server is the only validator (its refusal is shown verbatim). Pure:
// tested by projectModels.test.ts.

export type Level = "types" | "subagents";
export type ModelMap = Record<string, Record<string, string | null>>; // key → harness → id (null = none set)
export type Overrides = Record<Level, Record<string, Record<string, string>>>;
export type Revision = { id: number; author: string; at: number };
export type ProjectModelsData = {
  project: string;
  revision: Revision | null; // null = no override saved yet
  overrides: Overrides;
  global: Record<Level, ModelMap>;
  harnesses: Record<string, string[]>; // launcher → the ids its harness runs
  types: { key: string; label: string; launchers: string[] }[];
  subagents: string[];
  history: Revision[];
};

export const modelsPath = (slug: string) => `/api/projects/${slug}/models`;

export type Row = { level: Level; key: string; label: string; harnesses: string[] };

// one row per agent type (over the launchers it runs) and per subagent (over every launcher)
export function rows(d: ProjectModelsData): Row[] {
  const all = Object.keys(d.harnesses);
  return [
    ...d.types.map((t): Row => ({ level: "types", key: t.key, label: t.label, harnesses: t.launchers })),
    ...d.subagents.map((s): Row => ({ level: "subagents", key: s, label: s, harnesses: all })),
  ];
}

export type Cell = { global: string | null; override: string | null; effective: string | null };

export function cell(d: ProjectModelsData, form: Overrides, r: Row, h: string): Cell {
  const global = d.global[r.level][r.key]?.[h] ?? null;
  const override = form[r.level][r.key]?.[h] ?? null;
  return { global, override, effective: override ?? global };
}

// the form with one override set (an id) or cleared (null); a key left with no override is dropped
export function setCell(form: Overrides, r: Row, h: string, v: string | null): Overrides {
  const per = Object.fromEntries(Object.entries(form[r.level][r.key] ?? {}).filter(([k]) => k !== h));
  if (v !== null) per[h] = v;
  const level = Object.fromEntries(Object.entries(form[r.level]).filter(([k]) => k !== r.key));
  if (Object.keys(per).length) level[r.key] = per;
  return { ...form, [r.level]: level };
}

// the select's choices: the harness's ids, plus a current override it no longer lists (shown, the save refuses it)
export function choices(d: ProjectModelsData, h: string, c: Cell): string[] {
  const ids = d.harnesses[h] ?? [];
  return c.override && !ids.includes(c.override) ? [...ids, c.override] : ids;
}

export const overridden = (form: Overrides) =>
  (["types", "subagents"] as Level[]).reduce(
    (n, l) => n + Object.values(form[l]).reduce((m, per) => m + Object.keys(per).length, 0),
    0,
  );

// key order does not matter: two forms are the same when every override is
const canon = (form: Overrides) =>
  JSON.stringify(
    (["types", "subagents"] as Level[]).map((l) =>
      Object.entries(form[l])
        .map(([k, per]) => [k, Object.entries(per).sort()] as const)
        .sort(([a], [b]) => (a < b ? -1 : 1)),
    ),
  );
export const sameOverrides = (a: Overrides, b: Overrides) => canon(a) === canon(b);
