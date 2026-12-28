// Settings → Agents & launchers: the agent settings revision (GET /api/settings/agents) as an editable
// draft and back. The server (the engine + the host allowlist) is the only validator: what it refuses is shown
// verbatim; this only shapes the form. Pure: tested by agentSettings.test.ts.

import { t as tr } from "../i18n/settings";

// kind = the CLI family the command is (the engine's Launch::KINDS): how the model, the prompt and the session reach it
export type Launcher = {
  key: string;
  label: string;
  kind: string;
  command: string;
  args: string[];
  via_shell: boolean;
  // the model ids its harness runs (busyyaks's key): every model a type or subagent names for it is one
  models: string[];
};
// a subagent's "the session's own model" (claude_code launchers only; never a model id, which refuses "@")
export const SESSION = "@session";

// a subagent role a session dispatches (qa, reviewer, …) and its model on every launcher (harness)
export type Subagent = { key: string; model: Record<string, string | null> };
export type Model = string | null | Record<string, string | null>;
export type AgentType = {
  key: string;
  label: string;
  launchers: string[];
  model: Model;
  prompt: string | null;
  agent_name: string;
  session_name: string;
  takes: string[];
  max: number | null;
  max_per_project: number | null;
  // the most OPEN cards one session of the type owns (a worker: 1); absent = no cap; never on a lead type
  max_cards?: number | null;
  // lead-first boards: the lead type a session of this type runs under (only while it runs, on its launcher)
  under?: string | null;
  // a plain session that runs with no lead (only a type with no prompt that takes nothing; card 463)
  standalone?: boolean;
  // false = the Launch bar never offers it: only its lead's kanban_spawn starts one (absent = offered)
  launchable?: boolean;
  // the Launch bar button's text ("Launch team lead"); absent / null = the label
  launch_label?: string | null;
  // true = a board runs it only when its repo's .busyyaks/agents.yml `use`s it (needs under + launchable false)
  opt_in?: boolean;
  // the faces' colour, a name of AgentSettingsData.colors (absent = the theme's, else a hue from the key)
  color?: string;
  // one line the agent tile shows (busyyaks's key, never the engine's; absent = none)
  description?: string;
};
// config/agent_presets.yml — an agent type without launchers (the lead's are filled in) + its description
export type Preset = Omit<AgentType, "launchers" | "description"> & { description: string };
// one host-allowlisted invocation: a launcher must equal one of them (its key and label are the dashboard's)
export type Invocation = { kind: string; command: string; args: string[]; via_shell: boolean };
export type AgentDoc = { launchers: Launcher[]; agent_types: AgentType[]; subagents: Subagent[] };
export type Revision = { id: number; author: string; at: number };
export type PreviewRow = { type: string; launcher: string; model: string | null; argv: string[] };
export type AgentSettingsData = {
  revision: Revision;
  doc: AgentDoc;
  commands: Invocation[]; // the host allowlist (config/busyyaks.yml launch.commands): what a launcher may be
  history: Revision[];
  preview: PreviewRow[];
  error: string | null; // why the CURRENT revision does not run, or null
  presets: Preset[]; // the "Add from preset" list
  colors: Record<string, string>; // colour name → CSS value (skin tokens): what a type's `color` may be
  face_theme: Record<string, string>; // type key → CSS value the host config's theme gives a type with no colour
};

// the engine's FIXED column types (agents_kanban ColumnTypes): what `takes` names
export const COLUMN_TYPES = ["parked", "queued", "working", "review", "gate", "done", "cancelled"] as const;

// In the form a type's model is always one field per launcher it runs ("" = none chosen: the save is refused naming it).
export type TypeDraft = Omit<
  AgentType,
  | "model"
  | "prompt"
  | "under"
  | "standalone"
  | "launchable"
  | "launch_label"
  | "max_cards"
  | "opt_in"
  | "color"
  | "description"
> & {
  maxCards: number | null; // null = no cap (the key is left out of the save)
  color: string; // "" = none of its own
  description: string; // "" = none
  optIn: boolean; // kept through the form: a save never puts an opt-in type on every board
  standalone: boolean; // kept through the form: a save never drops it (plain would then be a type under no lead)
  launchable: boolean; // kept through the form: a save never puts a spawn-only type back on the Launch bar
  launchLabel: string; // "" = the button says the label
  models: Record<string, string>;
  hasPrompt: boolean;
  prompt: string;
  under: string; // "" = runs on its own
};
// a subagent in the form — its model per launcher key ("" = none chosen)
export type SubagentDraft = { key: string; models: Record<string, string> };
export type Draft = { launchers: Launcher[]; types: TypeDraft[]; subagents: SubagentDraft[] };

const modelOf = (m: Model, launcher: string): string => {
  if (m === null) return "";
  if (typeof m === "string") return m;
  return m[launcher] ?? "";
};

export function toDraft(doc: AgentDoc): Draft {
  return {
    launchers: doc.launchers.map((l) => ({ ...l, args: [...l.args], models: [...(l.models ?? [])] })),
    subagents: (doc.subagents ?? []).map((s) => ({
      key: s.key,
      models: Object.fromEntries(doc.launchers.map((l) => [l.key, s.model[l.key] ?? ""])),
    })),
    types: doc.agent_types.map((t) => ({
      key: t.key,
      label: t.label,
      launchers: [...t.launchers],
      models: Object.fromEntries(t.launchers.map((l) => [l, modelOf(t.model, l)])),
      hasPrompt: t.prompt !== null,
      prompt: t.prompt ?? "",
      agent_name: t.agent_name,
      session_name: t.session_name,
      takes: [...t.takes],
      max: t.max,
      max_per_project: t.max_per_project,
      maxCards: t.max_cards ?? null,
      under: t.under ?? "",
      standalone: t.standalone === true,
      launchable: t.launchable !== false,
      launchLabel: t.launch_label ?? "",
      optIn: t.opt_in === true,
      color: t.color ?? "",
      description: t.description ?? "",
    })),
  };
}

// a map naming exactly the type's launchers (the engine's rule); "" → null — the harness's own pick for a type
// on a harness that picks its own (the engine passes no model flag); refused at the save for roles and opencode
function modelFrom(t: TypeDraft): Model {
  return Object.fromEntries(t.launchers.map((l) => [l, (t.models[l] ?? "").trim() || null]));
}

// a launcher's models field: the ids as typed, split at commas (kept as typed until the save trims them)
export const modelsOf = (text: string): string[] => text.split(",").map((s) => s.trimStart());
export const modelsText = (ids: string[]): string => ids.join(", ");

export function fromDraft(d: Draft): AgentDoc {
  return {
    launchers: d.launchers.map((l) => ({
      key: l.key.trim(),
      label: l.label.trim(),
      kind: l.kind,
      command: l.command.trim(),
      args: [...l.args],
      via_shell: l.via_shell,
      models: l.models.map((m) => m.trim()).filter((m) => m !== ""),
    })),
    subagents: d.subagents.map((s) => ({
      key: s.key.trim(),
      model: Object.fromEntries(d.launchers.map((l) => [l.key.trim(), (s.models[l.key] ?? "").trim() || null])),
    })),
    agent_types: d.types.map((t) => {
      const out: AgentType = {
        key: t.key.trim(),
        label: t.label.trim(),
        launchers: [...t.launchers],
        model: modelFrom(t),
        prompt: t.hasPrompt ? t.prompt : null,
        agent_name: t.agent_name,
        session_name: t.session_name,
        takes: [...t.takes],
        max: t.max,
        max_per_project: t.max_per_project,
      };
      if (t.maxCards !== null && !isLeadType(d.types, t.key)) out.max_cards = t.maxCards; // a lead owns many by design
      if (t.under) out.under = t.under;
      if (t.standalone) out.standalone = true;
      if (!t.launchable) out.launchable = false;
      if (t.launchLabel.trim()) out.launch_label = t.launchLabel.trim();
      if (t.optIn) out.opt_in = true;
      if (t.color) out.color = t.color;
      if (t.description.trim()) out.description = t.description.trim();
      return out;
    }),
  };
}

// a lead type = one another type of the draft runs `under`; the engine refuses max_cards on it (it owns many
// cards by design, routing them)
export const isLeadType = (types: Pick<TypeDraft, "key" | "under">[], key: string): boolean =>
  types.some((x) => x.under === key);

// Toggle a launcher on a type: its model field follows (a launcher the type no longer runs keeps no model).
export function toggleLauncher(t: TypeDraft, key: string, on: boolean): TypeDraft {
  const launchers = on ? [...t.launchers.filter((k) => k !== key), key] : t.launchers.filter((k) => k !== key);
  const models = Object.fromEntries(launchers.map((l) => [l, t.models[l] ?? ""]));
  return { ...t, launchers, models };
}

// Renaming a launcher key renames it in every type that runs it (its model too).
export function renameLauncher(d: Draft, i: number, key: string): Draft {
  const old = d.launchers[i]!.key;
  const launchers = d.launchers.map((l, j) => (j === i ? { ...l, key } : l));
  const types = d.types.map((t) => {
    if (!t.launchers.includes(old)) return t;
    const ls = t.launchers.map((k) => (k === old ? key : k));
    const models = Object.fromEntries(ls.map((l) => [l, l === key ? (t.models[old] ?? "") : (t.models[l] ?? "")]));
    return { ...t, launchers: ls, models };
  });
  const subagents = d.subagents.map((s) => {
    const { [old]: was = "", ...rest } = s.models;
    return { ...s, models: { ...rest, [key]: was } };
  });
  return { launchers, types, subagents };
}

// Removing a launcher drops it from every type.
export function removeLauncher(d: Draft, i: number): Draft {
  const key = d.launchers[i]!.key;
  return {
    launchers: d.launchers.filter((_, j) => j !== i),
    types: d.types.map((t) => (t.launchers.includes(key) ? toggleLauncher(t, key, false) : t)),
    subagents: d.subagents.map((s) => ({
      ...s,
      models: Object.fromEntries(Object.entries(s.models).filter(([k]) => k !== key)),
    })),
  };
}

// a new subagent role (its key typed in, a model per launcher picked) and one taken out
export const newSubagent = (launchers: Launcher[]): SubagentDraft => ({
  key: "",
  models: Object.fromEntries(launchers.map((l) => [l.key, ""])),
});

// the model choices of one launcher: the ids its harness runs, plus the current value when the list lacks it (shown
// so the form never hides what the revision says — the save refuses it, naming the pair)
export function modelChoices(launchers: Launcher[], key: string, current: string): string[] {
  const ids = (launchers.find((l) => l.key === key)?.models ?? []).map((m) => m.trim()).filter((m) => m !== "");
  return current && !ids.includes(current) ? [...ids, current] : ids;
}

const sameInvocation = (a: Invocation, b: Invocation) =>
  a.kind === b.kind &&
  a.command === b.command &&
  a.via_shell === b.via_shell &&
  a.args.length === b.args.length &&
  a.args.every((x, i) => x === b.args[i]);

// the allowlist entry a launcher is, or -1 when it is none
export const invocationIndex = (commands: Invocation[], l: Invocation) =>
  commands.findIndex((c) => sameInvocation(c, l));

export const invocationLine = (c: Invocation) =>
  `${c.kind === "claude_code" ? "Claude Code" : c.kind} · ${[c.command, ...c.args].join(" ")}${c.via_shell ? ` ${tr("agents.viaShell")}` : ""}`;

export const withInvocation = (l: Launcher, c: Invocation): Launcher => ({
  ...l,
  kind: c.kind,
  command: c.command,
  args: [...c.args],
  via_shell: c.via_shell,
});

// a new launcher is the host's first invocation; its key and label are typed in
export const newLauncher = (commands: Invocation[]): Launcher =>
  withInvocation({ key: "", label: "", ...commands[0]!, args: [], models: [] }, commands[0]!);

export const newType = (launchers: Launcher[]): TypeDraft => ({
  key: "",
  label: "",
  launchers: launchers.length ? [launchers[0]!.key] : [],
  models: launchers.length ? { [launchers[0]!.key]: "" } : {},
  hasPrompt: false,
  prompt: "",
  agent_name: "claude-{session}",
  session_name: "by_{slug}_session",
  takes: [],
  max: 0,
  max_per_project: 0,
  maxCards: null,
  under: "",
  standalone: false,
  launchable: true,
  launchLabel: "",
  optIn: false,
  color: "",
  description: "",
});

// a preset as a draft type — it runs the launchers of the lead it is under (the engine's rule for a type
// under a lead); no such lead in the draft → no launcher: the save is refused naming it, never a launcher guessed
export function fromPreset(d: Draft, p: Preset): TypeDraft {
  const lead = d.types.find((t) => t.key === p.under);
  const launchers = lead ? [...lead.launchers] : [];
  const type: AgentType = {
    key: p.key,
    label: p.label,
    launchers,
    model: p.model,
    prompt: p.prompt,
    agent_name: p.agent_name,
    session_name: p.session_name,
    takes: [...p.takes],
    max: p.max,
    max_per_project: p.max_per_project,
    max_cards: p.max_cards,
    under: p.under ?? null,
    launchable: p.launchable,
    opt_in: p.opt_in,
    description: p.description,
  };
  return toDraft({ launchers: d.launchers, agent_types: [type], subagents: [] }).types[0]!;
}

// the presets not in the draft yet (by key)
export const presetsLeft = (d: Draft, presets: Preset[]) =>
  presets.filter((p) => !d.types.some((t) => t.key === p.key));

export const sameDoc = (a: AgentDoc, b: AgentDoc) => JSON.stringify(a) === JSON.stringify(b);

// "runs under" offers only the types that can lead: one that runs under no lead itself and is not a standalone plain
// session (the engine refuses a type under a worker, a sub team or a plain session)
export function leadChoices(types: TypeDraft[], self: TypeDraft): string[] {
  return types.filter((t) => t !== self && t.key !== self.key && !t.under && !t.standalone).map((t) => t.key);
}

// the CSS colour a type's faces wear — its own colour, else the theme's for its key; null = the engine's hue
// hashed from the key (the face draws it itself)
export function faceColor(t: Pick<TypeDraft, "key" | "color">, data: Pick<AgentSettingsData, "colors" | "face_theme">) {
  if (t.color && data.colors[t.color]) return data.colors[t.color]!;
  return data.face_theme[t.key.trim()] ?? null;
}

// the first palette colour no type of the draft wears yet (its own or the theme's); "" when every one is taken
export function freeColor(d: Draft, data: Pick<AgentSettingsData, "colors" | "face_theme">): string {
  const worn = new Set(d.types.map((t) => faceColor(t, data)).filter((c): c is string => c !== null));
  return Object.keys(data.colors).find((name) => !worn.has(data.colors[name]!)) ?? "";
}

// per type (by index): the other types that wear the same colour, or undefined
export function colorClashes(d: Draft, data: Pick<AgentSettingsData, "colors" | "face_theme">) {
  const worn = d.types.map((t) => faceColor(t, data));
  return d.types.map((_, i) => {
    const c = worn[i];
    if (!c) return undefined;
    const others = d.types.filter((_o, j) => j !== i && worn[j] === c).map((o) => o.key || tr("agents.newType"));
    return others.length ? others : undefined;
  });
}

// what a type IS, as short tags for its row: its place (lead · under <lead> · standalone · no lead) and how it starts
export function typeTags(t: TypeDraft): string[] {
  const tags = [
    t.standalone
      ? tr("agents.tagStandalone")
      : t.under
        ? tr("agents.tagUnder", { lead: t.under })
        : tr("agents.tagLead"),
  ];
  tags.push(t.launchable ? tr("agents.tagLaunchBar") : tr("agents.tagSpawned"));
  if (t.optIn) tags.push(tr("agents.tagOptIn"));
  if (t.takes.length) tags.push(tr("agents.tagTakes", { columns: t.takes.join(" · ") }));
  return tags;
}

// --- the agent grid (one tile per type, a drawer to edit it) ---------------------------------------------

// what Settings → Agent rules says a SAVED type's sessions get (GET /api/settings/agent-rules agent_types)
export type TypeSkills = { key: string; on_demand?: string[] };

// the tile's counts: launchers it may run, the on-demand skills its sessions may load, the column types it adopts
// cards in. skills null = not known, never a 0; `unknown` says why: "unsaved" (a new or edited type: what its sessions
// get is decided by the saved revision), "unread" (the rules read has not answered / failed: the page names which),
// "missing" (saved, but the rules answer — read before the save — does not name it yet)
export type SkillsUnknown = "unsaved" | "unread" | "missing";
export type TypeCounts = { launchers: number; skills: string[] | null; unknown: SkillsUnknown | null; takes: number };
export function typeCounts(t: TypeDraft, saved: boolean, skills: TypeSkills[] | null): TypeCounts {
  const base = { launchers: t.launchers.length, takes: t.takes.length };
  if (!saved) return { ...base, skills: null, unknown: "unsaved" };
  if (!skills) return { ...base, skills: null, unknown: "unread" };
  const own = skills.find((s) => s.key === t.key.trim());
  if (!own?.on_demand) return { ...base, skills: null, unknown: "missing" };
  return { ...base, skills: [...own.on_demand], unknown: null };
}

// per draft type (by index): true when it differs from the loaded revision's type of its key, or is new
export function changedTypes(d: Draft, loaded: AgentDoc): boolean[] {
  const before = new Map(toDraft(loaded).types.map((t) => [t.key, JSON.stringify(t)]));
  return d.types.map((t) => before.get(t.key) !== JSON.stringify(t));
}

// the keys of the loaded revision: a type there is saved (its skills are known)
export const savedKeys = (loaded: AgentDoc) => new Set(loaded.agent_types.map((t) => t.key));

// "Create agent": why the dialog's Create is off, or null. Only what the page itself knows (blank, a key the draft
// already has); every other rule is the server's, shown verbatim on Save
export function createRefusal(d: Draft, key: string, label: string): string | null {
  if (!key.trim()) return tr("agents.createNeedsKey");
  if (d.types.some((t) => t.key.trim() === key.trim())) return tr("agents.createKeyTaken", { key: key.trim() });
  if (!label.trim()) return tr("agents.createNeedsLabel");
  return null;
}

// the new type "Create agent" adds: newType's defaults + what the dialog asked
export const createdType = (d: Draft, key: string, label: string, description: string): TypeDraft => ({
  ...newType(d.launchers),
  key: key.trim(),
  label: label.trim(),
  description: description.trim(),
});
