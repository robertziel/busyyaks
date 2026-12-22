// The window's figures: five large tiles (tokens and sessions) and four smaller ones, each with its change against the
// equally long window before (no colour: more tokens is neither good nor bad).
import { atLeast, delta, full, signed, signedPoints, valueOf, type Figure, type Summary } from "../../lib/agentUsage";
import { locale } from "../../vendor/agents_kanban";
import { t } from "../../i18n/settings";
import { tileValue } from "./words";

const UNREAD_FREE: Figure[] = ["sessions", "active_minutes", "hit_rate"];

function Tile({ s, kind, name }: { s: Summary | undefined; kind: Figure; name: string }) {
  const loc = locale();
  const v = s ? valueOf(s.totals, kind) : null;
  const unread = !s || UNREAD_FREE.includes(kind) ? 0 : s.totals.unread;
  const change = s ? delta(s.totals, s.previous?.totals, kind) : null;
  const before = s?.previous ? valueOf(s.previous.totals, kind) : null;
  const notes = [
    v !== null && kind !== "hit_rate" && kind !== "active_minutes" ? full(v, loc) : null,
    unread > 0 ? t("usage.unreadTitle", { n: unread }) : null,
  ].filter(Boolean);
  return (
    <div className="us-tile">
      <dt>{name}</dt>
      <dd title={notes.join(" · ") || undefined}>{atLeast(tileValue(kind, v, loc), unread)}</dd>
      {change !== null && (
        <dd className="us-delta" title={t("usage.previous", { value: tileValue(kind, before, loc) })}>
          {kind === "hit_rate" ? t("usage.points", { n: signedPoints(change, loc) }) : signed(change, loc)}
        </dd>
      )}
    </div>
  );
}

export function Tiles({ s, label }: { s: Summary | undefined; label: string }) {
  return (
    <>
      <dl className="us-tiles" aria-label={label}>
        <Tile s={s} kind="output" name={t("usage.tileOutput")} />
        <Tile s={s} kind="input" name={t("usage.tileInput")} />
        <Tile s={s} kind="cache_read" name={t("usage.tileCacheRead")} />
        <Tile s={s} kind="cache_write" name={t("usage.tileCacheWrite")} />
        <Tile s={s} kind="sessions" name={t("usage.tileSessions")} />
      </dl>
      <dl className="us-tiles us-minor" aria-label={label}>
        <Tile s={s} kind="hit_rate" name={t("usage.tileHitRate")} />
        <Tile s={s} kind="active_minutes" name={t("usage.tileActive")} />
        <Tile s={s} kind="messages" name={t("usage.tileMessages")} />
        <Tile s={s} kind="tool_calls" name={t("usage.tileToolCalls")} />
      </dl>
    </>
  );
}
