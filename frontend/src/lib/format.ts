// Formatting shared by every view (the ERB helpers, ported). Words and dates in the current locale (card 683);
// the machine formats (YYYY-MM-DD HH:MM, a sha) stay as they are.
import { locale } from "../vendor/agents_kanban";
import { t } from "../i18n/shell";

export const now = () => Math.floor(Date.now() / 1000);

// a span of seconds in its largest whole unit: 42s · 7m · 3h · 2d
export function durationText(d: number): string {
  if (d < 60) return t("format.s", { n: d });
  if (d < 3600) return t("format.m", { n: Math.floor(d / 60) });
  if (d < 86400) return t("format.h", { n: Math.floor(d / 3600) });
  return t("format.d", { n: Math.floor(d / 86400) });
}

export function ago(ts: number | null | undefined, at = now()): string {
  if (ts == null) return "—";
  return durationText(at - ts);
}

const pad = (n: number) => String(n).padStart(2, "0");

export function at(ts: number | null | undefined): string {
  if (ts == null) return "—";
  const d = new Date(ts * 1000);
  return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())} ${pad(d.getHours())}:${pad(d.getMinutes())}`;
}

export function hm(ts: number): string {
  const d = new Date(ts * 1000);
  return `${pad(d.getHours())}:${pad(d.getMinutes())}`;
}

export const num = (n: number | null | undefined) => (n == null ? "—" : String(n));

// "Nov 28, 2026" in English, the locale's own order and month names elsewhere
export function dayLabel(d: Date): string {
  return new Intl.DateTimeFormat(locale(), { year: "numeric", month: "short", day: "numeric" }).format(d);
}

// local calendar day of a unix timestamp, as YYYY-MM-DD
export function dayKey(ts: number): string {
  const d = new Date(ts * 1000);
  return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`;
}

export function longDate(iso: string): string {
  const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(iso);
  if (!m) return iso;
  const d = new Date(Number(m[1]), Number(m[2]) - 1, Number(m[3]));
  return new Intl.DateTimeFormat(locale(), { weekday: "long", year: "numeric", month: "short", day: "numeric" }).format(
    d,
  );
}

export const projectPath = (slug: string) => "/projects/" + slug.split("/").map(encodeURIComponent).join("/");

export function initials(name: string): string {
  const s = name
    .split(/[\s._-]+/)
    .filter(Boolean)
    .slice(0, 2)
    .map((w) => w[0])
    .join("")
    .toUpperCase();
  return s || "?";
}

export function hue(email: string): number {
  let sum = 0;
  for (const b of new TextEncoder().encode(email)) sum += b;
  return (sum * 47) % 360;
}

// the hover text of a project's head label: the full sha when detached, else the label itself
export const headTitle = (p: { detached_sha?: string | null; head_label?: string | null }) =>
  p.detached_sha ? t("format.detached", { sha: p.detached_sha }) : (p.head_label ?? "—");
