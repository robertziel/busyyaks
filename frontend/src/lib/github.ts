// The /github page's pure logic: which window the URL asks for, and the collector status line.
import type {
  GithubAnswer,
  GithubFeedRepo,
  GithubFeedStatus,
  GithubOffData,
  GithubPollers,
  GithubStatus,
} from "../types";
import { t } from "../i18n/today";
import { locale } from "../vendor/agents_kanban";
import { ago, at } from "./format";

export const WINDOWS = [
  { key: "24h", hours: 24 },
  { key: "7d", hours: 168 },
  { key: "30d", hours: 720 },
] as const;
export type WindowKey = (typeof WINDOWS)[number]["key"];

// ?window=24h|7d|30d; none → 24h (the daily report's window). An unknown value is reported, never mapped to another.
export function parseWindow(search: string): { key: WindowKey; hours: number } | { error: string } {
  const v = new URLSearchParams(search).get("window");
  if (v == null || v === "") return WINDOWS[0];
  const w = WINDOWS.find((x) => x.key === v);
  return w ?? { error: t("github.unknownWindow", { v, list: WINDOWS.map((x) => x.key).join(", ") }) };
}

const n = (x: number) => x.toLocaleString(locale());
const apiLeft = (left: number, limit: number) => t("github.apiLeft", { left: n(left), limit: n(limit) });
const calls = (c: number, nm: number) => t("github.calls", { calls: c, nm });

export type StatusLine = { tone: "ok" | "bad" | "warn"; parts: string[] };

// One line of facts about the collection the page shows: when, how it went, what it cost, what is left.
export function statusLine(s: GithubStatus, now: number): StatusLine {
  const rate = s.rate_remaining != null && s.rate_limit != null ? apiLeft(s.rate_remaining, s.rate_limit) : null;
  const cost = s.calls != null ? calls(s.calls, s.not_modified ?? 0) : null;
  if (s.last_run_at == null) {
    const parts = [s.error ?? t("github.noCollection")];
    if (s.running_since != null) parts.push(t("github.running", { ago: ago(s.running_since, now) }));
    return { tone: "warn", parts };
  }
  if (!s.ok) {
    const parts = [
      t("github.collectionFailed", { ago: ago(s.last_run_at, now), error: s.error ?? t("github.unknownError") }),
    ];
    parts.push(
      s.last_ok_at != null ? t("github.showingData", { ago: ago(s.last_ok_at, now) }) : t("github.noGoodCollection"),
    );
    if (rate) parts.push(rate);
    return { tone: "bad", parts };
  }
  const parts = [t("github.collected", { ago: ago(s.last_run_at, now) })];
  if (cost) parts.push(cost);
  if (rate) parts.push(rate);
  return { tone: "ok", parts };
}

// The PR pollers' line (CI checks + PR states): their last tick, its cost, the limit left — or the pause and until when.
export function pollersLine(p: GithubPollers | null, now: number): StatusLine {
  if (p == null) return { tone: "warn", parts: [t("github.pollersNoTick")] };
  const rate = p.rate_remaining != null && p.rate_limit != null ? apiLeft(p.rate_remaining, p.rate_limit) : null;
  if (p.paused_until != null) {
    const parts = [t("github.pollersPaused", { at: at(p.paused_until), in: ago(now, p.paused_until) })];
    if (p.error) parts.push(p.error);
    if (rate) parts.push(rate);
    return { tone: "bad", parts };
  }
  const parts = [t("github.pollersRan", { ago: ago(p.ran_at, now) }), calls(p.calls, p.not_modified)];
  if (rate) parts.push(rate);
  return { tone: "ok", parts };
}

// The feed's own line: when it was read, what it cost, how far back it is complete, a gap, or why it failed.
export function feedLine(s: GithubFeedStatus, now: number, windowFrom: number): StatusLine {
  if (s.last_run_at == null) return { tone: "warn", parts: [s.error ?? t("github.feedNotCollected")] };
  const parts: string[] = [];
  let tone: StatusLine["tone"] = "ok";
  if (!s.ok) {
    tone = "bad";
    parts.push(
      t("github.feedReadFailed", { ago: ago(s.last_run_at, now), error: s.error ?? t("github.unknownError") }),
    );
    parts.push(
      s.last_ok_at != null ? t("github.showingEvents", { ago: ago(s.last_ok_at, now) }) : t("github.noGoodRead"),
    );
  } else {
    parts.push(t("github.feedRead", { ago: ago(s.last_run_at, now) }));
    if (s.calls != null) parts.push(calls(s.calls, s.not_modified ?? 0));
  }
  if (s.partial && s.since != null && s.since > windowFrom) parts.push(t("github.completeSince", { at: at(s.since) }));
  if (s.gap_at != null) {
    parts.push(t("github.gap", { at: at(s.gap_at) }));
    if (tone === "ok") tone = "warn";
  }
  return { tone, parts };
}

// "PullRequestReviewEvent" → "review"; counts read as GitHub words (the catalogue's `github.event.<type>`)
const EVENT_TYPES = [
  "PushEvent",
  "IssueCommentEvent",
  "IssuesEvent",
  "PullRequestEvent",
  "PullRequestReviewEvent",
  "PullRequestReviewCommentEvent",
  "WatchEvent",
  "ForkEvent",
  "ReleaseEvent",
  "CreateEvent",
  "DeleteEvent",
  "PublicEvent",
  "MemberEvent",
  "GollumEvent",
  "CommitCommentEvent",
] as const;
type EventType = (typeof EVENT_TYPES)[number];
const known = (type: string): type is EventType => (EVENT_TYPES as readonly string[]).includes(type);
// a type with no word of its own is named as GitHub names it, without "Event" (an identifier, not translated)
export function eventWord(type: string, count: number): string {
  if (known(type)) return t(`github.event.${type}`, { n: count });
  return `${count} ${type.replace(/Event$/, "")}`;
}

// one line per repo: "12 comments · 3 PRs", by "alice, bob" — the most active repos first (the server's order)
export function repoSummary(r: GithubFeedRepo): { types: string; actors: string } {
  const actors = [...new Set(r.types.flatMap((t) => t.actors))];
  return {
    types: r.types.map((t) => eventWord(t.type, t.n)).join(" · "),
    actors: actors.length > 3 ? `${actors.slice(0, 3).join(", ")} +${actors.length - 3}` : actors.join(", "),
  };
}

// no GitHub connected: the answer carries the sentence and the CI sections only
export const githubOff = (d: GithubAnswer): d is GithubOffData => typeof d.github_off === "string";
