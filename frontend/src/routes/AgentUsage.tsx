// /usage — Agent usage: what every agent session (and its subagents) spent. The window's figures
// (tiles, a stacked bar chart over time, a table by type / column / project / card / model / session: GET
// /api/usage/summary) over the activity itself (GET /api/usage, "Older" pages), and both as files (GET
// /api/usage/export). Window, grouping, metric, order and filters live in the URL, so a view can be linked. Both read
// again every 30 s while the tab is visible. Type / project / column / model / session names and card titles are data,
// rendered as text. A read that failed is said in words; an unknown figure is "—", never 0.
import { useState } from "react";
import { useSearchParams } from "react-router-dom";
import { useResource } from "../api";
import { Chart } from "../components/usage/Chart";
import { ExportMenu } from "../components/usage/ExportMenu";
import { FeedTable } from "../components/usage/Feed";
import { FilterBar } from "../components/usage/Filters";
import { Groups } from "../components/usage/Groups";
import { Segmented } from "../components/usage/Segmented";
import { Tiles } from "../components/usage/Tiles";
import { Windows } from "../components/usage/Windows";
import { columnName, emptyWindow, windowLabel } from "../components/usage/words";
import { ErrorState, Loading, RefreshError } from "../components/States";
import { ago } from "../lib/format";
import {
  badParams,
  dayOf,
  drill,
  feedKey,
  filtered,
  filtersQuery,
  GROUPS,
  METRICS,
  ORDERS,
  listState,
  META_ROOM,
  nextLimit,
  heldFeed,
  heldSummary,
  summaryScope,
  feedScope,
  LIST_START,
  parseFilters,
  readView,
  REFRESH_MS,
  summaryKey,
  type Feed,
  type Filters,
  tellApart,
  type Summary,
} from "../lib/agentUsage";
import { useNow } from "../lib/useNow";
import { useTitle } from "../lib/title";
import { t } from "../i18n/settings";

export function AgentUsage() {
  useTitle(t("usage.tabTitle"));
  const [search, setSearch] = useSearchParams();
  const f = parseFilters(search);
  const nowMs = useNow(30_000);
  const bad = badParams(search);
  const summary = useResource<Summary>(bad.length ? null : summaryKey(f), { every: REFRESH_MS });
  // the figures stay on screen while another metric's ranking loads (state adjusted while rendering)
  const figures = summaryScope(f);
  const [last, setLast] = useState<{ scope: string; summary: Summary } | null>(null);
  const [drawn, setDrawn] = useState(false); // the first figures were in or refused once
  if (summary.data && last?.summary !== summary.data) setLast({ scope: figures, summary: summary.data });
  const answer = heldSummary(summary.data, !!summary.error, last, figures);
  const held = !!answer && !summary.data;
  // how long the activity list is: it starts over with other filters (state adjusted while rendering)
  const scope = feedScope(f);
  const [open, setOpen] = useState<{ scope: string; limit: number }>({ scope, limit: LIST_START });
  const limit = open.scope === scope ? open.limit : LIST_START;
  if (open.scope !== scope) setOpen({ scope, limit: LIST_START });
  const list = useResource<Feed>(bad.length ? null : feedKey(f, limit), { every: REFRESH_MS });
  // the rows shown stay on screen while a longer list loads, and when its refresh fails
  const [kept, setKept] = useState<{ scope: string; feed: Feed } | null>(null);
  if (list.data && kept?.feed !== list.data) setKept({ scope, feed: list.data });
  const feed = heldFeed(list.data, kept, scope);

  const change = (next: Partial<Filters>) => setSearch(filtersQuery(drill(f, next)), { replace: true });
  // a zoom is a place to come back from: it is pushed, every other change replaces the entry
  const zoom = (day: string) => setSearch(filtersQuery({ ...f, from: day, to: day }));
  const refresh = () => void Promise.all([summary.reload(), list.reload()]);

  const s = answer && tellApart(answer);
  // the chart and the table say the metric they are ranked by: a held answer keeps its own until the new one lands
  const ranked = s ? { ...f, metric: s.metric } : f;
  const down = !s && summary.error && !feed && list.error ? summary.error : null;
  const read = readView(s?.read);
  const readOkAt = read.state === "never" ? null : read.okAt;
  const agoText = (ts: number) => t("common.ago", { ago: ago(ts, Math.max(Math.floor(nowMs / 1000), ts)) });
  // the line under the title: the window, the history kept, the first record, the last read
  const metaLine = (about: Pick<Summary, "retention_days" | "first_at">, okAt: number | null) =>
    [
      f.from
        ? t("usage.metaRange", { from: f.from, to: f.to, n: about.retention_days })
        : t("usage.meta", { window: windowLabel(f.hours), n: about.retention_days }),
      about.first_at === null ? null : t("usage.firstRecord", { date: dayOf(about.first_at) }),
      okAt === null ? t("usage.readNever") : t("usage.readAgo", { when: agoText(okAt) }),
    ]
      .filter(Boolean)
      .join(" · ");
  // … and its room while no figures are in: the same sentence over the last answer's values (another window's or
  // filter's — the same lengths), or over stand-ins before the first one. It is never drawn: it keeps the line as tall
  // as it will be, so the controls under it stay where they are when the figures land.
  const before = last && readView(last.summary.read);
  const metaRoom = last
    ? metaLine(last.summary, !before || before.state === "never" ? null : before.okAt)
    : metaLine(META_ROOM, Math.floor(nowMs / 1000) - META_ROOM.read_ago_s);
  const more = feed ? listState(feed.entries.length, feed.total, limit) : "all";
  const none = s && s.groups.length === 0;
  // The page is drawn top-down, never pushed down: the feed waits for the figures above it (in, or refused) — on the
  // first load and after a change of the filters alike — and the filters, whose choices come with the figures, wait
  // for the first ones only (they stay while later ones load).
  const settled = !!s || !summary.loading;
  if (settled && !drawn) setDrawn(true);
  const oneProject = f.project !== "";
  const sessionName =
    feed?.entries.find((e) => e.session_id === f.session)?.session ??
    (s?.group_by === "session" ? (s.groups.find((g) => g.key === f.session)?.label ?? null) : null);
  const feedEmpty = !!feed && feed.entries.length === 0;
  if (bad.length > 0) {
    return (
      <div className="us">
        <h1>{t("usage.heading")}</h1>
        <div className="flash bad us-badaddr" role="alert">
          <i className="dot bad" />
          <div>
            <p>{t("usage.badHeading")}</p>
            <ul>
              {bad.map((b) => (
                <li key={b.name}>
                  <code>{t("usage.badParam", { name: b.name, value: b.value })}</code>
                </li>
              ))}
            </ul>
            <button
              type="button"
              className="btn small"
              onClick={() => setSearch(new URLSearchParams(), { replace: true })}
            >
              {t("usage.resetView")}
            </button>
          </div>
        </div>
      </div>
    );
  }
  return (
    <div className="us">
      <div className="us-head">
        <h1>{t("usage.heading")}</h1>
        <ExportMenu f={f}>
          <button
            type="button"
            className="btn small"
            disabled={summary.refreshing || list.refreshing}
            onClick={refresh}
          >
            {t("usage.refresh")}
          </button>
        </ExportMenu>
      </div>
      <p className="muted us-meta mono">
        {s ? (
          metaLine(s, readOkAt)
        ) : (
          <>
            <span className="us-meta-none">—</span>
            <span className="us-meta-room" aria-hidden="true">
              {metaRoom}
            </span>
          </>
        )}
      </p>
      {read.state === "failed" && (
        <div className="flash bad us-readfail" role="alert">
          <i className="dot bad" />
          <span>
            {read.okAt === null
              ? t("usage.readFailedNever", { when: agoText(read.lastAt), error: read.error })
              : t("usage.readFailed", { when: agoText(read.lastAt), okWhen: agoText(read.okAt), error: read.error })}
          </span>
        </div>
      )}
      <div className="us-bar-row">
        <Windows f={f} onChange={change} />
        <div className="us-ctl">
          <span id="us-ctl-group" className="us-ctl-label">
            {t("usage.groupLabel")}
          </span>
          <Segmented value={f.group} labelledBy="us-ctl-group">
            {GROUPS.map((g) => (
              <button key={g} type="button" aria-pressed={f.group === g} onClick={() => change({ group: g })}>
                {t(`usage.group.${g}`)}
              </button>
            ))}
          </Segmented>
        </div>
      </div>

      {down ? (
        <ErrorState error={down} what={t("usage.what")} retry={() => Promise.all([summary.reload(), list.reload()])} />
      ) : (
        <>
          {(drawn || settled) && <FilterBar f={f} s={s} sessionName={sessionName} onChange={change} />}
          {summary.loading && !s && <Loading what={t("usage.what")} inline />}
          {!s && summary.error && <ErrorState error={summary.error} what={t("usage.what")} retry={summary.reload} />}
          {s && summary.error && <RefreshError error={summary.error} retry={summary.reload} />}
          {s?.unmeasured && s.unmeasured.length > 0 && (
            <ul className="us-unmeasured" aria-label={t("usage.unmeasuredHeading")}>
              {s.unmeasured.map((u) => (
                <li key={u.launcher}>
                  <span className="us-chip dashed">{t("usage.unmeasuredHeading")}</span>{" "}
                  {t("usage.unmeasuredLine", { launcher: u.launcher, n: u.sessions })}
                </li>
              ))}
            </ul>
          )}
          {(s || (!summary.loading && !summary.error)) && (
            <Tiles s={s} label={f.from ? `${f.from} – ${f.to}` : windowLabel(f.hours)} />
          )}
          {s && s.totals.unread > 0 && (
            <p className="muted us-unread-note" role="note">
              {t("usage.unreadNote", { n: s.totals.unread })}
            </p>
          )}

          {none ? (
            <p className="muted us-none" role="status">
              {filtered(f) ? t("usage.emptyFiltered") : emptyWindow(f)}
            </p>
          ) : (
            s && (
              <>
                <section className="card us-card" aria-labelledby="us-chart-h" aria-busy={held}>
                  <h2 id="us-chart-h">{t("usage.chartHeading")}</h2>
                  <Segmented value={f.metric} label={t("usage.metricLabel")}>
                    {METRICS.map((m) => (
                      <button key={m} type="button" aria-pressed={f.metric === m} onClick={() => change({ metric: m })}>
                        {t(`usage.metric.${m}`)}
                      </button>
                    ))}
                  </Segmented>
                  <Chart s={s} f={ranked} onZoom={zoom} />
                </section>
                <section className="card us-card" aria-labelledby="us-groups-h" aria-busy={held}>
                  <h2 id="us-groups-h">{t("usage.groupsHeading", { group: t(`usage.group.${s.group_by}`) })}</h2>
                  <Groups s={s} f={ranked} onFilter={change} />
                </section>
              </>
            )
          )}

          {settled && !(none && feedEmpty) && (
            <section className="card us-card" aria-labelledby="us-feed-h">
              <h2 id="us-feed-h">{t("usage.feedHeading")}</h2>
              <Segmented value={f.order} label={t("usage.order")}>
                {ORDERS.map((o) => (
                  <button key={o} type="button" aria-pressed={f.order === o} onClick={() => change({ order: o })}>
                    {o === "recent" ? t("usage.orderRecent") : t("usage.orderTop", { metric: columnName(f.metric) })}
                  </button>
                ))}
              </Segmented>
              {feedEmpty && (
                <p className="muted us-none" role="status">
                  {filtered(f) ? t("usage.emptyFiltered") : emptyWindow(f)}
                </p>
              )}
              {!feedEmpty && <FeedTable entries={feed?.entries ?? []} nowMs={nowMs} oneProject={oneProject} />}
              {!feed && list.loading && <Loading what={t("usage.what")} inline />}
              {!feed && list.error && <ErrorState error={list.error} what={t("usage.what")} retry={list.reload} />}
              {feed && list.error && <RefreshError error={list.error} retry={list.reload} />}
              {feed && feed.entries.length > 0 && (
                <div className="us-foot">
                  <span className="muted mono">
                    {t("usage.countOf", { shown: feed.entries.length, total: feed.total })}
                  </span>
                  {more === "more" && (
                    <button
                      type="button"
                      className="btn us-older"
                      onClick={() => setOpen({ scope, limit: nextLimit(limit) })}
                    >
                      {t("usage.older")}
                    </button>
                  )}
                  {more === "capped" && <span className="muted">{t("usage.capped", { n: feed.entries.length })}</span>}
                </div>
              )}
            </section>
          )}
        </>
      )}
    </div>
  );
}
