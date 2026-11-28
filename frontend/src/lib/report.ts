// Report digest helpers: the author line, the figure changes and the counters shown on report cards and the report header.
import { t } from "../i18n/today";
import { locale } from "../vendor/agents_kanban";
import type { ReportDigest, ReportFigure } from "../types";

// a report's day in words ("Saturday, Nov 28, 2026"); not a YYYY-MM-DD → as given
export function reportDate(iso: string): string {
  const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(iso);
  if (!m) return iso;
  const d = new Date(Number(m[1]), Number(m[2]) - 1, Number(m[3]));
  return new Intl.DateTimeFormat(locale(), { weekday: "long", month: "short", day: "numeric", year: "numeric" }).format(
    d,
  );
}

// "busyyaks-daily (sonnet + one sonnet agent per repo)" → name + detail; no parenthesis → detail null
export function authorParts(author: string): { name: string; detail: string | null } {
  const m = /^(.*?)\s*\((.+)\)\s*$/.exec(author);
  return m && m[1] && m[2] ? { name: m[1], detail: m[2] } : { name: author, detail: null };
}

export type Change = { dir: "up" | "down" | "flat"; feel: "good" | "bad" | ""; text: string };

// A figure's change vs the previous report; null when the figure has no prev (unknown, not zero).
export function figureChange(f: ReportFigure): Change | null {
  if (f.delta == null) return null;
  const n = Number(f.delta);
  if (!Number.isFinite(n)) return null;
  const dir = n > 0 ? "up" : n < 0 ? "down" : "flat";
  const feel = f.good == null || dir === "flat" ? "" : dir === f.good ? "good" : "bad";
  return { dir, feel, text: dir === "flat" ? "=" : `${dir === "up" ? "▲" : "▼"}${Math.abs(n)}` };
}

export type Counter = { key: string; n: number; label: string; tone: "bad" | "warn" | "neutral" };

// The non-zero counters of a digest, most urgent first.
export function digestCounters(d: ReportDigest): Counter[] {
  const total = d.actions.high + d.actions.med + d.actions.low;
  const all: Counter[] = [
    { key: "broken", n: d.broken, label: t("digest.broken", { n: d.broken }), tone: "bad" },
    { key: "needs", n: d.needs, label: t("digest.needs"), tone: "warn" },
    { key: "high", n: d.actions.high, label: t("digest.high"), tone: "bad" },
    { key: "actions", n: total, label: t("digest.actions", { n: total }), tone: "neutral" },
    { key: "flags", n: d.flags, label: t("digest.flags", { n: d.flags }), tone: "neutral" },
    { key: "repos", n: d.repos, label: t("digest.repos", { n: d.repos }), tone: "neutral" },
  ];
  return all.filter((c) => c.n > 0);
}
