// Settings → Install (card 777): the page's derivations from the launcher's answers.
import { describe, expect, it } from "vitest";
import {
  empty,
  grouped,
  installPhase,
  movedTo,
  request,
  signsOut,
  type InstallField,
  type InstallPlan,
  type InstallShow,
} from "./installSettings";

const field = (key: string, over: Partial<InstallField> = {}): InstallField => ({
  key,
  group: "network",
  kind: "port",
  about: "",
  edit: "yes",
  reason: null,
  value: "8080",
  hint: null,
  set: true,
  values: null,
  blank: false,
  ...over,
});
const show = (last: InstallShow["last"]): InstallShow => ({
  groups: ["network"],
  fields: [],
  applying: false,
  last,
});
const plan = (over: Partial<InstallPlan> = {}): InstallPlan => ({
  changes: [],
  rotate: [],
  clear: [],
  plan_id: "p",
  services: ["web"],
  ...over,
});

describe("request", () => {
  const fields = [
    field("WEB_HOST_PORT"),
    field("MCP_HOST_PORT", { value: "8081" }),
    field("PROJECTS_ROOT", { edit: "no", value: "/srv" }),
  ];
  it("asks only for the edited values that differ, trimmed; never a fixed key", () => {
    const r = request(fields, { WEB_HOST_PORT: " 9090 ", MCP_HOST_PORT: "8081", PROJECTS_ROOT: "/x" }, [], []);
    expect(r).toEqual({
      changes: { WEB_HOST_PORT: "9090" },
      rotate: [],
      clear: [],
    });
    expect(empty(r)).toBe(false);
  });
  it("carries the rotations sorted; nothing edited is empty", () => {
    expect(request(fields, {}, ["MCP_TOKEN", "MCP_BOARD_TOKEN"], [])).toEqual({
      changes: {},
      rotate: ["MCP_BOARD_TOKEN", "MCP_TOKEN"],
      clear: [],
    });
    expect(empty(request(fields, { WEB_HOST_PORT: "8080" }, [], []))).toBe(true);
  });
  it("an unset value emptied is no change", () => {
    expect(request([field("PUBLIC_HOST", { value: null, blank: true })], { PUBLIC_HOST: "" }, [], []).changes).toEqual(
      {},
    );
  });
});

describe("grouped", () => {
  it("keeps the server's group and field order", () => {
    const s: InstallShow = {
      groups: ["paths", "network"],
      fields: [field("A", { group: "network" }), field("B", { group: "paths" }), field("C", { group: "network" })],
      applying: false,
      last: null,
    };
    expect(grouped(s).map(([g, fs]) => [g, fs.map((f) => f.key)])).toEqual([
      ["paths", ["B"]],
      ["network", ["A", "C"]],
    ]);
  });
});

describe("installPhase", () => {
  const at = "2026-12-04T10:00:00Z";
  it("follows the apply it started until its record says done or failed", () => {
    expect(installPhase(null, at)).toBe("restarting");
    expect(installPhase(show(null), at)).toBe("applying");
    expect(installPhase(show({ state: "done", what: "TZ", at: "2026-12-01T00:00:00Z" }), at)).toBe("applying");
    expect(installPhase(show({ state: "applying", what: "TZ", at }), at)).toBe("applying");
    expect(installPhase(show({ state: "done", what: "TZ", at }), at)).toBe("done");
    expect(installPhase(show({ state: "failed", what: "TZ", at }), at)).toBe("failed");
    expect(installPhase(show({ state: "interrupted", what: "TZ", at }), at)).toBe("failed");
  });
});

describe("movedTo / signsOut", () => {
  const move = plan({
    changes: [{ key: "WEB_HOST_PORT", from: "8080", to: "9090" }],
  });
  it("names the new address only when the browser came straight to the old port", () => {
    expect(movedTo(move, { protocol: "http:", hostname: "127.0.0.1", port: "8080" })).toBe(
      "http://127.0.0.1:9090/settings/install",
    );
    expect(
      movedTo(move, {
        protocol: "https:",
        hostname: "yaks.example.org",
        port: "",
      }),
    ).toBeNull();
    expect(
      movedTo(plan(), {
        protocol: "http:",
        hostname: "127.0.0.1",
        port: "8080",
      }),
    ).toBeNull();
  });
  it("a rotated session secret signs everyone out", () => {
    expect(signsOut(plan({ rotate: ["SESSION_SECRET"] }))).toBe(true);
    expect(signsOut(plan({ rotate: ["MCP_TOKEN"] }))).toBe(false);
  });
});
