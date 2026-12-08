import { describe, expect, it } from "vitest";
import {
  EMPTY,
  canEnable,
  enablePhase,
  failing,
  formFrom,
  installable,
  missing,
  mode,
  needsConfirm,
  planMatches,
  type Coi,
  type SandboxPlan,
  type SandboxStatus,
} from "./sandbox";

const BOX: Coi = { kind: "coi", coi: "coi", incus: "incus", incus_project: "default", profile: "busyyaks" };
const FORM = { incus_project: "default", profile: "busyyaks" };

const status = (over: Partial<SandboxStatus> = {}): SandboxStatus => ({
  current: null,
  file: { sandbox: null, error: null },
  check: null,
  enable: null,
  enabling: false,
  source: "deploy/coi/profile.example.toml",
  profiles: "/home/you/.coi/profiles",
  ...over,
});

const plan = (over: Partial<SandboxPlan> = {}): SandboxPlan => ({
  sandbox: BOX,
  checks: [
    { key: "coi", ok: true, detail: "v0.18.0", fix: null },
    { key: "profile", ok: true, detail: "/p", fix: null },
  ],
  impact: { refused: [], blocked_types: [] },
  ready: true,
  plan_id: "abc",
  checked_at: "2026-12-08T20:00:00+01:00",
  ...over,
});

describe("sandbox panel", () => {
  it("starts the form from what runs, the file, the last check — else empty, never a default", () => {
    expect(formFrom(status())).toEqual(EMPTY);
    expect(formFrom(status({ check: plan() }))).toEqual(FORM);
    expect(
      formFrom(
        status({
          file: { sandbox: { ...BOX, profile: "f" }, error: null },
          check: plan(),
        }),
      ).profile,
    ).toBe("f");
    expect(
      formFrom(
        status({
          current: { ...BOX, profile: "c" },
          file: { sandbox: BOX, error: null },
        }),
      ).profile,
    ).toBe("c");
  });

  it("names every empty field", () => {
    expect(missing(EMPTY)).toEqual(["incus_project", "profile"]);
    expect(missing({ ...FORM, profile: "  " })).toEqual(["profile"]);
    expect(missing(FORM)).toEqual([]);
  });

  it("enables only a ready plan of exactly this form", () => {
    expect(canEnable(null, FORM)).toBe(false);
    expect(canEnable(plan(), FORM)).toBe(true);
    expect(canEnable(plan(), { ...FORM, profile: " busyyaks " })).toBe(true);
    expect(planMatches(plan(), { ...FORM, profile: "other" })).toBe(false);
    expect(canEnable(plan(), { ...FORM, profile: "other" })).toBe(false);
    expect(canEnable(plan({ ready: false }), FORM)).toBe(false);
  });

  it("needs an explicit confirm when a type is left with no launcher in a box", () => {
    const blocked = plan({ impact: { refused: [], blocked_types: [{ key: "lead", label: "Team lead" }] } });
    expect(needsConfirm(plan())).toBe(false);
    expect(needsConfirm(blocked)).toBe(true);
    expect(canEnable(blocked, FORM)).toBe(false);
    expect(canEnable(blocked, FORM, true)).toBe(true);
  });

  it("tells host, boxed and a file the launcher has not restarted on", () => {
    expect(mode(status())).toBe("host");
    expect(mode(status({ current: BOX, file: { sandbox: BOX, error: null } }))).toBe("coi");
    expect(mode(status({ file: { sandbox: BOX, error: null } }))).toBe("restart");
  });

  it("lists the failing checks and offers Install only for a missing profile", () => {
    const p = plan({
      ready: false,
      checks: [
        { key: "coi", ok: true, detail: "v0.18.0", fix: null },
        { key: "profile", ok: false, detail: "not installed", fix: "cp …", installable: true },
        { key: "health", ok: false, detail: "needs the profile", fix: null },
      ],
    });
    expect(failing(p).map((c) => c.key)).toEqual(["profile", "health"]);
    expect(installable(p)).toBe(true);
    expect(installable(plan())).toBe(false);
  });

  it("is done once the restarted launcher runs the sandbox", () => {
    expect(enablePhase(null)).toBe("restarting");
    expect(enablePhase(status())).toBe("restarting");
    expect(enablePhase(status({ current: BOX }))).toBe("done");
  });
});
