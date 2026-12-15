// /usage — Agent usage: what every agent session (and its subagents) spent. The window's figures (tiles, a
// stacked bar chart over time, a table by type / column / project / card / model: GET /api/usage/summary) over the
// activity itself (GET /api/usage, newest first, "Older" pages). Window, grouping, metric and filters live in the URL, so
// a view can be linked. Both read again every 30 s while the tab is visible. Type / project / column / model names are
// data, rendered as text. A read that failed is said in words; an unknown figure is "—", never 0.
import { useMemo, useRef, useState } from "react";
import { Link, useSearchParams } from "react-router-dom";
import { useResource } from "../api";
import { Select } from "../components/Select";
import { CopyChip } from "../components/Copy";
import { ErrorState, Loading, RefreshError } from "../components/States";
import { ago, at } from "../lib/format";
import {
  atLeast,
  axisTicks,
  badParams,
  barStep,
  bars,
  bucketLabel,
  cardHref,
  compact,
  entryKey,
  feedKey,
  filterOfKey,
  filtered,
  filtersQuery,
  full,
  GROUPS,
  keyLabel,
  latestBucket,
  METRICS,
  NO_FILTERS,
  OTHER,
  listState,
  nextLimit,
  heldFeed,
  feedScope,
  LIST_START,
  parseFilters,
  percent,
  readout,
  readView,
  REFRESH_MS,
  stacks,
  summaryKey,
  swatchColour,
  WINDOWS,
  type Entry,
  type Feed,
  type Filters,
  type Group,
  type Summary,
} from "../lib/agentUsage";
import { useNow } from "../lib/useNow";
import { locale } from "../vendor/agents_kanban";
import { useTitle } from "../lib/title";
import { t } from "../i18n/settings";

// the activity table's columns: time, type + session, project + card · column, model, four token counts, messages, tool calls
const CARD = /^[1-9]\d{0,9}$/;
const CHART_W = 720;
const CHART_H = 160;

const windowLabel = (hours: number): string =>
  hours === 168 ? t("usage.window168") : hours === 720 ? t("usage.window720") : t("usage.window24");

// the words of a group key: the server's `subagent` / `subagent:<role>` and the missing key are the catalogue's, any
// other value (an agent type, a project, a column name, a model) is data, shown as it is
function keyText(group: Group, key: string | number | null): string {
  if (key === OTHER) return t("usage.other");
  const l = keyLabel(group, key);
  if (l.kind === "none") return t("usage.noKey");
  if (l.kind === "subagent") return l.role ? t("usage.subagentRole", { role: l.role }) : t("usage.subagentUnknown");
  return l.text;
}

// A figure and its title: summed over rows some of which could not be read, it is "at least" (≥) and the title says
// how many minutes were not read; unknown stays "—".
function figure(
  v: number | null | undefined,
  unread: number,
  loc: string,
): { text: string; title: string | undefined } {
  const note = unread > 0 ? t("usage.unreadTitle", { n: unread }) : undefined;
  const whole = v == null ? undefined : full(v, loc);
  return { text: atLeast(compact(v, loc), unread), title: [whole, note].filter(Boolean).join(" · ") || undefined };
}

function Tiles({ s, label }: { s: Summary | undefined; label: string }) {
  const loc = locale();
  const tile = (name: string, v: number | null | undefined, unread = 0) => {
    const fig = figure(v, unread, loc);
    return (
      <div className="us-tile">
        <dt>{name}</dt>
        <dd title={fig.title}>{s ? fig.text : "—"}</dd>
      </div>
    );
  };
  return (
    <dl className="us-tiles" aria-label={label}>
      {tile(t("usage.tileOutput"), s?.totals.output, s?.totals.unread)}
      {tile(t("usage.tileInput"), s?.totals.input, s?.totals.unread)}
      {tile(t("usage.tileCacheRead"), s?.totals.cache_read, s?.totals.unread)}
      {tile(t("usage.tileCacheWrite"), s?.totals.cache_write, s?.totals.unread)}
      {tile(t("usage.tileSessions"), s?.totals.sessions)}
    </dl>
  );
}

// The stacked bars: one column per bucket (an hour up to 48 h, else a day), a stack per group. A column is reachable by
// pointer, touch and keyboard (Tab, then ←/→ or the Earlier / Later buttons) and what it holds is read out beneath the
// chart — the colours are never the only cue: the legend and the readout name each stack.
function Chart({ s, f }: { s: Summary; f: Filters }) {
  const loc = locale();
  const st = useMemo(
    () => stacks(s.series.groups, f.metric, s.series.rest),
    [s.series.groups, s.series.rest, f.metric],
  );
  const n = s.series.buckets.length;
  const [pick, setPick] = useState<number | null>(null);
  const bars$ = useRef<(SVGGElement | null)[]>([]);
  const sel = pick !== null && pick < n ? pick : latestBucket(st, n);
  const { bars: drawn, max } = bars(st, n, CHART_W, CHART_H);
  const seconds = s.series.bucket_seconds;
  const bucketName = seconds >= 86_400 ? t("usage.bucketDay") : t("usage.bucketHour");
  const metricName = t(`usage.metric.${f.metric}`);
  const when = (i: number) => bucketLabel(s.series.buckets[i]!, seconds, loc);
  const said = (i: number): string => {
    const parts = readout(st, i).map(
      (r) => `${keyText(s.group_by, st[r.stack]!.key)} ${atLeast(full(r.value, loc), st[r.stack]!.unread[i] ?? 0)}`,
    );
    return `${when(i)}: ${parts.length ? parts.join(", ") : t("usage.readoutNothing")}`;
  };
  const total = (k: number) => st[k]!.values.reduce<number | null>((a, v) => (v === null ? a : (a ?? 0) + v), null);
  const unreadOf = (k: number) => st[k]!.unread.reduce((a, v) => a + v, 0);
  const unreadNote = (n: number) => (n > 0 ? t("usage.unreadTitle", { n }) : undefined);
  const ticks = axisTicks(n);
  const move = (by: number) => setPick(Math.min(n - 1, Math.max(0, sel + by)));
  if (n === 0) return null;
  return (
    <>
      <div className="us-plot">
        <div className="us-yaxis" aria-hidden="true">
          <span>{compact(max, loc)}</span>
          <span>0</span>
        </div>
        <div className="us-plotbody">
          <svg
            className="us-chart"
            viewBox={`0 0 ${CHART_W} ${CHART_H}`}
            preserveAspectRatio="none"
            role="group"
            aria-label={t("usage.chartLabel", {
              metric: metricName,
              bucket: bucketName,
              group: t(`usage.group.${s.group_by}`),
            })}
          >
            {drawn.map((b, i) => (
              <g
                key={i}
                className={`us-bar${i === sel ? " on" : ""}`}
                ref={(el) => {
                  bars$.current[i] = el;
                }}
                tabIndex={i === sel ? 0 : -1}
                role="img"
                aria-label={said(i)}
                onFocus={() => setPick(i)}
                onMouseEnter={() => setPick(i)}
                onClick={() => setPick(i)}
                onKeyDown={(e) => {
                  const to = barStep(sel, e.key, n);
                  if (to === null) return;
                  e.preventDefault();
                  setPick(to);
                  bars$.current[to]?.focus();
                }}
              >
                <rect className="us-hit" x={b.x - 1} y={0} width={b.width + 2} height={CHART_H} />
                {b.segments.map((g) => (
                  <rect
                    key={g.stack}
                    className={`us-seg ${swatchColour(st[g.stack]!.swatch)}`}
                    x={b.x}
                    y={g.y}
                    width={b.width}
                    height={g.height}
                  />
                ))}
              </g>
            ))}
          </svg>
          <div className="us-xaxis" aria-hidden="true">
            {ticks.map((i) => (
              <span
                key={i}
                className={`us-tick${i === 0 ? " first" : i === n - 1 ? " last" : ""}`}
                style={i === 0 || i === n - 1 ? undefined : { left: `${((i + 0.5) / n) * 100}%` }}
              >
                {when(i)}
              </span>
            ))}
          </div>
        </div>
      </div>
      <p className="muted us-peak mono">{t("usage.peak", { value: compact(max, loc), bucket: bucketName })}</p>
      <ul className="us-legend">
        {st.map((x, k) => (
          <li key={String(x.key)}>
            <i className={`us-sw ${swatchColour(x.swatch)}`} aria-hidden="true" />{" "}
            <span className="us-legend-key">{keyText(s.group_by, x.key)}</span>{" "}
            <b title={figure(total(k), unreadOf(k), loc).title}>{figure(total(k), unreadOf(k), loc).text}</b>
          </li>
        ))}
      </ul>
      <div className="us-readout">
        <button type="button" className="btn small" disabled={sel <= 0} onClick={() => move(-1)}>
          {t("usage.prev")}
        </button>
        <p role="status" aria-live="polite">
          <b>{when(sel)}</b>
          {readout(st, sel).length === 0 ? (
            <span className="muted"> · {t("usage.readoutNothing")}</span>
          ) : (
            readout(st, sel).map((r) => (
              <span key={r.stack} className="us-readout-item">
                <i className={`us-sw ${swatchColour(st[r.stack]!.swatch)}`} aria-hidden="true" />{" "}
                {keyText(s.group_by, st[r.stack]!.key)}{" "}
                <b title={unreadNote(st[r.stack]!.unread[sel] ?? 0)}>
                  {r.value === null
                    ? t("usage.readoutUnknown")
                    : atLeast(full(r.value, loc), st[r.stack]!.unread[sel] ?? 0)}
                </b>
              </span>
            ))
          )}
        </p>
        <button type="button" className="btn small" disabled={sel >= n - 1} onClick={() => move(1)}>
          {t("usage.next")}
        </button>
      </div>
    </>
  );
}

function Groups({ s, f, onFilter }: { s: Summary; f: Filters; onFilter: (next: Partial<Filters>) => void }) {
  const loc = locale();
  const cell = (v: number | null, unread: number, unit?: string, opt = false) => {
    const fig = figure(v, unread, loc);
    return (
      <td className={opt ? "num us-opt" : "num"} data-unit={unit} title={fig.title}>
        {fig.text}
      </td>
    );
  };
  // the share is of the output that was read: marked ~ when any group had minutes that could not be read
  const approx = s.groups.some((g) => g.unread > 0);
  return (
    <>
      <table
        className="us-table us-groups"
        aria-label={t("usage.groupsHeading", { group: t(`usage.group.${s.group_by}`) })}
      >
        <thead>
          <tr>
            <th scope="col">{t(`usage.group.${s.group_by}`)}</th>
            <th scope="col" className="num">
              {t("usage.colOutput")}
            </th>
            <th scope="col" className="num">
              {t("usage.colInput")}
            </th>
            <th scope="col" className="num us-opt">
              {t("usage.colCacheRead")}
            </th>
            <th scope="col" className="num us-opt">
              {t("usage.colCacheWrite")}
            </th>
            <th scope="col" className="num us-opt">
              {t("usage.colMessages")}
            </th>
            <th scope="col" className="num us-opt">
              {t("usage.colToolCalls")}
            </th>
            <th scope="col" className="num">
              {t("usage.colSessions")}
            </th>
            <th scope="col" className="us-sharecol">
              {t("usage.colShare")}
            </th>
          </tr>
        </thead>
        <tbody>
          {s.groups.map((g) => {
            const next = filterOfKey(s.group_by, g.key);
            const on = next !== null && f[s.group_by] === String(g.key);
            const label = keyText(s.group_by, g.key);
            return (
              <tr key={String(g.key)} className={on ? "on" : undefined}>
                <th scope="row">
                  {next ? (
                    <button
                      type="button"
                      className="us-key"
                      aria-pressed={on}
                      title={t("usage.filterByKey", { key: label })}
                      onClick={() => onFilter(on ? { [s.group_by]: "" } : next)}
                    >
                      {label}
                    </button>
                  ) : (
                    <span className="muted">{label}</span>
                  )}
                </th>
                {cell(g.output, g.unread, t("usage.unitOut"))}
                {cell(g.input, g.unread, t("usage.unitIn"))}
                {cell(g.cache_read, g.unread, t("usage.unitCacheRead"), true)}
                {cell(g.cache_write, g.unread, t("usage.unitCacheWrite"), true)}
                {cell(g.messages, g.unread, t("usage.colMessages"), true)}
                {cell(g.tool_calls, g.unread, t("usage.colToolCalls"), true)}
                <td className="num" data-unit={t("usage.colSessions")}>
                  {full(g.sessions, loc)}
                </td>
                <td className="us-sharecol" title={approx ? t("usage.shareApprox") : undefined}>
                  <span className="us-share" aria-hidden="true">
                    <span style={{ width: `${Math.round((g.share ?? 0) * 100)}%` }} />
                  </span>
                  <span className="us-share-n">
                    {g.share != null && approx ? "~" : ""}
                    {percent(g.share, loc)}
                  </span>
                </td>
              </tr>
            );
          })}
        </tbody>
      </table>
      {s.more > 0 && <p className="muted us-more">{t("usage.moreGroups", { n: s.more })}</p>}
    </>
  );
}

// Two lines a cell: time | type with the session below | project with "#card · column" below | model | the four counts |
// messages | tool calls. Session, project, column and model stay on one line each (ellipsis, the whole in the title).
// Cells carry their grid area: the phone lays an entry out in blocks and each count carries its unit (data-unit) — the
// desktop shows the column titles instead.
function Row({ e, nowMs }: { e: Entry; nowMs: number }) {
  const href = cardHref(e);
  const secs = Math.floor(nowMs / 1000);
  const loc = locale();
  const count = (v: number | null, unit: string, area: string) => {
    const fig = figure(v, e.unread, loc);
    return (
      <td className="num" data-area={area} data-unit={unit} title={fig.title}>
        {fig.text}
      </td>
    );
  };
  const card = e.card == null ? null : href ? <Link to={href}>#{e.card}</Link> : <span>#{e.card}</span>;
  return (
    <tr>
      <td className="us-time" data-area="time">
        <time dateTime={new Date(e.last_at * 1000).toISOString()} title={`${at(e.first_at)} → ${at(e.last_at)}`}>
          {t("common.ago", { ago: ago(e.last_at, Math.max(secs, e.last_at)) })}
        </time>
      </td>
      <th scope="row" className="us-type" data-area="type">
        <span className="us-chip">{keyText("type", e.type)}</span>
        <span className="us-l2 mono us-sess">
          <span className="us-sess-name" title={[e.session, e.session_id].filter(Boolean).join(" · ")}>
            <bdi dir="ltr">{e.session ?? "—"}</bdi>
          </span>
          <CopyChip text={e.session_id} className="us-copy" title={t("usage.copySession")}>
            <span aria-hidden="true">⧉</span>
          </CopyChip>
        </span>
      </th>
      <td className="us-project" data-area="project" title={e.project ?? undefined}>
        <span className="us-l1" title={e.project ?? undefined}>
          {e.project ?? "—"}
        </span>
        <span className="us-l2">
          {card ?? <span className="us-nocard">{t("usage.noCard")}</span>}
          {e.column && (
            <>
              {" · "}
              <span title={e.column}>{e.column}</span>
            </>
          )}
        </span>
      </td>
      <td className="mono us-model" data-area="model" title={e.model}>
        {e.model}
      </td>
      {count(e.output, t("usage.unitOut"), "out")}
      {count(e.input, t("usage.unitIn"), "in")}
      {count(e.cache_read, t("usage.unitCacheRead"), "cr")}
      {count(e.cache_write, t("usage.unitCacheWrite"), "cw")}
      {count(e.messages, t("usage.colMessages"), "msg")}
      {count(e.tool_calls, t("usage.colToolCalls"), "tc")}
    </tr>
  );
}

function FilterBar({
  f,
  s,
  onChange,
}: {
  f: Filters;
  s: Summary | undefined;
  onChange: (next: Partial<Filters>) => void;
}) {
  const [card, setCard] = useState<{ from: string; text: string }>({ from: f.card, text: f.card });
  // the field follows the URL when it moves (a link, Clear filters), and holds what is typed until it is applied
  const text = card.from === f.card ? card.text : f.card;
  const bad = text.trim() !== "" && !CARD.test(text.trim());
  const apply = () => {
    const v = text.trim();
    if (v === f.card) return;
    if (v !== "" && !CARD.test(v)) return;
    onChange({ card: v });
  };
  // the values the window holds, and the one chosen even when the window no longer holds it
  const list = (present: string[] | undefined, chosen: string) =>
    chosen && !(present ?? []).includes(chosen) ? [chosen, ...(present ?? [])] : (present ?? []);
  const select = (
    id: string,
    label: string,
    key: "type" | "project" | "column" | "model",
    values: string[],
    name: (v: string) => string,
  ) => (
    <div className="us-field">
      <span id={`us-f-${id}`}>{label}</span>
      <Select
        ariaLabelledBy={`us-f-${id}`}
        value={f[key]}
        onChange={(v) => onChange({ [key]: v })}
        options={[
          { value: "", label: t("usage.filterAll") },
          ...list(values, f[key]).map((v) => ({ value: v, label: name(v) })),
        ]}
      />
    </div>
  );
  return (
    <form
      className="us-filters"
      onSubmit={(e) => {
        e.preventDefault();
        apply();
      }}
    >
      {select("type", t("usage.filterType"), "type", s?.filters.types ?? [], (v) => keyText("type", v))}
      {select("project", t("usage.filterProject"), "project", s?.filters.projects ?? [], (v) => v)}
      {select("column", t("usage.filterColumn"), "column", s?.filters.columns ?? [], (v) => v)}
      {select("model", t("usage.filterModel"), "model", s?.filters.models ?? [], (v) => v)}
      <label>
        <span>{t("usage.filterCard")}</span>
        <input
          inputMode="numeric"
          autoComplete="off"
          placeholder={t("usage.cardPlaceholder")}
          value={text}
          onChange={(e) => setCard({ from: f.card, text: e.target.value })}
          onBlur={apply}
          aria-invalid={bad}
          aria-describedby={bad ? "us-card-bad" : undefined}
        />
        {bad && (
          <span id="us-card-bad" className="us-invalid" role="alert">
            {t("usage.cardInvalid")}
          </span>
        )}
      </label>
      {filtered(f) && (
        <button
          type="button"
          className="btn small"
          onClick={() => onChange({ ...NO_FILTERS, hours: f.hours, group: f.group, metric: f.metric })}
        >
          {t("usage.clearFilters")}
        </button>
      )}
    </form>
  );
}

export function AgentUsage() {
  useTitle(t("usage.tabTitle"));
  const [search, setSearch] = useSearchParams();
  const f = parseFilters(search);
  const nowMs = useNow(30_000);
  const bad = badParams(search);
  const summary = useResource<Summary>(bad.length ? null : summaryKey(f), { every: REFRESH_MS });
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

  const change = (next: Partial<Filters>) => setSearch(filtersQuery({ ...f, ...next }), { replace: true });
  const refresh = () => void Promise.all([summary.reload(), list.reload()]);

  const s = summary.data;
  const down = !s && summary.error && !feed && list.error ? summary.error : null;
  const read = readView(s?.read);
  const readOkAt = read.state === "never" ? null : read.okAt;
  const agoText = (ts: number) => t("common.ago", { ago: ago(ts, Math.max(Math.floor(nowMs / 1000), ts)) });
  const more = feed ? listState(feed.entries.length, feed.total, limit) : "all";
  const none = s && s.groups.length === 0;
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
      <h1>{t("usage.heading")}</h1>
      <p className="muted us-meta mono">
        {s
          ? `${t("usage.meta", { window: windowLabel(f.hours), n: s.retention_days })} · ${
              readOkAt === null ? t("usage.readNever") : t("usage.readAgo", { when: agoText(readOkAt) })
            }`
          : "—"}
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
        <div className="us-ctl">
          <span id="us-ctl-window" className="us-ctl-label">
            {t("usage.windowLabel")}
          </span>
          <div className="us-seg-ctl" role="group" aria-labelledby="us-ctl-window">
            {WINDOWS.map((h) => (
              <button key={h} type="button" aria-pressed={f.hours === h} onClick={() => change({ hours: h })}>
                {windowLabel(h)}
              </button>
            ))}
          </div>
        </div>
        <div className="us-ctl">
          <span id="us-ctl-group" className="us-ctl-label">
            {t("usage.groupLabel")}
          </span>
          <div className="us-seg-ctl" role="group" aria-labelledby="us-ctl-group">
            {GROUPS.map((g) => (
              <button key={g} type="button" aria-pressed={f.group === g} onClick={() => change({ group: g })}>
                {t(`usage.group.${g}`)}
              </button>
            ))}
          </div>
        </div>
        <button type="button" className="btn small" disabled={summary.refreshing || list.refreshing} onClick={refresh}>
          {t("usage.refresh")}
        </button>
      </div>

      {down ? (
        <ErrorState error={down} what={t("usage.what")} retry={() => Promise.all([summary.reload(), list.reload()])} />
      ) : (
        <>
          <FilterBar f={f} s={s} onChange={change} />
          {summary.loading && <Loading what={t("usage.what")} inline />}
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
          {(s || (!summary.loading && !summary.error)) && <Tiles s={s} label={windowLabel(f.hours)} />}
          {s && s.totals.unread > 0 && (
            <p className="muted us-unread-note" role="note">
              {t("usage.unreadNote", { n: s.totals.unread })}
            </p>
          )}

          {none ? (
            <p className="muted us-none" role="status">
              {filtered(f) ? t("usage.emptyFiltered") : t("usage.emptyWindow", { window: windowLabel(f.hours) })}
            </p>
          ) : (
            s && (
              <>
                <section className="card us-card" aria-labelledby="us-chart-h">
                  <h2 id="us-chart-h">{t("usage.chartHeading")}</h2>
                  <div className="us-seg-ctl" role="group" aria-label={t("usage.metricLabel")}>
                    {METRICS.map((m) => (
                      <button key={m} type="button" aria-pressed={f.metric === m} onClick={() => change({ metric: m })}>
                        {t(`usage.metric.${m}`)}
                      </button>
                    ))}
                  </div>
                  <Chart s={s} f={f} />
                </section>
                <section className="card us-card" aria-labelledby="us-groups-h">
                  <h2 id="us-groups-h">{t("usage.groupsHeading", { group: t(`usage.group.${s.group_by}`) })}</h2>
                  <Groups s={s} f={f} onFilter={change} />
                </section>
              </>
            )
          )}

          {!(none && feedEmpty) && (
            <section className="card us-card" aria-labelledby="us-feed-h">
              <h2 id="us-feed-h">{t("usage.feedHeading")}</h2>
              {feedEmpty && (
                <p className="muted us-none" role="status">
                  {filtered(f) ? t("usage.emptyFiltered") : t("usage.emptyWindow", { window: windowLabel(f.hours) })}
                </p>
              )}
              {!feedEmpty && (
                <table className="us-table us-feed" aria-label={t("usage.feedHeading")}>
                  <thead>
                    <tr>
                      <th scope="col" className="us-c-time">
                        {t("usage.colTime")}
                      </th>
                      <th scope="col">
                        {t("usage.colType")} · {t("usage.colSession")}
                      </th>
                      <th scope="col" className="us-c-project">
                        {t("usage.colProject")} · {t("usage.colCard")} · {t("usage.colColumn")}
                      </th>
                      <th scope="col" className="us-c-model">
                        {t("usage.colModel")}
                      </th>
                      <th scope="col" className="num us-c-num">
                        {t("usage.colOutput")}
                      </th>
                      <th scope="col" className="num us-c-num">
                        {t("usage.colInput")}
                      </th>
                      <th scope="col" className="num us-c-num">
                        {t("usage.colCacheRead")}
                      </th>
                      <th scope="col" className="num us-c-num">
                        {t("usage.colCacheWrite")}
                      </th>
                      <th scope="col" className="num us-c-num">
                        {t("usage.colMessages")}
                      </th>
                      <th scope="col" className="num us-c-num">
                        {t("usage.colToolCalls")}
                      </th>
                    </tr>
                  </thead>
                  <tbody>
                    {feed?.entries.map((e) => (
                      <Row key={entryKey(e)} e={e} nowMs={nowMs} />
                    ))}
                  </tbody>
                </table>
              )}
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
