// The table by group: a count's column header sorts the groups by it (the server ranks), a row's name filters to it.
import { Link } from "react-router-dom";
import {
  cardHref,
  clearKey,
  filterOfKey,
  full,
  keyChosen,
  METRICS,
  percent,
  regroupChoices,
  type Filters,
  type GroupRow,
  type Metric,
  type Summary,
} from "../../lib/agentUsage";
import { locale } from "../../vendor/agents_kanban";
import { t } from "../../i18n/settings";
import { columnName, figure, groupText, metricName } from "./words";

const UNITS: Record<Metric, (n: number) => string> = {
  output: () => t("usage.unitOut"),
  input: () => t("usage.unitIn"),
  cache_read: () => t("usage.unitCacheRead"),
  cache_write: () => t("usage.unitCacheWrite"),
  messages: (n) => t("usage.unitMessages", { n }),
  tool_calls: (n) => t("usage.unitToolCalls", { n }),
};

function Name({ s, f, g, onFilter }: { s: Summary; f: Filters; g: GroupRow; onFilter: (n: Partial<Filters>) => void }) {
  const label = groupText(s.group_by, g.key, g);
  const next = filterOfKey(f, s.group_by, g.key);
  const on = keyChosen(f, s.group_by, g.key);
  const href =
    s.group_by === "card" && typeof g.key === "number" ? cardHref({ card: g.key, project: g.project ?? null }) : null;
  const title = s.group_by === "session" && g.key !== null ? `${label} · ${g.key}` : label;
  const clip = g.tag ? (
    <span className="us-tagged">
      <span className="us-clip">{g.name}</span>
      <span className="us-tag">{g.tag}</span>
    </span>
  ) : (
    <span className="us-clip">{label}</span>
  );
  if (!next) return <span className="muted">{clip}</span>;
  return (
    <span className="us-name">
      <button
        type="button"
        className={`us-key${g.key === null ? " muted" : ""}`}
        aria-pressed={on}
        title={`${t("usage.filterByKey", { key: title })}`}
        onClick={() => onFilter(on ? clearKey(f, s.group_by) : next)}
      >
        {clip}
      </button>
      {href && (
        <Link
          className="us-open"
          to={href}
          title={t("usage.openCard", { n: g.key! })}
          aria-label={t("usage.openCard", { n: g.key! })}
        >
          ↗
        </Link>
      )}
    </span>
  );
}

export function Groups({ s, f, onFilter }: { s: Summary; f: Filters; onFilter: (next: Partial<Filters>) => void }) {
  const loc = locale();
  // the share is of the figure that was read: marked ~ when any group had minutes that could not be read
  const approx = s.groups.some((g) => g.unread > 0);
  const share = t("usage.shareOf", { metric: metricName(s.metric) });
  const onward = regroupChoices(f);
  // a group that is one session would always count 1
  const counted = s.group_by !== "session";
  return (
    <>
      {onward.length > 0 && (
        <div className="us-regroup" role="group" aria-labelledby="us-regroup-label">
          <span id="us-regroup-label">{t("usage.groupLabel")}:</span>
          {onward.map((g) => (
            <button key={g} type="button" className="btn small" onClick={() => onFilter({ group: g })}>
              {t(`usage.group.${g}`)}
            </button>
          ))}
        </div>
      )}
      <table
        className="us-table us-groups"
        // a phone's two lines have no room for messages and tool calls: the one that ranks takes the place of input
        data-alt={f.metric === "messages" || f.metric === "tool_calls" ? f.metric : undefined}
        aria-label={t("usage.groupsHeading", { group: t(`usage.group.${s.group_by}`) })}
      >
        <thead>
          <tr>
            <th scope="col">{t(`usage.group.${s.group_by}`)}</th>
            {METRICS.map((m, i) => (
              <th
                key={m}
                scope="col"
                data-col={m}
                className={i < 2 ? "num" : "num us-opt"}
                aria-sort={f.metric === m ? "descending" : undefined}
              >
                <button type="button" className="us-sortbtn" onClick={() => onFilter({ metric: m })}>
                  {columnName(m)}
                  {f.metric === m && <span aria-hidden="true"> ▼</span>}
                </button>
              </th>
            ))}
            {counted && (
              <th scope="col" className="num us-c-sess">
                {t("usage.colSessions")}
              </th>
            )}
            <th scope="col" className="us-sharecol">
              {share}
            </th>
          </tr>
        </thead>
        <tbody>
          {s.groups.map((g) => (
            <tr key={String(g.key)} className={keyChosen(f, s.group_by, g.key) ? "on" : undefined}>
              <th scope="row">
                <Name s={s} f={f} g={g} onFilter={onFilter} />
              </th>
              {METRICS.map((m, i) => {
                const fig = figure(g[m], g.unread, loc);
                return (
                  <td
                    key={m}
                    className={i < 2 ? "num" : "num us-opt"}
                    data-area={m}
                    data-unit={UNITS[m](g[m] ?? 0)}
                    title={fig.title}
                  >
                    {fig.text}
                  </td>
                );
              })}
              {counted && (
                <td className="num" data-area="sessions" data-unit={t("usage.unitSessions", { n: g.sessions })}>
                  {full(g.sessions, loc)}
                </td>
              )}
              <td
                className="us-sharecol"
                title={approx ? t("usage.shareApprox", { metric: metricName(s.metric) }) : share}
              >
                <span className="us-share" aria-hidden="true">
                  <span style={{ width: `${Math.round((g.share ?? 0) * 100)}%` }} />
                </span>
                <span className="us-share-n">
                  {g.share != null && approx ? "~" : ""}
                  {percent(g.share, loc)}
                </span>
              </td>
            </tr>
          ))}
        </tbody>
      </table>
      {s.more > 0 && <p className="muted us-more">{t("usage.moreGroups", { n: s.more })}</p>}
    </>
  );
}
