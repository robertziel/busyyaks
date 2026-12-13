// Settings → Git hosts: GET /api/settings/git-hosts's shape and what the page derives from it — each
// provider's card state, the collector's line, why Connect is off, a refusal as shown, the Summary's line and the
// "not connected" sentence split around its link. The server validates the token (GitHub's /user); its refusal is
// shown verbatim. Pure: tested by gitHosts.test.ts.
import { t } from "../i18n/settings";
import { ago } from "./format";

export const GIT_HOSTS_KEY = "/api/settings/git-hosts";
export const GIT_HOSTS_PATH = "/settings/git-hosts";

export type GitHostProvider = {
  key: string;
  label: string;
  available: boolean;
  note: string | null;
  server: boolean; // a self-hosted server: Connect asks for its URL (Gitea)
};
export type GitHostConnection = {
  id: number;
  provider: string;
  label: string;
  login: string;
  base_url: string | null; // https://host[:port] of a server provider; null for GitHub
  host: string | null; // the same as the "host[:port]" a repo id carries; null for GitHub
  token_hint: string; // "…abcd": the token itself never leaves the github service
  author: string;
  at: number; // unix s
};
export type GitHostCollector = { ok: boolean; error: string | null; at: number | null };
export type GitHostsData = {
  providers: GitHostProvider[];
  connections: GitHostConnection[]; // one per connected provider (GitHub and Gitea may both be)
  collector: GitHostCollector | null; // the GitHub login's last run; null = none yet
};

// POST /api/settings/git-hosts/<provider>/test: the stored token asked again; same = its login is still the connected one
export type GitHostTest = { ok: boolean; login: string; same: boolean };

export const testedLine = (r: GitHostTest, host: string): string =>
  r.same ? t("gitHosts.testedSame", { login: r.login, host }) : t("gitHosts.testedOther", { login: r.login, host });

// one provider's card: connected, open (can be connected), soon (not available)

export type CardState = "connected" | "open" | "soon";
export const connectionOf = (connections: GitHostConnection[], key: string): GitHostConnection | null =>
  connections.find((c) => c.provider === key) ?? null;

export function cardState(p: GitHostProvider, connections: GitHostConnection[]): CardState {
  if (connectionOf(connections, p.key)) return "connected";
  return p.available ? "open" : "soon";
}

// the PR URL's host decides the logo and the label: github.com is GitHub, any other host a Gitea
export const prProvider = (url: string): "github" | "gitea" => {
  try {
    return new URL(url).hostname.toLowerCase() === "github.com" ? "github" : "gitea";
  } catch {
    return "github";
  }
};

// the collector's last run as one line + its tone; null run = none yet (a fresh connection)
export function collectorLine(c: GitHostCollector | null, at?: number): { tone: "ok" | "bad" | "muted"; text: string } {
  if (!c || c.at == null) return { tone: "muted", text: t("gitHosts.collectorNone") };
  if (c.ok) return { tone: "ok", text: t("gitHosts.collectorOk", { ago: ago(c.at, at) }) };
  return {
    tone: "bad",
    text: t("gitHosts.collectorFailed", { ago: ago(c.at, at), error: c.error ?? t("gitHosts.noReason") }),
  };
}

// why Connect is off, or null
// a server provider (Gitea) also needs its URL; the server checks its form and says so verbatim
export function connectRefusal(token: string, busy: boolean, serverUrl: string | null = null): string | null {
  if (busy) return t("gitHosts.connectingLine");
  if (serverUrl !== null && serverUrl.trim() === "") return t("gitHosts.enterServerUrl");
  if (token.trim() === "") return t("gitHosts.pasteToken");
  return null;
}

// a failed call as shown: the status and the server's words; a 504 may still have applied
export function failure(status: number, message: string): { text: string; mayApply: boolean } {
  return { text: status ? `${status} · ${message}` : message, mayApply: status === 504 };
}

// Summary's line for the wizard: every connection, "GitHub · octocat, Gitea gitea.example.test · bot"
export const summaryLine = (connections: GitHostConnection[]): string =>
  connections.length === 0
    ? t("gitHosts.summaryNone")
    : connections.map((c) => `${c.label}${c.host ? ` ${c.host}` : ""} · ${c.login}`).join(", ");

// "GitHub not connected — Settings → Git hosts" → the lead and the part that links to the page
export function offParts(text: string): { lead: string; link: string } {
  const i = text.lastIndexOf(" — ");
  if (i < 0) return { lead: `${text} — `, link: t("gitHosts.offLink") };
  return { lead: text.slice(0, i + 3), link: text.slice(i + 3) };
}
