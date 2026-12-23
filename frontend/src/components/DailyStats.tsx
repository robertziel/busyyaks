// The home page's per-day figures over the scan window: commits · mine · repos (scanned git logs) and
// merged PRs (GitHub search, the `github` collector) per local day, and the merged PRs themselves. A day the PR
// collection does not cover shows "—", never 0.
import type { CSSProperties } from "react";
import type { TileProps } from "./GraphTile";
import { Link } from "react-router-dom";
import { ago, num, projectPath } from "../lib/format";
import { GitHostOff } from "./GitHosts";
import type { DayStats, MergedPr, PrStatus, TodayData } from "../types";
import { t } from "../i18n/today";
import { locale } from "../vendor/agents_kanban";

export function dayShort(iso: string, today: string): string {
  if (iso === today) return t("daily.today");
  const m0 = /^(\d{4})-(\d{2})-(\d{2})$/.exec(iso);
  if (!m0) return iso;
  const [y, m, d] = [Number(m0[1]), Number(m0[2]), Number(m0[3])];
  const dow = new Intl.DateTimeFormat(locale(), { weekday: "short" }).format(new Date(y, m - 1, d));
  return t("daily.dayShort", { dow, dd: String(d).padStart(2, "0"), mm: String(m).padStart(2, "0") });
}

const pct = (n: number, max: number) => ({ "--w": `${max === 0 ? 0 : Math.round((n * 100) / max)}%` }) as CSSProperties;

// total of a column, null when any day is unknown (a sum over unknown days is not a number)
export function total(days: DayStats[], k: "commits" | "mine" | "prs"): number | null {
  let s = 0;
  for (const d of days) {
    const v = d[k];
    if (v == null) return null;
    s += v;
  }
  return s;
}

export function DailyTable({ days, today }: { days: DayStats[]; today: string }) {
  const max = Math.max(0, ...days.map((d) => d.commits));
  return (
    <table className="data bars daily">
      <thead>
        <tr>
          <th>{t("daily.day")}</th>
          {/* over the bar and its count: a head of the bar's column alone gave that column the word's width, and
              the table 16px more than half a row has at 820px */}
          <th colSpan={2}>{t("daily.commits")}</th>
          <th className="n">{t("daily.mine")}</th>
          <th className="n">{t("daily.repos")}</th>
          <th className="n" title={t("daily.prsTitle")}>
            {t("daily.prs")}
          </th>
        </tr>
      </thead>
      <tbody>
        {days.map((d) => (
          <tr key={d.day} className={d.commits === 0 && !d.prs ? "muted" : ""}>
            <td className="mono">{dayShort(d.day, today)}</td>
            <td className="bar">
              <span style={pct(d.commits, max)} />
            </td>
            <td className="n">{d.commits}</td>
            <td className="n">{d.mine}</td>
            <td className="n">{d.repos}</td>
            <td className={`n${d.prs ? " ok" : ""}`}>{num(d.prs)}</td>
          </tr>
        ))}
      </tbody>
      <tfoot>
        <tr>
          <td>{t("days", { n: days.length })}</td>
          <td />
          <td className="n">{num(total(days, "commits"))}</td>
          <td className="n">{num(total(days, "mine"))}</td>
          <td />
          <td className="n">{num(total(days, "prs"))}</td>
        </tr>
      </tfoot>
    </table>
  );
}

// the PR collection's state: no GitHub connected (muted, a link to connect one) · never read · failed
// (reason + last good read) · read N ago
export function PrStatusLine({ status, off = null }: { status: PrStatus | null; off?: string | null }) {
  if (off) return <GitHostOff text={off} className="muted pr-status" />;
  if (!status)
    return (
      <p className="err pr-status">
        <i className="dot bad" /> {t("daily.prNeverRead")}
      </p>
    );
  if (!status.ok)
    return (
      <p className="err pr-status">
        <i className="dot bad" />{" "}
        {t("daily.prReadFailed", {
          ago: ago(status.at),
          error: status.error ?? "",
          when: status.last_ok_at ? t("ago", { ago: ago(status.last_ok_at) }) : t("never"),
        })}
      </p>
    );
  return (
    <p className="muted pr-status">
      <i className="dot ok" /> {t("daily.prRead", { ago: ago(status.at), since: status.since ?? "" })}
    </p>
  );
}

// off: no GitHub connected → "—", never "0 merged PRs"
export function MergedPrs({
  prs,
  total,
  fold = 12,
  off = null,
}: {
  prs: MergedPr[];
  total: number;
  fold?: number;
  off?: string | null;
}) {
  if (off) return <p className="muted">—</p>;
  if (prs.length === 0) return <p className="muted">{t("daily.noMergedPrs")}</p>;
  return (
    <ul className="merged-prs">
      {prs.slice(0, fold).map((p) => (
        <li key={`${p.repo}#${p.number}`}>
          {p.project_slug ? (
            <Link className="mpr-repo" to={projectPath(p.project_slug)} title={p.repo}>
              {p.project_slug}
            </Link>
          ) : (
            <span className="mpr-repo" title={t("daily.notTracked")}>
              {p.repo}
            </span>
          )}
          <a className="mpr-n mono" href={p.url} target="_blank" rel="noreferrer">
            #{p.number}
          </a>
          <span className="mpr-s" title={p.title}>
            {p.title}
          </span>
          <span className="mpr-t muted">{ago(p.merged_at)}</span>
        </li>
      ))}
      {total > fold && <li className="muted">+{total - fold}</li>}
    </ul>
  );
}

// The home page's figure tiles: today's value of each per-day column over its graph across the window
// (oldest first; a day the PR collection does not cover is a gap, never 0), and under it yesterday + the window's
// total ("—" when any day is unknown). `title` spells every day.
type Key = "commits" | "mine" | "repos" | "prs";
export function dayTiles(days: DayStats[], today: string, stats: TodayData["stats"]): TileProps[] {
  const asc = [...days].reverse();
  const td = days[0]?.day === today ? days[0] : undefined;
  const y = days[0]?.day === today ? days[1] : days[0];
  const tile = (label: string, k: Key, value: number | null | undefined, sum: string): TileProps => ({
    label,
    value: value ?? null,
    series: asc.map((d) => d[k]),
    title: asc.map((d) => `${dayShort(d.day, today)} ${num(d[k])}`).join(" · "),
    // two pairs, each in a box of its own: a narrow tile of the compact density sets them under each other
    // (density.css), and the dot between them is then not drawn
    note: (
      <>
        <span className="t-pair">
          <span className="k">{t("daily.yest")}</span> {num(y?.[k])}
        </span>{" "}
        <span className="t-pair">
          <span className="k">
            <span className="t-dot">{"· "}</span>
            {sum}
          </span>{" "}
          {k === "repos" ? stats.active7 : num(total(days, k))}
        </span>
      </>
    ),
  });
  return [
    tile(t("daily.commits"), "commits", stats.commits_today, t("days", { n: days.length })),
    tile(t("daily.mine"), "mine", td?.mine ?? null, t("days", { n: days.length })),
    tile(t("daily.repos"), "repos", td?.repos ?? null, t("today.active7d")),
    tile(t("daily.prsMerged"), "prs", stats.prs_today, t("days", { n: days.length })),
  ];
}
