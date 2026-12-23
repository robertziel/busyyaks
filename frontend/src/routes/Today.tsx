import { Link } from "react-router-dom";
import { useResource } from "../api";
import { CustomizeBar, useCustomizable, WidgetGrid } from "../components/Customize";
import { ContribCard } from "../components/Heatmap";
import { GraphTile, StatRow, Tiles } from "../components/GraphTile";
import { DailyTable, dayTiles, MergedPrs, PrStatusLine } from "../components/DailyStats";
import { ProjectsTable, useTree } from "../components/ProjectsTable";
import { ReportCard } from "../components/ReportCard";
import { LongError } from "../components/LongError";
import { ErrorState, Loading, RefreshError } from "../components/States";
import { CommitLog, Head, PendingLine, WeekBars, YearFactList } from "../components/TodayParts";
import { ago } from "../lib/format";
import { useTitle } from "../lib/title";
import { TODAY_WIDGETS, type TodayWidget } from "../lib/layout";
import { attention, commitsLabel, localDay, reportBlock, weekLabel, yearFacts } from "../lib/today";
import { useMedia } from "../lib/useMedia";
import { useNow } from "../lib/useNow";
import { refreshed, useLiveRev } from "../lib/live";
import { useMemo, useState, type ReactNode } from "react";
import type { Scan, TodayData } from "../types";
import { t } from "../i18n/today";
import { t as shell } from "../i18n/shell";

// the page stays live — GET /api/today/rev every 4s (≈100 B: a digest of what the page shows + the last
// finished scan); /api/today is re-read only when the digest changes. Before, it was fetched once, so the tiles kept
// the load's numbers while the scan label suggested they were fresh.
const REV_EVERY_MS = 4000;
type TodayRev = { rev: string; scan: Scan | null };

// The order is: today's figures and what wants attention (pending work, scan / live / launcher errors),
// what changed today (commits beside merged PRs), the day's report beside the per-day table, then history (the year,
// 7 days per repo) and the active projects with their launch bars. A phone folds the lists shorter; nothing the page knows is left out.
// Card #752 — each of those is a WIDGET (lib/layout TODAY_WIDGETS): the deployment's layout says their order, width
// (full or half of a 2-column grid) and which are hidden, and the header's Customize switch rearranges them
// (components/Customize). The scan / live / launcher errors are no widgets: they stay above them. Two half widgets side
// by side share their row by WEIGHTS — the page's proportions of before #752: today's commits 1.25 : merged PRs 1, the
// report 1.5 : the per-day table 1 (a list of subjects / a report needs the room more than a table of numbers).
const WEIGHTS: Partial<Record<TodayWidget, number>> = { commits: 1.25, merged: 1, report: 1.5, daily: 1 };
export function Today() {
  useTitle(t("today.title"));
  const { data, error, loading, reload } = useResource<TodayData>("/api/today");
  const [liveScan, setLiveScan] = useState<Scan | null | undefined>(undefined);
  const live = useLiveRev<TodayRev>("/api/today/rev", refreshed(reload), {
    every: REV_EVERY_MS,
    onRev: (b) => setLiveScan(b.scan),
  });
  const now = useNow(1000); // the "scan Ns ago" label counts up between polls instead of freezing at the load
  const narrow = useMedia("(max-width: 800px)");
  const [showProjects, setShowProjects] = useState(true);
  const tree = useTree(data?.active_tree);
  const custom = useCustomizable("today", TODAY_WIDGETS);
  const year = data?.year;
  const day = localDay(new Date(now)); // the live tick: past midnight the streak and active days count the new day
  const facts = useMemo(() => (year ? yearFacts(year, new Date(`${day}T00:00`)) : null), [year, day]);
  if (loading) return <Loading what={t("today.loading")} />;
  if (error && !data) return <ErrorState error={error} what={t("today.what")} retry={reload} />;
  if (!data || !facts) return null;
  const s = data.stats;
  const scan = liveScan !== undefined ? liveScan : data.scan;
  const tiles = dayTiles(data.days, data.today, s);
  const pending = attention(data.active_tree, s);
  const report = reportBlock(data.today, data.reports, data.latest);
  const names: Record<TodayWidget, string> = {
    stats: t("today.widget.stats"),
    commits: t("today.widget.commits"),
    merged: t("today.head.mergedPrs"),
    report: t("today.head.report"),
    daily: t("today.head.daily"),
    year: t("today.widget.year"),
    week: t("today.head.week"),
    projects: t("today.head.projects"),
  };
  const widgets: Record<TodayWidget, ReactNode> = {
    stats: (
      <section className="card statband">
        <Tiles>
          {tiles.map((tile) => (
            <GraphTile key={tile.label} {...tile} />
          ))}
        </Tiles>
        <StatRow
          stats={[
            { label: t("today.tracked"), value: s.repos },
            {
              label: t("today.scan"),
              value: (
                <>
                  <i className={`dot ${scan ? (scan.error ? "bad" : "ok") : ""}`} />{" "}
                  {scan?.finished_at != null ? t("ago", { ago: ago(scan.finished_at) }) : t("never")}
                </>
              ),
              tone: scan?.error ? "bad" : undefined,
              title: scan?.error ? t("today.scanFailed", { error: scan.error }) : undefined,
            },
          ]}
        />
        <PendingLine kind="dirty" list={pending.dirty} fold={narrow ? 4 : 8} />
        <PendingLine kind="unpushed" list={pending.unpushed} fold={narrow ? 4 : 8} />
      </section>
    ),
    commits: (
      <section>
        <Head title={t("today.head.today")} parts={commitsLabel(s, data.days, data.today, data.today_commits.length)} />
        <CommitLog commits={data.today_commits} fold={narrow ? 6 : 14} />
      </section>
    ),
    merged: (
      <section>
        <Head
          title={t("today.head.mergedPrs")}
          parts={[
            t("today.mergedIn", { total: data.github_off ? "—" : data.merged_prs_total, days: data.days.length }),
          ]}
        >
          <PrStatusLine status={data.pr_status} off={data.github_off} />
        </Head>
        <div className="td-panel">
          <MergedPrs prs={data.merged_prs} total={data.merged_prs_total} fold={narrow ? 6 : 14} off={data.github_off} />
        </div>
      </section>
    ),
    report: (
      <section>
        <Head title={t("today.head.report")} parts={report.parts}>
          <Link to="/reports">{t("today.allReports")}</Link>
        </Head>
        {report.shown.map((r) => (
          <ReportCard key={r.id} report={r} collapsible />
        ))}
      </section>
    ),
    daily: (
      <section>
        <Head title={t("today.head.daily")} parts={[t("days", { n: data.days.length })]} />
        <DailyTable days={data.days} today={data.today} />
      </section>
    ),
    year: (
      <section>
        <ContribCard
          counts={data.year}
          caption={t("today.mine365")}
          facts={<YearFactList facts={facts} all={data.year_all} repos={data.projects_total} />}
        />
      </section>
    ),
    week: (
      <section>
        <Head title={t("today.head.week")} parts={[weekLabel(data.week_activity, s.active7)]} />
        <WeekBars rows={data.week_activity} />
      </section>
    ),
    projects: (
      <section>
        <Head title={t("today.head.projects")} parts={[t("today.active7d"), String(tree.total)]}>
          <Link to="/projects">{t("today.allProjects", { n: data.projects_total })}</Link>
          <button
            type="button"
            className="td-toggle"
            aria-expanded={showProjects}
            aria-controls="td-projects"
            onClick={() => setShowProjects(!showProjects)}
          >
            {showProjects ? t("today.hide") : t("today.show")}
          </button>
        </Head>
        <div id="td-projects" hidden={!showProjects}>
          <ProjectsTable
            rows={tree.rows}
            expanded={tree.expanded}
            active={false}
            shown={tree.shown}
            onToggle={tree.toggle}
            launches={data.launches}
            launcherError={data.launcher_error}
          />
        </div>
      </section>
    ),
  };
  return (
    <div className="today">
      {error && <RefreshError error={error} retry={reload} />}
      {scan?.error && (
        <LongError
          text={t("today.scanFailed", { error: scan.error })}
          all={t("today.errorAll")}
          less={t("today.errorLess")}
        />
      )}
      {live.error && (
        <p className="err">
          {t("today.liveFailing", {
            error: live.error,
            when: live.at ? t("ago", { ago: ago(Math.floor(live.at / 1000)) }) : t("today.liveNever"),
          })}
        </p>
      )}
      {data.launcher_error && (
        <div className="flash bad">
          <i className="dot bad" />
          <span>{t("launcherDown", { error: data.launcher_error })}</span>
        </div>
      )}
      {custom.on && <CustomizeBar slots={custom.slots} names={names} />}
      {!custom.on && custom.slots.every((w) => w.hidden) && <p className="wg-empty">{shell("customize.allHidden")}</p>}
      <WidgetGrid slots={custom.slots} on={custom.on} names={names} weights={WEIGHTS}>
        {widgets}
      </WidgetGrid>
    </div>
  );
}
