// Settings → Install (card 777): every .env key, read and changed through bin/launcher (GET / POST
// /api/settings/install). The launcher checks each value and the cross-checks; this file only derives what the page
// shows from its answers — the draft's changes, the groups, the phase of a running apply.
export const INSTALL_KEY = "/api/settings/install";

export type InstallField = {
  key: string;
  group: string;
  kind: string;
  about: string; // the server's words (the schema's), shown as written
  edit: "yes" | "rotate" | "no";
  reason: string | null; // why a fixed key is not changed here (how it changes instead)
  value: string | null; // null for a secret
  hint: string | null; // a secret's "… abcd (64 chars)"
  set: boolean;
  values: string[] | null; // an enum's choices
  blank: boolean; // may be emptied (= off)
};

export type InstallRecord = {
  state: "applying" | "done" | "failed" | "interrupted";
  what: string;
  at: string;
  env?: string;
  error?: string;
  note?: string;
  rolled_back?: boolean;
};

export type InstallShow = {
  groups: string[];
  fields: InstallField[];
  applying: boolean;
  last: InstallRecord | null;
};

export type InstallPlan = {
  changes: { key: string; from: string | null; to: string }[];
  rotate: string[];
  clear: string[];
  plan_id: string;
  services: string[];
};

// key → the typed value, only for keys the operator touched
export type Draft = Record<string, string>;

export type Request = {
  changes: Record<string, string>;
  rotate: string[];
  clear: string[];
};

// what the form asks the launcher: the edited values that differ from the shown ones, the chosen rotations
export function request(fields: InstallField[], draft: Draft, rotate: string[], clear: string[]): Request {
  const changes: Record<string, string> = {};
  for (const f of fields) {
    if (f.edit !== "yes" || !(f.key in draft)) continue;
    const v = draft[f.key]!.trim();
    if (v !== (f.value ?? "")) changes[f.key] = v;
  }
  return { changes, rotate: [...rotate].sort(), clear: [...clear].sort() };
}

export const empty = (r: Request) =>
  Object.keys(r.changes).length === 0 && r.rotate.length === 0 && r.clear.length === 0;

// the fields by group, in the server's order
export function grouped(show: InstallShow): [string, InstallField[]][] {
  return show.groups.map((g) => [g, show.fields.filter((f) => f.group === g)]);
}

// the apply started at `at`: done once the restarted launcher records it so; failed / interrupted as recorded; a read
// that fails (the stack restarting) = restarting
export function installPhase(show: InstallShow | null, at: string): "applying" | "restarting" | "done" | "failed" {
  if (!show) return "restarting";
  const last = show.last;
  if (!last || last.at !== at) return "applying";
  if (last.state === "done") return "done";
  if (last.state === "failed" || last.state === "interrupted") return "failed";
  return "applying";
}

// a plan that moves the dashboard's own port: the page cannot follow the apply on this origin when the browser came
// straight to that port (no proxy in front) — it says where the dashboard will be instead. null = it stays here
export function movedTo(plan: InstallPlan, loc: { protocol: string; hostname: string; port: string }): string | null {
  const web = plan.changes.find((c) => c.key === "WEB_HOST_PORT");
  if (!web || loc.port !== (web.from ?? "")) return null;
  return `${loc.protocol}//${loc.hostname}:${web.to}/settings/install`;
}

// rotating the session secret signs everyone out: the page reloads into the sign-in once the stack is back
export const signsOut = (plan: InstallPlan) => plan.rotate.includes("SESSION_SECRET");
