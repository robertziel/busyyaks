// The words and titles the usage page's parts share.
import { t } from "../../i18n/settings";
import { at } from "../../lib/format";
import {
  atLeast,
  cardText,
  compact,
  durationParts,
  full,
  keyLabel,
  OTHER,
  percent,
  type Figure,
  type Filters,
  type Group,
  type GroupRow,
  type Metric,
} from "../../lib/agentUsage";

export const metricName = (m: Filters["metric"]): string => t(`usage.metric.${m}`);

// a figure's column title, also what "Biggest" says it ranks by
const COLUMN_NAMES: Record<Metric, () => string> = {
  output: () => t("usage.colOutput"),
  input: () => t("usage.colInput"),
  cache_read: () => t("usage.colCacheRead"),
  cache_write: () => t("usage.colCacheWrite"),
  messages: () => t("usage.colMessages"),
  tool_calls: () => t("usage.colToolCalls"),
};
export const columnName = (m: Metric): string => COLUMN_NAMES[m]();

export function windowLabel(hours: number): string {
  if (hours === 72) return t("usage.window72");
  if (hours === 168) return t("usage.window168");
  if (hours === 336) return t("usage.window336");
  return hours === 720 ? t("usage.window720") : t("usage.window24");
}

export const emptyWindow = (f: Filters): string =>
  f.from ? t("usage.emptyRange", { from: f.from, to: f.to }) : t("usage.emptyWindow", { window: windowLabel(f.hours) });

// the words of a group key: the server's `subagent` / `subagent:<role>` and the missing key are the catalogue's, any
// other value (an agent type, a project, a column name, a model, a tmux session) is data, shown as it is
export function keyText(group: Group, key: string | number | null, label?: string | null): string {
  if (key === OTHER) return t("usage.other");
  const l = keyLabel(group, key, label);
  if (l.kind === "none") return t("usage.noKey");
  if (l.kind === "subagent") return l.role ? t("usage.subagentRole", { role: l.role }) : t("usage.subagentUnknown");
  return l.text;
}

// a group's name whole: a card with its title
export function groupText(group: Group, key: string | number | null, row: GroupRow | undefined): string {
  if (group === "card" && typeof key === "number") return cardText(key, row?.label);
  return keyText(group, key, row?.label);
}

// A figure and its title: summed over rows some of which could not be read, it is "at least" (≥) and the title says
// how many minutes were not read; unknown stays "—".
export function figure(
  v: number | null | undefined,
  unread: number,
  loc: string,
): { text: string; title: string | undefined } {
  const note = unread > 0 ? t("usage.unreadTitle", { n: unread }) : undefined;
  const whole = v == null ? undefined : full(v, loc);
  return { text: atLeast(compact(v, loc), unread), title: [whole, note].filter(Boolean).join(" · ") || undefined };
}

export function duration(minutes: number): string {
  const { h, m } = durationParts(minutes);
  return h > 0 ? t("usage.duration", { h, m }) : t("usage.durationMin", { m });
}

// a tile's figure as text: tokens and counts compact, the hit rate a percentage, active time hours and minutes
export function tileValue(kind: Figure, v: number | null, loc: string): string {
  if (v === null) return "—";
  if (kind === "hit_rate") return percent(v, loc);
  return kind === "active_minutes" ? duration(v) : compact(v, loc);
}

export const spanTitle = (first: number, last: number): string => `${at(first)} → ${at(last)}`;
