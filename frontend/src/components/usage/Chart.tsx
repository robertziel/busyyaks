// The stacked bars over time, their legend and the readout of one bucket.
import { useMemo, useRef, useState } from "react";
import {
  atLeast,
  axisTicks,
  barStep,
  bars,
  bucketLabel,
  compact,
  dayOf,
  full,
  latestBucket,
  OTHER,
  readout,
  stacks,
  swatchColour,
  type Filters,
  type Summary,
} from "../../lib/agentUsage";
import { locale } from "../../vendor/agents_kanban";
import { t } from "../../i18n/settings";
import { figure, groupText, keyText, metricName } from "./words";

const CHART_W = 720;
const CHART_H = 160;

// The stacked bars: one column per bucket (an hour up to 48 h, else a day), a stack per group. A column is reachable by
// pointer, touch and keyboard (Tab, then ←/→ or the Earlier / Later buttons) and what it holds is read out beneath the
// chart — the colours are never the only cue: the legend and the readout name each stack.
export function Chart({ s, f, onZoom }: { s: Summary; f: Filters; onZoom: (day: string) => void }) {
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
  const rowOf = (key: string | number | null) => s.groups.find((g) => g.key === key);
  const legend = (key: string | number | null) => keyText(s.group_by, key, rowOf(key)?.label);
  const whole = (key: string | number | null) =>
    key === OTHER ? t("usage.other") : groupText(s.group_by, key, rowOf(key));
  const daily = seconds >= 86_400;
  const when = (i: number) => bucketLabel(s.series.buckets[i]!, seconds, loc);
  const said = (i: number): string => {
    const parts = readout(st, i).map(
      (r) => `${whole(st[r.stack]!.key)} ${atLeast(full(r.value, loc), st[r.stack]!.unread[i] ?? 0)}`,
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
          <span>{max > 0 ? compact(max / 2, loc) : ""}</span>
          <span>0</span>
        </div>
        <div className="us-plotbody">
          <svg
            className="us-chart"
            viewBox={`0 0 ${CHART_W} ${CHART_H}`}
            preserveAspectRatio="none"
            role="group"
            aria-label={t("usage.chartLabel", {
              metric: metricName(f.metric),
              bucket: bucketName,
              group: t(`usage.group.${s.group_by}`),
            })}
          >
            <line className="us-grid" x1={0} x2={CHART_W} y1={CHART_H / 2} y2={CHART_H / 2} />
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
      <ul className="us-legend">
        {st.map((x, k) => (
          <li key={String(x.key)}>
            <i className={`us-sw ${swatchColour(x.swatch)}`} aria-hidden="true" />{" "}
            <span className="us-legend-key" title={whole(x.key)}>
              {legend(x.key)}
            </span>{" "}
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
                {whole(st[r.stack]!.key)}{" "}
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
        {daily && (
          <button type="button" className="btn small us-zoom" onClick={() => onZoom(dayOf(s.series.buckets[sel]!))}>
            {t("usage.zoom", { day: when(sel) })}
          </button>
        )}
      </div>
    </>
  );
}
