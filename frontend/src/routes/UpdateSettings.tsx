// /settings/updates — Updates (card 536): this checkout vs config/busyyaks.yml updates (the launcher's last check),
// the newest release tag and the followed branch with an Update button each, and the running / last update step by
// step. The update runs on the host (`bin/yaks update`, started by the launcher); while it restarts the web the page
// keeps polling and says it is reconnecting. Every refusal is the launcher's, shown as is.
import { useState } from "react";
import { ApiError, apiPost, useResource } from "../api";
import { ErrorState, Loading } from "../components/States";
import { useTitle } from "../lib/title";
import { t } from "../i18n/settings";
import { locale } from "../vendor/agents_kanban";
import { pollEvery, progress, rows, short, STEP_LABEL, STEPS, type Row, type UpdateStatus } from "../lib/updates";

const KEY = "/api/settings/update";
const when = (iso: string | undefined) => (iso ? new Date(iso).toLocaleString(locale()) : "—");

function TargetRow({ row, busy, onUpdate }: { row: Row; busy: boolean; onUpdate: (r: Row) => void }) {
  return (
    <tr className={`up-row ${row.state}`}>
      <th scope="row">{row.label}</th>
      <td>
        <b>{row.name}</b> <span className="mono">{short(row.sha)}</span>
      </td>
      <td>
        <span className={`tag up-state ${row.state}`}>{row.detail}</span>
      </td>
      <td className="up-act">
        <button
          type="button"
          className="btn small primary"
          disabled={!!row.blocked || busy}
          title={row.blocked ?? t("updates.updateToTitle", { name: row.name })}
          onClick={() => onUpdate(row)}
        >
          {t("updates.updateTo", { name: row.name })}
        </button>
        {row.blocked && row.state === "available" && <span className="up-why">{row.blocked}</span>}
      </td>
    </tr>
  );
}

function Steps({ s }: { s: UpdateStatus }) {
  const r = s.last;
  const p = progress(r);
  if (!r || !p) return null;
  return (
    <section className={`card up-run ${r.state}`} aria-labelledby="up-run-h">
      <div className="up-run-head">
        <h2 id="up-run-h">
          {r.state === "running" || r.state === "starting"
            ? t("updates.running")
            : r.state === "done"
              ? t("updates.last")
              : r.state === "interrupted"
                ? t("updates.interrupted")
                : t("updates.failed")}
        </h2>
        <b role="status">
          {short(r.from)} → {r.name ?? "—"} {short(r.to)} · {p.index}/{p.total}
        </b>
      </div>
      <ol className="up-steps">
        {STEPS.map((step, i) => {
          const st =
            r.state === "done" || i < p.index
              ? "ok"
              : i === p.index
                ? r.state === "failed" || r.state === "interrupted"
                  ? "bad"
                  : "now"
                : "todo";
          return (
            <li key={step} className={st}>
              {STEP_LABEL[step]}
            </li>
          );
        })}
      </ol>
      {r.error && <p className="flash bad up-error">{r.error}</p>}
      <dl className="up-facts">
        <div>
          <dt>{t("updates.started")}</dt>
          <dd>{when(r.started_at)}</dd>
        </div>
        <div>
          <dt>{t("updates.ended")}</dt>
          <dd>{when(r.done_at)}</dd>
        </div>
        {r.backup && (
          <div>
            <dt>{t("updates.backup")}</dt>
            <dd className="mono">{r.backup}</dd>
          </div>
        )}
        {r.log && (
          <div>
            <dt>{t("updates.log")}</dt>
            <dd className="mono">{r.log}</dd>
          </div>
        )}
      </dl>
    </section>
  );
}

export function UpdateSettings() {
  useTitle(t("updates.tabTitle"));
  const [down, setDown] = useState(false);
  const [every, setEvery] = useState(pollEvery(undefined, false));
  const { data, error, loading, reload } = useResource<UpdateStatus>(KEY, {
    every,
  });
  const [action, setAction] = useState<string | null>(null);
  const [refusal, setRefusal] = useState<string | null>(null);
  // the web restarts during an update: a failed poll while one ran (the cache keeps the last answer) is
  // "reconnecting", not an error; the next good answer ends it
  const running = !!data?.running;
  const nextDown = !!error && (running || down);
  if (nextDown !== down) setDown(nextDown); // state adjusted while rendering
  const reconnecting = down;
  // fast polls while it runs / checks / reconnects (the hook re-arms on a new interval)
  const wanted = pollEvery(data, down);
  if (wanted !== every) setEvery(wanted);

  const post = async (body: Record<string, string>, what: string) => {
    setAction(what);
    setRefusal(null);
    try {
      await apiPost(KEY, body);
    } catch (e) {
      setRefusal(e instanceof ApiError ? `${e.status} · ${e.message}` : String(e));
    } finally {
      setAction(null);
      await reload();
    }
  };
  const onUpdate = (r: Row) => {
    if (!r.sha) return;
    if (!window.confirm(t("updates.confirm", { name: r.name, sha: short(r.sha) }))) return;
    void post({ step: "apply", mode: r.mode, sha: r.sha }, "apply");
  };

  if (loading) return <Loading what={t("updates.what")} />;
  if (!data && error) return <ErrorState error={error} what={t("updates.what")} retry={reload} />;
  if (!data) return null;
  const c = data.check;
  const busy = !!action || data.running;

  return (
    <div className="up">
      <h1>{t("updates.heading")}</h1>
      <p className="muted up-meta mono">
        {t("updates.meta", {
          remote: data.settings.remote,
          tags: data.settings.tags,
          branch: data.settings.branch,
          channel: data.settings.channel,
          n: data.settings.check_minutes,
        })}
      </p>
      {reconnecting && (
        <p className="flash warn" role="status">
          <i className="dot" /> {t("updates.reconnecting")}
        </p>
      )}
      {refusal && (
        <p className="flash bad" role="alert">
          <i className="dot bad" /> {refusal}
        </p>
      )}
      {data.check_error && (
        <p className="flash bad" role="alert">
          <i className="dot bad" />{" "}
          {t("updates.checkError", { at: when(data.check_error.at), error: data.check_error.error })}
        </p>
      )}
      <section className="card up-now" aria-labelledby="up-now-h">
        <div className="up-run-head">
          <h2 id="up-now-h">{t("updates.checkout")}</h2>
          <button
            type="button"
            className="btn small"
            disabled={busy || data.checking}
            onClick={() => void post({ step: "check" }, "check")}
          >
            {data.checking || action === "check" ? t("updates.checking") : t("updates.checkNow")}
          </button>
        </div>
        {c ? (
          <dl className="up-facts">
            <div>
              <dt>{t("updates.head")}</dt>
              <dd>
                <b className="mono">{short(c.head.sha)}</b>{" "}
                {c.head.branch ? t("updates.onBranch", { branch: c.head.branch }) : t("updates.detached")} ·{" "}
                <span className="mono">{c.head.describe}</span>
              </dd>
            </div>
            <div>
              <dt>{t("updates.from")}</dt>
              <dd className="mono">{c.url}</dd>
            </div>
            <div>
              <dt>{t("updates.checked")}</dt>
              <dd>{when(c.checked_at)}</dd>
            </div>
            {c.dirty.length > 0 && (
              <div>
                <dt>{t("updates.changed")}</dt>
                <dd className="mono">{c.dirty.join(" · ")}</dd>
              </div>
            )}
            {c.ignored_tags.length > 0 && (
              <div>
                <dt>{t("updates.notVersions")}</dt>
                <dd className="mono">{c.ignored_tags.join(" · ")}</dd>
              </div>
            )}
          </dl>
        ) : (
          <p className="muted">{data.checking ? t("updates.checkingLine") : t("updates.notChecked")}</p>
        )}
      </section>
      {c && (
        <section className="card up-targets" aria-label={t("updates.targets")}>
          <div className="up-scroll">
            <table className="up-table">
              <tbody>
                {rows(data).map((r) => (
                  <TargetRow key={r.mode} row={r} busy={busy} onUpdate={onUpdate} />
                ))}
              </tbody>
            </table>
          </div>
        </section>
      )}
      <Steps s={data} />
    </div>
  );
}
