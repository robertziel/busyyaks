// Settings → Git hosts: each provider's card state, the collector's line, why Connect is off, a failed
// call as shown, the wizard's Summary line and the "not connected" sentence split at its link.
import { describe, expect, it } from "vitest";
import {
  testedLine,
  cardState,
  collectorLine,
  connectRefusal,
  failure,
  offParts,
  summaryLine,
  prProvider,
  connectionOf,
  type GitHostConnection,
  type GitHostProvider,
} from "./gitHosts";

const github: GitHostProvider = { key: "github", label: "GitHub", available: true, note: null, server: false };
const gitea: GitHostProvider = { key: "gitea", label: "Gitea", available: true, note: null, server: true };
const gitlab: GitHostProvider = {
  key: "gitlab",
  label: "GitLab",
  available: false,
  note: "coming soon",
  server: false,
};
const cur: GitHostConnection = {
  id: 3,
  provider: "github",
  label: "GitHub",
  base_url: null,
  host: null,
  login: "octocat",
  token_hint: "…abcd",
  author: "op",
  at: 1000,
};
const bot: GitHostConnection = {
  ...cur,
  id: 4,
  provider: "gitea",
  label: "Gitea",
  base_url: "https://gitea.example.test",
  host: "gitea.example.test",
  login: "bot",
};

describe("cardState", () => {
  it("connected when a connection of this provider exists, whatever else is connected", () => {
    expect(cardState(github, [cur])).toBe("connected");
    expect(cardState(github, [bot, cur])).toBe("connected");
    expect(cardState(gitea, [bot, cur])).toBe("connected");
  });
  it("one provider's connection does not close the other's card", () => {
    expect(cardState(github, [bot])).toBe("open");
    expect(cardState(gitea, [cur])).toBe("open");
    expect(cardState(github, [])).toBe("open");
  });
  it("soon when the provider is not available, connected or not", () => {
    expect(cardState(gitlab, [])).toBe("soon");
    expect(cardState(gitlab, [cur, bot])).toBe("soon");
  });
  it("connectionOf finds the provider's own row", () => {
    expect(connectionOf([cur, bot], "gitea")).toBe(bot);
    expect(connectionOf([cur], "gitea")).toBeNull();
  });
});

describe("prProvider", () => {
  it("github.com is GitHub, any other host is Gitea", () => {
    expect(prProvider("https://github.com/o/r/pull/5")).toBe("github");
    expect(prProvider("https://GitHub.com/o/r/pull/5")).toBe("github");
    expect(prProvider("https://gitea.example.test/o/r/pulls/5")).toBe("gitea");
    expect(prProvider("https://gitea.example.test:3000/o/r/pulls/5")).toBe("gitea");
  });
});

describe("collectorLine", () => {
  it("no run yet: muted", () => {
    expect(collectorLine(null, 2000)).toEqual({ tone: "muted", text: "collector: no run yet" });
    expect(collectorLine({ ok: true, error: null, at: null }, 2000).tone).toBe("muted");
  });
  it("ok with its age", () => {
    expect(collectorLine({ ok: true, error: null, at: 1940 }, 2000)).toEqual({
      tone: "ok",
      text: "collector ok · 1m ago",
    });
  });
  it("failed with the error verbatim", () => {
    const l = collectorLine({ ok: false, error: "GitHub rejected the token (401)", at: 1940 }, 2000);
    expect(l.tone).toBe("bad");
    expect(l.text).toBe("collector failed 1m ago: GitHub rejected the token (401)");
  });
  it("failed with no reason recorded says so", () => {
    expect(collectorLine({ ok: false, error: null, at: 1940 }, 2000).text).toMatch(/no reason recorded$/);
  });
});

describe("connectRefusal", () => {
  it("off while empty or blank, with the reason", () => {
    expect(connectRefusal("", false)).toBe("paste a token");
    expect(connectRefusal("   ", false)).toBe("paste a token");
  });
  it("off while a call runs", () => {
    expect(connectRefusal("ghp_x", true)).toBe("connecting…");
  });
  it("a server provider also needs its URL, asked before the token", () => {
    expect(connectRefusal("t", false, "")).toBe("enter the server URL");
    expect(connectRefusal("", false, "  ")).toBe("enter the server URL");
    expect(connectRefusal("", false, "https://gitea.example.test")).toBe("paste a token");
    expect(connectRefusal("t", false, "https://gitea.example.test")).toBeNull();
  });
  it("on with a token; another provider's connection never turns it off", () => {
    expect(connectRefusal("ghp_x", false)).toBeNull();
  });
});

describe("failure", () => {
  it("status and the server's words", () => {
    expect(failure(422, "GitHub refused the token: 401")).toEqual({
      text: "422 · GitHub refused the token: 401",
      mayApply: false,
    });
    expect(failure(503, "the github service is not reachable").mayApply).toBe(false);
  });
  it("a 504 may still have applied", () => {
    expect(failure(504, "the github service did not answer within 30 s").mayApply).toBe(true);
  });
  it("no status: the message alone", () => {
    expect(failure(0, "network error").text).toBe("network error");
  });
});

describe("summaryLine", () => {
  it("every connected host and its login, or optional", () => {
    expect(summaryLine([cur])).toBe("GitHub · octocat");
    expect(summaryLine([cur, bot])).toBe("GitHub · octocat, Gitea gitea.example.test · bot");
    expect(summaryLine([])).toBe("not connected (optional)");
  });
});

describe("offParts", () => {
  it("splits the server's sentence at its last dash: the tail links", () => {
    expect(offParts("GitHub not connected — Settings → Git hosts")).toEqual({
      lead: "GitHub not connected — ",
      link: "Settings → Git hosts",
    });
  });
  it("a sentence with no dash keeps it whole and adds the link", () => {
    expect(offParts("GitHub not connected")).toEqual({
      lead: "GitHub not connected — ",
      link: "Settings → Git hosts",
    });
  });
});

describe("testedLine", () => {
  it("the token still answers as the connected login", () => {
    expect(testedLine({ ok: true, login: "octocat", same: true }, "GitHub")).toBe(
      "Token works: GitHub answers as octocat",
    );
  });
  it("names the host asked: Gitea answers, not GitHub", () => {
    expect(testedLine({ ok: true, login: "bot", same: true }, "Gitea")).toBe("Token works: Gitea answers as bot");
  });
  it("another login: says to connect again", () => {
    expect(testedLine({ ok: true, login: "other", same: false }, "GitHub")).toBe(
      "Token works, but GitHub answers as other, not the connected login: connect it again",
    );
  });
});
