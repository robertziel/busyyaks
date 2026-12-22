// One entry of the activity. Two lines a cell at most: time | type with the session below | project with the card below
// (only the card when the page is filtered to one project) | model with the column below | the four token counts |
// messages | tool calls. Cells carry their grid area: the phone lays an
// entry out in blocks and each count carries its unit (data-unit) — the desktop shows the column titles instead.
import { Link } from "react-router-dom";
import { CopyChip } from "../Copy";
import { cardHref, cardText, entryKey, type Entry } from "../../lib/agentUsage";
import { ago } from "../../lib/format";
import { locale } from "../../vendor/agents_kanban";
import { t } from "../../i18n/settings";
import { figure, keyText, spanTitle } from "./words";

function CardLine({ e }: { e: Entry }) {
  if (e.card == null) return <span className="us-nocard">{t("usage.noCard")}</span>;
  const text = cardText(e.card, e.card_title);
  const href = cardHref(e);
  // the text is cut in its own box: the link's hit area is never clipped with it
  const clip = <span className="us-clip">{text}</span>;
  return href ? (
    <Link to={href} title={text}>
      {clip}
    </Link>
  ) : (
    <span title={text}>{clip}</span>
  );
}

// a subagent of unknown role is "subagent" in the narrow chip, the whole words its title: the row stays two lines
function TypeChip({ type }: { type: string | null }) {
  const full = keyText("type", type);
  return (
    <span className="us-chip" title={full}>
      {type === "subagent" ? t("usage.subagentShort") : full}
    </span>
  );
}

export function Row({ e, nowMs, oneProject }: { e: Entry; nowMs: number; oneProject: boolean }) {
  const secs = Math.floor(nowMs / 1000);
  const loc = locale();
  const count = (v: number | null, unit: (n: number) => string, area: string) => {
    const fig = figure(v, e.unread, loc);
    return (
      <td className="num" data-area={area} data-unit={unit(v ?? 0)} title={fig.title}>
        {fig.text}
      </td>
    );
  };
  return (
    <tr>
      <td className="us-time" data-area="time">
        <time dateTime={new Date(e.last_at * 1000).toISOString()} title={spanTitle(e.first_at, e.last_at)}>
          {t("common.ago", { ago: ago(e.last_at, Math.max(secs, e.last_at)) })}
        </time>
      </td>
      <th scope="row" className="us-type" data-area="type">
        <TypeChip type={e.type} />
        <span className="us-l2 mono us-sess">
          <span className="us-sess-name" title={[e.session, e.session_id].filter(Boolean).join(" · ")}>
            <bdi dir="ltr">{e.session ?? "—"}</bdi>
          </span>
          <CopyChip text={e.session_id} className="us-copy" title={t("usage.copySession")}>
            <span aria-hidden="true">⧉</span>
          </CopyChip>
        </span>
      </th>
      <td className="us-project" data-area="project">
        {!oneProject && (
          <span className="us-l1" title={e.project ?? undefined}>
            {e.project ?? "—"}
          </span>
        )}
        <span className="us-l2 us-cardline">
          <CardLine e={e} />
        </span>
      </td>
      <td className="us-model" data-area="model">
        <span className="us-l1 mono" title={e.model}>
          {e.model}
        </span>
        {e.column && (
          <span className="us-l2 us-col" title={e.column}>
            {e.column}
          </span>
        )}
      </td>
      {count(e.output, () => t("usage.unitOut"), "out")}
      {count(e.input, () => t("usage.unitIn"), "in")}
      {count(e.cache_read, () => t("usage.unitCacheRead"), "cr")}
      {count(e.cache_write, () => t("usage.unitCacheWrite"), "cw")}
      {count(e.messages, (n) => t("usage.unitMessages", { n }), "msg")}
      {count(e.tool_calls, (n) => t("usage.unitToolCalls", { n }), "tc")}
    </tr>
  );
}

const NUM_HEADS = ["colOutput", "colInput", "colCacheRead", "colCacheWrite", "colMessages", "colToolCalls"] as const;

export function FeedTable({ entries, nowMs, oneProject }: { entries: Entry[]; nowMs: number; oneProject: boolean }) {
  return (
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
            {t("usage.colProject")} · {t("usage.colCard")}
          </th>
          <th scope="col" className="us-c-model">
            {t("usage.colModel")} · {t("usage.colColumn")}
          </th>
          {NUM_HEADS.map((h) => (
            <th key={h} scope="col" className="num us-c-num">
              {t(`usage.${h}`)}
            </th>
          ))}
        </tr>
      </thead>
      <tbody>
        {entries.map((e) => (
          <Row key={entryKey(e)} e={e} nowMs={nowMs} oneProject={oneProject} />
        ))}
      </tbody>
    </table>
  );
}
