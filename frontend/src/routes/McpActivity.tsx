// /settings/mcp-activity — MCP activity (card 823): what the MCP server answered, from its call log. The window's
// figures (calls · errors · refused · p95, the per-tool table: GET /api/mcp_calls/summary) over the calls themselves
// (GET /api/mcp_calls, newest first, filtered, "Older" pages). Filters and the window live in the URL, so a filtered
// view can be linked. Both read again every 15 s while the tab is visible. Tool / method / error / project names are
// data, rendered as text. A read that failed is said in words; an unknown figure is "—", never 0.
import { useState } from "react";
import { Link, useSearchParams } from "react-router-dom";
import { ApiError, apiGet, useResource } from "../api";
import { Select } from "../components/Select";
import { ErrorState, Loading, RefreshError } from "../components/States";
import { ago, at } from "../lib/format";
import {
  appendOlder,
  asOutcome,
  asScope,
  cardHref,
  errorCount,
  errorShare,
  errorTail,
  feedKey,
  filtered,
  filtersQuery,
  mergeFeed,
  ms,
  NO_FILTERS,
  num,
  OUTCOMES,
  parseFilters,
  REFRESH_MS,
  SCOPES,
  sortTools,
  subject,
  summaryKey,
  WINDOWS,
  type Call,
  type Feed,
  type Filters,
  type SortKey,
  type Summary,
} from "../lib/mcpActivity";
import { useNow } from "../lib/useNow";
import { locale } from "../vendor/agents_kanban";
import { useTitle } from "../lib/title";
import { t } from "../i18n/settings";

// a phone shows this many tools until "all N tools" is pressed (the desktop always shows every one)
const TOP_ON_PHONE = 5;

const windowLabel = (hours: number): string =>
  hours === 1 ? t("mcp.window1") : hours === 168 ? t("mcp.window168") : t("mcp.window24");

// the server's placeholders and error kinds are words of the catalogue; any other value is data, shown as it is
function known(v: string): string | null {
  switch (v) {
    case "(unknown)":
      return t("mcp.val.unknown");
    case "(batch)":
      return t("mcp.val.batch");
    case "(parse error)":
      return t("mcp.val.parseError");
    case "method_not_found":
      return t("mcp.err.method_not_found");
    case "invalid_params":
      return t("mcp.err.invalid_params");
    case "parse_error":
      return t("mcp.err.parse_error");
    case "batch_not_supported":
      return t("mcp.err.batch_not_supported");
    default:
      return null;
  }
}

function Tiles({ s, label }: { s: Summary | undefined; label: string }) {
  const loc = locale();
  const errors = s ? errorCount(s) : null;
  const share = s && errors !== null ? errorShare(errors, s.total, loc) : null;
  return (
    <dl className="mc-tiles" aria-label={label}>
      <div className="mc-tile">
        <dt>{t("mcp.tileCalls")}</dt>
        <dd>{s ? num(s.total, loc) : "—"}</dd>
      </div>
      <div className={`mc-tile${errors ? " bad" : ""}`}>
        <dt>{t("mcp.tileErrors")}</dt>
        <dd>
          {errors === null ? "—" : num(errors, loc)}
          {share && <small>{share}</small>}
        </dd>
      </div>
      <div className={`mc-tile${s?.by_outcome.refused ? " accent" : ""}`}>
        <dt>{t("mcp.tileRefused")}</dt>
        <dd>{s ? num(s.by_outcome.refused, loc) : "—"}</dd>
      </div>
      <div className="mc-tile" title={t("mcp.tileP95Title")}>
        <dt>{t("mcp.tileP95")}</dt>
        <dd>{ms(s?.p95_ms, loc)}</dd>
      </div>
    </dl>
  );
}

function Tools({ s, f, onTool }: { s: Summary; f: Filters; onTool: (tool: string) => void }) {
  const [key, setKey] = useState<SortKey>("calls");
  const [all, setAll] = useState(false); // a phone: the top TOP_ON_PHONE tools, or every one (not in the URL)
  const loc = locale();
  if (s.tools.length === 0) return <p className="muted mc-none">{t("mcp.noTools")}</p>;
  const head = (k: SortKey, label: string) => (
    <th scope="col" className="num" aria-sort={key === k ? "descending" : "none"}>
      <button type="button" className="mc-sort" title={t("mcp.sortBy", { key: label })} onClick={() => setKey(k)}>
        {label}
      </button>
    </th>
  );
  return (
    <>
      <table className={`mc-table mc-tools${all ? " all" : ""}`} aria-label={t("mcp.toolsHeading")}>
        <thead>
          <tr>
            <th scope="col">{t("mcp.colTool")}</th>
            {head("calls", t("mcp.colCalls"))}
            {head("errors", t("mcp.colErrors"))}
            <th scope="col" className="num mc-p50">
              {t("mcp.colP50")}
            </th>
            {head("p95_ms", t("mcp.colP95"))}
          </tr>
        </thead>
        <tbody>
          {sortTools(s.tools, key).map((r, i) => (
            <tr
              key={r.tool}
              className={`${f.tool === r.tool ? "on" : ""}${i >= TOP_ON_PHONE ? " mc-more" : ""}`.trim() || undefined}
            >
              <th scope="row">
                <button
                  type="button"
                  className="mc-tool mono"
                  aria-pressed={f.tool === r.tool}
                  title={t("mcp.filterByTool", { tool: known(r.tool) ?? r.tool })}
                  onClick={() => onTool(f.tool === r.tool ? "" : r.tool)}
                >
                  {known(r.tool) ?? r.tool}
                </button>
              </th>
              <td className="num" data-unit={t("mcp.unitCalls")}>
                {num(r.calls, loc)}
              </td>
              <td className={`num${r.errors ? " bad" : ""}`} data-unit={t("mcp.unitErrors")}>
                {num(r.errors, loc)}
              </td>
              <td className="num mc-p50">{ms(r.p50_ms, loc)}</td>
              <td className="num" data-pre={t("mcp.p95Short")} data-unit={t("mcp.unitMs")}>
                {ms(r.p95_ms, loc)}
              </td>
            </tr>
          ))}
        </tbody>
      </table>
      {s.tools.length > TOP_ON_PHONE && (
        <button type="button" className="btn small mc-tools-toggle" aria-expanded={all} onClick={() => setAll(!all)}>
          {all ? t("mcp.topTools", { n: TOP_ON_PHONE }) : t("mcp.allTools", { n: s.tools.length })}
        </button>
      )}
    </>
  );
}

// Cells carry their grid area (the phone lays a call out in two lines: time · scope · tool · card / outcome · error ·
// project · ms) and, for a figure, its unit (data-unit) — the desktop shows the column titles instead.
function Row({ c, nowMs }: { c: Call; nowMs: number }) {
  const href = cardHref(c);
  const secs = Math.floor(nowMs / 1000);
  const loc = locale();
  return (
    <tr>
      <td className="mc-time" data-area="time">
        <time dateTime={new Date(c.at * 1000).toISOString()} title={at(c.at)}>
          {t("common.ago", { ago: ago(c.at, Math.max(secs, c.at)) })}
        </time>
      </td>
      <td data-area="scope">
        <span className={`mc-chip scope-${c.scope}`}>{t(`mcp.scope.${c.scope}`)}</span>
      </td>
      <th scope="row" className="mono mc-subject" data-area="tool">
        {known(subject(c)) ?? subject(c)}
      </th>
      <td className="num" data-area="card">
        {c.card_id == null ? "" : href ? <Link to={href}>#{c.card_id}</Link> : <span>#{c.card_id}</span>}
      </td>
      <td data-area="outcome">
        <span className={`mc-chip o-${c.outcome}`} title={c.outcome === "started" ? t("mcp.startedTitle") : undefined}>
          {t(`mcp.outcome.${c.outcome}`)}
        </span>
      </td>
      <td className="mc-error" data-area="error">
        {c.error && <code title={c.error}>{known(c.error) ?? errorTail(c.error)}</code>}
      </td>
      <td className="mc-project" data-area="project" title={c.project ?? undefined}>
        {c.project ?? ""}
      </td>
      <td className="num" data-area="ms" data-unit={t("mcp.unitMs")}>
        {ms(c.duration_ms, loc)}
      </td>
    </tr>
  );
}

function FilterBar({
  f,
  tools,
  onChange,
}: {
  f: Filters;
  tools: string[];
  onChange: (next: Partial<Filters>) => void;
}) {
  const [card, setCard] = useState<{ from: string; text: string }>({ from: f.card, text: f.card });
  // the field follows the URL when it moves (a link, Clear filters), and holds what is typed until it is applied
  const text = card.from === f.card ? card.text : f.card;
  const apply = () => {
    const v = text.trim();
    if (v === f.card) return;
    if (v !== "" && !/^[1-9]\d{0,9}$/.test(v)) return;
    onChange({ card: v });
  };
  const options = f.tool && !tools.includes(f.tool) ? [f.tool, ...tools] : tools;
  return (
    <form
      className="mc-filters"
      onSubmit={(e) => {
        e.preventDefault();
        apply();
      }}
    >
      <div className="mc-field">
        <span id="mc-f-scope">{t("mcp.filterScope")}</span>
        <Select
          ariaLabelledBy="mc-f-scope"
          value={f.scope}
          onChange={(v) => onChange({ scope: asScope(v) })}
          options={[
            { value: "", label: t("mcp.filterAll") },
            ...SCOPES.map((sc) => ({ value: sc, label: t(`mcp.scope.${sc}`) })),
          ]}
        />
      </div>
      <div className="mc-field">
        <span id="mc-f-outcome">{t("mcp.filterOutcome")}</span>
        <Select
          ariaLabelledBy="mc-f-outcome"
          value={f.outcome}
          onChange={(v) => onChange({ outcome: asOutcome(v) })}
          options={[
            { value: "", label: t("mcp.filterAll") },
            ...OUTCOMES.map((o) => ({ value: o, label: t(`mcp.outcome.${o}`) })),
          ]}
        />
      </div>
      <div className="mc-field">
        <span id="mc-f-tool">{t("mcp.filterTool")}</span>
        <Select
          ariaLabelledBy="mc-f-tool"
          value={f.tool}
          onChange={(v) => onChange({ tool: v })}
          options={[
            { value: "", label: t("mcp.filterAll") },
            ...options.map((x) => ({ value: x, label: known(x) ?? x })),
          ]}
        />
      </div>
      <label>
        <span>{t("mcp.filterCard")}</span>
        <input
          inputMode="numeric"
          autoComplete="off"
          value={text}
          onChange={(e) => setCard({ from: f.card, text: e.target.value })}
          onBlur={apply}
        />
      </label>
      {filtered(f) && (
        <button type="button" className="btn small" onClick={() => onChange({ ...NO_FILTERS, hours: f.hours })}>
          {t("mcp.clearFilters")}
        </button>
      )}
    </form>
  );
}

export function McpActivity() {
  useTitle(t("mcp.tabTitle"));
  const [search, setSearch] = useSearchParams();
  const f = parseFilters(search);
  const nowMs = useNow(30_000);
  const summary = useResource<Summary>(summaryKey(f.hours), { every: REFRESH_MS });
  const firstKey = feedKey(f);
  const first = useResource<Feed>(firstKey, { every: REFRESH_MS });
  const [shown, setShown] = useState<{ key: string; src: Feed | undefined; feed: Feed | null }>({
    key: firstKey,
    src: undefined,
    feed: null,
  });
  const [older, setOlder] = useState<{ busy: boolean; error: string | null }>({ busy: false, error: null });

  // the shown rows follow the newest page: new rows on top, older pages already read kept (lib mergeFeed); other
  // filters start over (state adjusted while rendering)
  let view = shown;
  if (shown.key !== firstKey) view = { key: firstKey, src: undefined, feed: null };
  if (first.data && first.data !== view.src)
    view = { key: firstKey, src: first.data, feed: mergeFeed(view.feed, first.data) };
  if (view !== shown) setShown(view);

  const change = (next: Partial<Filters>) => {
    setOlder({ busy: false, error: null });
    setSearch(filtersQuery({ ...f, ...next }), { replace: true });
  };
  const refresh = () => void Promise.all([summary.reload(), first.reload()]);
  const loadOlder = async () => {
    const before = view.feed?.next_before;
    if (before == null) return;
    setOlder({ busy: true, error: null });
    try {
      const more = await apiGet<Feed>(feedKey(f, before));
      setShown((cur) => (cur.key === firstKey && cur.feed ? { ...cur, feed: appendOlder(cur.feed, more) } : cur));
      setOlder({ busy: false, error: null });
    } catch (e) {
      setOlder({ busy: false, error: e instanceof ApiError ? `${e.status} · ${e.message}` : String(e) });
    }
  };

  const s = summary.data;
  const feed = view.feed;
  // both reads failed with nothing to show (the server's database is down): ONE panel, one Retry for both
  const down = !s && summary.error && !feed && first.error ? summary.error : null;
  return (
    <div className="mc">
      <h1>{t("mcp.heading")}</h1>
      <p className="muted mc-meta mono">
        {s ? t("mcp.meta", { window: windowLabel(f.hours), n: s.retention_days }) : "—"}
      </p>
      <div className="mc-bar">
        <div className="mc-seg" role="group" aria-label={t("mcp.windowLabel")}>
          {WINDOWS.map((h) => (
            <button key={h} type="button" aria-pressed={f.hours === h} onClick={() => change({ hours: h })}>
              {windowLabel(h)}
            </button>
          ))}
        </div>
        <button type="button" className="btn small" disabled={summary.refreshing || first.refreshing} onClick={refresh}>
          {t("mcp.refresh")}
        </button>
      </div>

      {down ? (
        <ErrorState error={down} what={t("mcp.what")} retry={() => Promise.all([summary.reload(), first.reload()])} />
      ) : (
        <>
          <section className="mc-figures" aria-label={t("mcp.tileCalls")}>
            {summary.loading && <Loading what={t("mcp.what")} inline />}
            {!s && summary.error && <ErrorState error={summary.error} what={t("mcp.what")} retry={summary.reload} />}
            {s && summary.error && <RefreshError error={summary.error} retry={summary.reload} />}
            {(s || (!summary.loading && !summary.error)) && <Tiles s={s} label={windowLabel(f.hours)} />}
            {s && (
              <ul className="mc-scopes">
                {SCOPES.map((sc) => (
                  <li key={sc} className={`mc-chip scope-${sc}`}>
                    {t(`mcp.scope.${sc}`)} <b>{num(s.by_scope[sc], locale())}</b>
                  </li>
                ))}
              </ul>
            )}
          </section>

          {s && (
            <section className="card mc-card" aria-labelledby="mc-tools-h">
              <h2 id="mc-tools-h">{t("mcp.toolsHeading")}</h2>
              <Tools s={s} f={f} onTool={(tool) => change({ tool })} />
            </section>
          )}

          <section className="card mc-card" aria-labelledby="mc-feed-h">
            <h2 id="mc-feed-h">{t("mcp.feedHeading")}</h2>
            <FilterBar f={f} tools={s ? s.tools.map((r) => r.tool) : []} onChange={change} />
            {first.loading && <Loading what={t("mcp.what")} inline />}
            {!feed && first.error && <ErrorState error={first.error} what={t("mcp.what")} retry={first.reload} />}
            {feed && first.error && <RefreshError error={first.error} retry={first.reload} />}
            {feed && feed.calls.length === 0 && (
              <p className="muted mc-none" role="status">
                {filtered(f) ? t("mcp.emptyFiltered") : t("mcp.emptyWindow", { window: windowLabel(f.hours) })}
              </p>
            )}
            {feed && feed.calls.length > 0 && (
              <table className="mc-table mc-feed" aria-label={t("mcp.feedHeading")}>
                <thead>
                  <tr>
                    <th scope="col">{t("mcp.colTime")}</th>
                    <th scope="col">{t("mcp.colScope")}</th>
                    <th scope="col">{t("mcp.colTool")}</th>
                    <th scope="col" className="num">
                      {t("mcp.colCard")}
                    </th>
                    <th scope="col">{t("mcp.colOutcome")}</th>
                    <th scope="col">{t("mcp.colError")}</th>
                    <th scope="col">{t("mcp.colProject")}</th>
                    <th scope="col" className="num">
                      {t("mcp.colMs")}
                    </th>
                  </tr>
                </thead>
                <tbody>
                  {feed.calls.map((c) => (
                    <Row key={c.id} c={c} nowMs={nowMs} />
                  ))}
                </tbody>
              </table>
            )}
            {older.error && (
              <p className="flash bad" role="alert">
                <i className="dot bad" /> <span>{t("mcp.olderFailed", { detail: older.error })}</span>
              </p>
            )}
            {feed?.next_before != null && (
              <button type="button" className="btn mc-older" disabled={older.busy} onClick={() => void loadOlder()}>
                {older.busy ? t("mcp.loadingOlder") : t("mcp.older")}
              </button>
            )}
          </section>
        </>
      )}
    </div>
  );
}
