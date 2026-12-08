// launch.sandbox from the web: the /hello step and Settings → Agents & launchers. Pure: what the panel
// derives from GET /api/settings/sandbox and a check's plan. The launcher checks everything again on enable.
export const SANDBOX_KEY = "/api/settings/sandbox";
// what the web sets: coi / incus are the programs on the launcher's PATH, never named by the page
export const FIELDS = ["incus_project", "profile"] as const;
export type Field = (typeof FIELDS)[number];
export type SandboxForm = Record<Field, string>;
export type Coi = SandboxForm & { kind: "coi"; coi: string; incus: string };

export type SandboxCheck = { key: string; ok: boolean; detail: string; fix: string | null; installable?: boolean };
export type Named = { key: string; label: string };
export type Impact = {
  refused: (Named & { kind: string; reason: string; types: Named[] })[];
  blocked_types: Named[];
};
export type SandboxPlan = {
  sandbox: Coi;
  checks: SandboxCheck[];
  impact: Impact;
  ready: boolean;
  plan_id: string;
  checked_at: string;
};
export type SandboxStatus = {
  current: Coi | null; // what the launcher runs
  file: { sandbox: Coi | null; error: string | null }; // what config/busyyaks.yml holds now
  check: SandboxPlan | null;
  enable: { state: string; at: string; sandbox: Coi; backup: string } | null;
  enabling: boolean;
  source: string;
  profiles: string;
};

export const EMPTY: SandboxForm = { incus_project: "", profile: "" };

const pick = (c: Coi): SandboxForm => ({ incus_project: c.incus_project, profile: c.profile });

// the form starts from what runs, else what the file holds, else the last check — never a made-up default
export function formFrom(s: SandboxStatus): SandboxForm {
  const c = s.current ?? s.file.sandbox ?? s.check?.sandbox ?? null;
  return c ? pick(c) : EMPTY;
}

export const missing = (f: SandboxForm): Field[] => FIELDS.filter((k) => f[k].trim() === "");

export const trimmed = (f: SandboxForm): SandboxForm => ({
  incus_project: f.incus_project.trim(),
  profile: f.profile.trim(),
});

// a plan is for this form only: an edit after Check makes it stale (Enable off until checked again)
export const planMatches = (p: SandboxPlan, f: SandboxForm): boolean =>
  FIELDS.every((k) => p.sandbox[k] === f[k].trim());

// host: sessions run as the operator · coi: the launcher runs boxed sessions · restart: the file says coi, the
// launcher still runs on the host (it has not restarted on the file yet)
export type Mode = "host" | "coi" | "restart";
export function mode(s: SandboxStatus): Mode {
  if (s.current) return "coi";
  return s.file.sandbox ? "restart" : "host";
}

// an agent type left with no launcher in a box cannot start at all: Enable then needs the operator's explicit confirm
export const needsConfirm = (p: SandboxPlan): boolean => p.impact.blocked_types.length > 0;

// Enable only on a ready plan for exactly this form, confirmed when it leaves a type without a launcher
export const canEnable = (p: SandboxPlan | null, f: SandboxForm, confirmed = false): boolean =>
  !!p && p.ready && planMatches(p, f) && (confirmed || !needsConfirm(p));

// the failing checks of a plan, by key (the Install button needs the profile's)
export const failing = (p: SandboxPlan): SandboxCheck[] => p.checks.filter((c) => !c.ok);
export const installable = (p: SandboxPlan): boolean => p.checks.some((c) => c.key === "profile" && c.installable);

// after Enable the launcher restarts: the status is unreadable a moment, then runs the sandbox
export function enablePhase(s: SandboxStatus | null): "restarting" | "done" {
  return s?.current ? "done" : "restarting";
}
