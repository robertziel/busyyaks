// Settings → Agent rules (GET /api/settings/agent-rules): busyyaks's OWN skills layers — every global markdown a
// session busyyaks launches gets — one card per file, grouped by who gets it, and the names / purposes of the agent
// types both this page and a project's Settings tab show. The server (bin/launcher's skills_layers = the launch's own
// selection; the writer's SkillFiles = the launch's own checks) is the source and the validator: the checks here only
// turn Save off with a reason before a round trip. Pure: tested by agentRules.test.ts.
import { t } from "../i18n/settings";
import { locale } from "../vendor/agents_kanban";
import { getJSON, set } from "./store";

// an agent type as the agent settings define it; start / on_demand / start_bytes / budget come with the layers view
export type AgentTypeInfo = {
  key: string;
  label: string;
  under: string | null;
  takes: string[];
  standalone: boolean;
  start?: string[]; // the files its entry skill holds, in launch order
  on_demand?: string[]; // the on-demand skills it may load
  start_bytes?: number; // what busyyaks's layers put into its entry skill now
  budget?: number; // what its project's agents/<type>.md may still hold
};
export type Source = "busyyaks" | "deployment" | "project";
export type Kind = "core" | "core_ref" | "agent" | "skill" | "skill_ref";
export type GitState = "committed" | "modified" | "added" | "ignored" | "untracked" | "deleted";
export type GlobalFile = {
  path: string; // relative to the busyyaks checkout
  source: Source;
  kind: Kind;
  load: "start" | "on_demand";
  skill: string | null;
  description: string | null;
  dispatch?: string | null; // an on-demand skill's SKILL.md frontmatter `dispatch`: who dispatches it, when (one line)
  replaced_by?: Source | null; // a later layer's file stands in for it (the override rule): it is in no launch
  type: string | null; // an agents/<type>.md's type
  exists: boolean; // false = no file yet (an empty card: Save makes it)
  bytes: number;
  sha: string | null;
  eol: "lf" | "crlf";
  body: string | null; // LF line ends; null = not UTF-8 (error says so)
  html: string | null; // rendered by the server (Busyyaks::Markdown), frontmatter left out
  git?: GitState;
  error: string | null;
};
export type Limits = { max_bytes: number; max_start_bytes: number; project: string; local_dir: string | null };
export type AgentRulesData = {
  checkout: { host: string; mount: string | null; error: string | null };
  limits: Limits;
  agent_types: AgentTypeInfo[];
  files: GlobalFile[];
  git_error: string | null;
};

export const RULES_PATH = "/api/settings/agent-rules";
export const PAGE = "/settings/agent-rules";

// --- naming -------------------------------------------------------------------------------------------------------

// the types that run under `t` (it is their lead)
export const underIt = (t: AgentTypeInfo, all: AgentTypeInfo[]): AgentTypeInfo[] =>
  all.filter((o) => o.under === t.key);
export const isLead = (t: AgentTypeInfo, all: AgentTypeInfo[]): boolean =>
  underIt(t, all).length > 0 || t.takes.length > 0;

// What a type IS, from its config (never from its key): the lead (others run under it, or it adopts cards), one
// under a lead, or a plain standalone session. The title is the type's label — the agent settings' name for it.
export type Role = "lead" | "under" | "standalone" | "other";
export function role(t: AgentTypeInfo, all: AgentTypeInfo[]): Role {
  if (t.standalone) return "standalone";
  if (t.under) return "under";
  return isLead(t, all) ? "lead" : "other";
}

export const typeTitle = (t: AgentTypeInfo): string => t.label;

export function typeByKey(all: AgentTypeInfo[], key: string | null | undefined): AgentTypeInfo | undefined {
  return all.find((t) => t.key === key);
}

// one line: what a session of the type does on the board, derived from under / takes / standalone
export function purpose(ty: AgentTypeInfo, all: AgentTypeInfo[]): string {
  const columns = ty.takes.join(" · ");
  switch (role(ty, all)) {
    case "lead": {
      const team = underIt(ty, all).map((o) => o.label);
      const takes = ty.takes.length ? t("rules.adoptsEvery", { columns }) : t("rules.adoptsNone");
      return team.length
        ? t("rules.purposeLeadTeam", { takes, team: team.join(", ") })
        : t("rules.purposeLead", { takes });
    }
    case "under": {
      const lead = typeByKey(all, ty.under);
      return t("rules.purposeUnder", {
        lead: lead?.label ?? ty.under ?? "",
        takes: ty.takes.length ? t("rules.adopts", { columns }) : t("rules.adoptsNoneOwn"),
      });
    }
    case "standalone":
      return t("rules.purposeStandalone");
    case "other":
      return ty.takes.length ? t("rules.adopts", { columns }) : t("rules.adoptsNone");
  }
}

// read when shown (getters: the locale is set at boot, after this module loads)
export const SOURCE_LABEL: Record<Source, string> = {
  busyyaks: "busyyaks",
  get deployment() {
    return t("rules.sourceDeployment");
  },
  get project() {
    return t("rules.sourceProject");
  },
};

// what a file is, in words
export function what(f: GlobalFile, all: AgentTypeInfo[]): string {
  switch (f.kind) {
    case "core":
      return t("rules.whatCore");
    case "core_ref":
      return t("rules.whatCoreRef");
    case "agent": {
      const ty = typeByKey(all, f.type);
      return t("rules.whatAgent", { type: ty ? typeTitle(ty) : (f.type ?? "") });
    }
    case "skill":
      return t("rules.whatSkill", { skill: f.skill ?? "" });
    case "skill_ref":
      return t("rules.whatSkillRef", { skill: f.skill ?? "" });
  }
}

// who gets it: every session · the types whose entry skill holds it · on demand (types that may load it)
export function whoGets(f: GlobalFile, all: AgentTypeInfo[]): string {
  if (f.replaced_by) return t("rules.replacedBy", { source: SOURCE_LABEL[f.replaced_by] });
  if (f.dispatch) return t("rules.dispatchedBy", { dispatch: f.dispatch });
  if (f.load === "on_demand") {
    const may = all.filter((o) => o.on_demand?.includes(f.skill ?? ""));
    return may.length === all.length ? t("rules.onDemandAny") : t("rules.onDemandSome");
  }
  if (!f.exists) {
    const ty = typeByKey(all, f.type);
    return t("rules.noFileYet", { type: ty ? typeTitle(ty) : (f.type ?? "") });
  }
  const at = all.filter((o) => o.start?.includes(f.path));
  if (at.length === all.length && all.length > 1) return t("rules.everySession");
  return t("rules.everyTypeSession", { types: at.map(typeTitle).join(", ") });
}

// where a file is edited, said on its card: here (the writer writes the checkout) and in git (it is tracked there)
export function editedWhere(f: GlobalFile): string {
  const repo = f.source === "deployment" ? t("rules.repoDeployment") : t("rules.repoBusyyaks");
  return t("rules.editedWhere", { repo, path: f.path });
}

// --- groups: one card per file, grouped by who gets it ------------------------------------------------------------

export type Group = { key: string; title: string; note: string; files: GlobalFile[] };
export function groups(data: AgentRulesData): Group[] {
  const own = data.files.filter((f) => f.source === "busyyaks");
  const order = (f: GlobalFile) => data.agent_types.findIndex((t) => t.key === f.type);
  const agentFiles = (fs: GlobalFile[]) => fs.filter((f) => f.kind === "agent").sort((a, b) => order(a) - order(b));
  const out: Group[] = [
    {
      key: "every",
      title: t("rules.groupEvery"),
      note: t("rules.groupEveryNote"),
      files: own.filter((f) => f.kind === "core" || f.kind === "core_ref"),
    },
    {
      key: "types",
      title: t("rules.groupTypes"),
      note: t("rules.groupTypesNote"),
      files: agentFiles(own),
    },
    {
      key: "on_demand",
      title: t("rules.groupOnDemand"),
      note: t("rules.groupOnDemandNote"),
      files: own.filter((f) => f.kind === "skill" || f.kind === "skill_ref"),
    },
  ];
  const dep = data.files.filter((f) => f.source === "deployment");
  if (data.limits.local_dir)
    out.push({
      key: "deployment",
      title: t("rules.groupDeployment"),
      note: t("rules.groupDeploymentNote", { dir: data.limits.local_dir }),
      files: [...agentFiles(dep), ...dep.filter((f) => f.kind !== "agent")],
    });
  return out.filter((g) => g.files.length > 0);
}

// a card's DOM id (the project tab links to it)
export const anchor = (path: string): string => `rule-${path.replace(/[^A-Za-z0-9]+/g, "-")}`;

// --- the launch budget: ONE number per card, its breakdown in the tooltip -----------------------------------------

export const bytes = (text: string): number => new TextEncoder().encode(text).length;
// a SKILL.md's frontmatter does not count toward the entry skill (Skills reads core's body without it)
// FRONT = the server's /\A---\r?\n(.*?)^---\r?\n/m: from the very start of the text only (no `m` flag here: ^ = the
// start), the closing --- at the start of a line
export const FRONT = /^---\r?\n(?:[\s\S]*?\n)?---\r?\n/;
export const stripFront = (text: string): string => text.replace(FRONT, "");
const counted = (f: GlobalFile, text: string) => (f.kind === "core" ? bytes(stripFront(text)) : bytes(text));

export type Budget = { max: number; tip: string };
// What the file may hold so every launch still starts: an entry-skill file (core, agents/<type>.md) is bounded by
// max_start_bytes less what else that launch's entry skill holds (the tightest type), and by max_bytes; an on-demand
// skill's file by max_bytes less its skill's other files (Skills: one skill dir's size).
export function budget(f: GlobalFile, data: AgentRulesData): Budget {
  const { max_bytes: maxB, max_start_bytes: maxS } = data.limits;
  const fmt = (n: number) => n.toLocaleString(locale());
  if (f.load === "on_demand") {
    const others = data.files
      .filter((o) => o.skill === f.skill && o.source === f.source && o.path !== f.path)
      .reduce((n, o) => n + o.bytes, 0);
    const room = Math.max(0, maxB - others);
    return {
      max: room,
      tip: t("rules.tipSkill", { max: fmt(maxB), skill: f.skill ?? "", others: fmt(others) }),
    };
  }
  if (f.kind === "core_ref") return { max: maxB, tip: t("rules.tipCoreRef", { max: fmt(maxB) }) };
  const mine = f.body !== null ? counted(f, f.body) : 0;
  const types = data.agent_types.filter((o) => (f.exists ? o.start?.includes(f.path) : o.key === f.type));
  let tightest: { room: number; ty: AgentTypeInfo | null } = { room: maxB, ty: null };
  for (const ty of types) {
    const room = maxS - ((ty.start_bytes ?? 0) - mine);
    if (room < tightest.room) tightest = { room, ty };
  }
  const ty = tightest.ty;
  const tip = ty
    ? t("rules.tipStart", { max: fmt(maxS), type: typeTitle(ty), rest: fmt((ty.start_bytes ?? 0) - mine) })
    : t("rules.tipMax", { max: fmt(maxB) });
  return { max: Math.max(0, tightest.room), tip };
}

// --- the form -----------------------------------------------------------------------------------------------------

export type Draft = Record<string, string>; // path → text
export type Change = { base: string | null; body: string | null }; // body null = remove (an agents file only)

export const toDraft = (data: AgentRulesData): Draft =>
  Object.fromEntries(data.files.filter((f) => f.body !== null).map((f) => [f.path, f.body ?? ""]));

const same = (text: string, f: GlobalFile) => (f.exists ? text === f.body : text.trim() === "");
export const changedPaths = (draft: Draft, data: AgentRulesData): string[] =>
  data.files.filter((f) => f.body !== null && !same(draft[f.path] ?? "", f)).map((f) => f.path);

export function changes(draft: Draft, data: AgentRulesData): Record<string, Change> {
  const out: Record<string, Change> = {};
  for (const p of changedPaths(draft, data)) {
    const f = data.files.find((x) => x.path === p)!;
    const text = draft[p] ?? "";
    out[p] = { base: f.sha, body: text.trim() === "" ? null : text };
  }
  return out;
}

// Skills::SHELL_INLINE: the first line holding !`, or null
export function shellLine(text: string): number | null {
  const i = text.split("\n").findIndex((l) => l.includes("!`"));
  return i < 0 ? null : i + 1;
}

// one card's refusal (null = fine)
export function fieldRefusal(f: GlobalFile, text: string, data: AgentRulesData): string | null {
  if (text.trim() === "") return f.kind === "agent" ? null : t("rules.blank");
  if ((f.kind === "core" || f.kind === "skill") && !FRONT.test(text)) return t("rules.frontmatter");
  const max = budget(f, data).max;
  const n = f.kind === "core" ? bytes(stripFront(text)) : bytes(text);
  if (n > max) return t("rules.overBudget", { n: n.toLocaleString(locale()), max: max.toLocaleString(locale()) });
  const line = shellLine(text);
  if (line !== null) return t("rules.shellLine", { line });
  return null;
}

export function saveRefusal(draft: Draft, data: AgentRulesData): string | null {
  if (!data.checkout.mount)
    return t("rules.notWritable", { error: data.checkout.error ?? t("rules.writerNoCheckout") });
  const changed = changedPaths(draft, data);
  for (const p of changed) {
    const f = data.files.find((x) => x.path === p)!;
    const why = fieldRefusal(f, draft[p] ?? "", data);
    if (why) return `${p}: ${why}`;
  }
  return changed.length ? null : t("rules.nothingChanged");
}

// --- git: the files are tracked in the busyyaks repo; a save never commits -----------------------------------------

const UNCOMMITTED: GitState[] = ["modified", "added", "deleted", "untracked"];
// the line after a save (or whenever the checkout has them): which global files are not committed, and what that blocks
export function uncommitted(data: AgentRulesData): { paths: string[]; text: string } | null {
  const paths = data.files.filter((f) => f.git && UNCOMMITTED.includes(f.git)).map((f) => f.path);
  if (!paths.length) return null;
  return { paths, text: t("rules.uncommitted") };
}

export function gitTag(state: GitState | undefined, changed: boolean): { tone: "muted" | "warn"; text: string } | null {
  switch (state) {
    case "committed":
      return changed
        ? { tone: "warn", text: t("rules.gitSaveLeaves") }
        : { tone: "muted", text: t("rules.gitCommitted") };
    case "modified":
      return { tone: "warn", text: t("rules.gitModified") };
    case "added":
      return { tone: "warn", text: t("rules.gitAdded") };
    case "untracked":
      return { tone: "warn", text: t("rules.gitUntracked") };
    case "ignored":
      return { tone: "warn", text: t("rules.gitIgnored") };
    case "deleted":
      return { tone: "warn", text: t("rules.gitDeleted") };
    case undefined:
      return null;
  }
}

// --- which cards are open: remembered per viewer ------------------------------------------------------------------

export const OPEN_KEY = "busyyaks.agent-rules-open";
export const openSet = (): string[] => getJSON<string[]>(OPEN_KEY, []);
export function toggleOpen(id: string, open: string[]): string[] {
  const next = open.includes(id) ? open.filter((x) => x !== id) : [...open, id];
  set(OPEN_KEY, JSON.stringify(next));
  return next;
}
