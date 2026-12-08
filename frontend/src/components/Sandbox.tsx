// launch.sandbox from the web: where agent sessions run — on this host as the operator, or each in its own
// coi container. The same panel on /hello (its Sandbox step) and Settings → Agents & launchers. Check runs bin/launcher's
// host checks (each failure with its fix), Install profile copies the example profile, Enable turns it on (every check
// again, then the launcher restarts on it). Off is never offered: it widens what an agent reaches — a host file edit.
import { useCallback, useEffect, useState } from "react";
import { ApiError, apiGet, apiPost, useResource } from "../api";
import { CopyChip } from "./Copy";
import { ErrorState, Loading } from "./States";
import { t, tx } from "../i18n/settings";
import { at } from "../lib/format";
import {
  FIELDS,
  SANDBOX_KEY,
  canEnable,
  enablePhase,
  formFrom,
  installable,
  missing,
  failing,
  mode,
  needsConfirm,
  planMatches,
  trimmed,
  type Field,
  type SandboxCheck,
  type SandboxForm,
  type SandboxPlan,
  type SandboxStatus,
} from "../lib/sandbox";

const POLL_MS = 2000;
const why = (e: unknown) => (e instanceof ApiError ? `${e.status} · ${e.message}` : String(e));
const OFF_LINE = "launch:\n  sandbox: null";

const CHECK_KEYS = ["coi", "incus", "group", "project", "image", "profile", "health"] as const;
type CheckKey = (typeof CHECK_KEYS)[number];
const isCheckKey = (k: string): k is CheckKey => (CHECK_KEYS as readonly string[]).includes(k);
// a check this page has no words for (a newer launcher's) is shown by its key: an identifier, not a guess
const checkLabel = (k: string) => (isCheckKey(k) ? t(`sandbox.check.${k}`) : k);

function Checks({ checks }: { checks: SandboxCheck[] }) {
  return (
    <ul className="sbx-checks" aria-label={t("sandbox.checksAria")}>
      {checks.map((c) => (
        <li key={c.key} className={c.ok ? "ok" : "bad"}>
          <span className="sbx-mark" aria-hidden="true">
            {c.ok ? "✓" : "✗"}
          </span>
          <b>{checkLabel(c.key)}</b>
          <span className="sbx-detail">{c.detail}</span>
          {c.fix && (
            <span className="sbx-fix">
              {t("sandbox.fix")}{" "}
              <CopyChip text={c.fix}>
                <code>{c.fix}</code>
              </CopyChip>
            </span>
          )}
        </li>
      ))}
    </ul>
  );
}

function ImpactList({ plan }: { plan: SandboxPlan }) {
  const { refused, blocked_types } = plan.impact;
  // green only beside a ready plan: next to failing checks it would read as success
  if (refused.length === 0)
    return <p className={`sbx-impact ${plan.ready ? "ok" : "muted"}`}>{t("sandbox.impactNone")}</p>;
  return (
    <section className="sbx-impact" aria-label={t("sandbox.impactAria")}>
      <b>{t("sandbox.impactHeading", { n: refused.length })}</b>
      <ul>
        {refused.map((r) => (
          <li key={r.key}>
            <code>{r.key}</code> · {r.reason}
            {r.types.length > 0 && (
              <span className="muted">
                {" "}
                · {t("sandbox.impactTypes", { types: r.types.map((x) => x.label).join(", ") })}
              </span>
            )}
          </li>
        ))}
      </ul>
      {blocked_types.length > 0 && (
        <p className="sbx-blocked">{t("sandbox.blocked", { types: blocked_types.map((x) => x.label).join(", ") })}</p>
      )}
    </section>
  );
}

function ModeLine({ s }: { s: SandboxStatus }) {
  const m = mode(s);
  const c = s.current ?? s.file.sandbox;
  return (
    <p className={`sbx-mode ${m}`}>
      <i className={`dot ${m === "coi" ? "ok" : m === "restart" ? "warn" : "bad"}`} />
      <b>{t(`sandbox.mode.${m}`)}</b>
      {c && <span className="muted">{t("sandbox.modeDetail", { profile: c.profile, project: c.incus_project })}</span>}
    </p>
  );
}

// after Enable: the launcher restarts on the new config; asked once at a time until it runs the sandbox
function Restarting({ onDone }: { onDone: () => void }) {
  useEffect(() => {
    let gone = false;
    let id = 0;
    const poll = () => {
      void apiGet<SandboxStatus>(SANDBOX_KEY)
        .then(
          (s) => {
            if (gone || enablePhase(s) !== "done") return false;
            onDone();
            return true;
          },
          () => false, // down while systemd restarts it: keep asking
        )
        .then((done) => {
          if (!gone && !done) id = window.setTimeout(poll, POLL_MS);
        });
    };
    id = window.setTimeout(poll, POLL_MS);
    return () => {
      gone = true;
      window.clearTimeout(id);
    };
  }, [onDone]);
  return (
    <p className="sbx-mode restart" role="status">
      <i className="dot warn" />
      <b>{t("sandbox.restarting")}</b>
    </p>
  );
}

// `bare`: inside a page section that already names it (the /hello step) — no card chrome, no second heading
export function Sandbox({ bare = false }: { bare?: boolean }) {
  const res = useResource<SandboxStatus>(SANDBOX_KEY);
  const [form, setForm] = useState<SandboxForm | null>(null);
  const [plan, setPlan] = useState<SandboxPlan | null>(null);
  const [busy, setBusy] = useState<"check" | "install" | "enable" | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [note, setNote] = useState<string | null>(null);
  const [enabled, setEnabled] = useState(false);
  const [confirmed, setConfirmed] = useState(false);
  const reload = res.reload;
  const restarted = useCallback(() => {
    setEnabled(false);
    setPlan(null);
    setForm(null);
    void reload();
  }, [reload]);

  if (res.error && !res.data) return <ErrorState error={res.error} what={t("sandbox.what")} retry={res.reload} />;
  if (!res.data) return <Loading what={t("sandbox.what")} />;
  const s = res.data;
  const f = form ?? formFrom(s);
  const shown = plan ?? (s.check && planMatches(s.check, f) ? s.check : null);
  const on = mode(s) !== "host";
  const empty = missing(f);

  const post = (step: "check" | "install_profile" | "enable", label: "check" | "install" | "enable") => {
    setBusy(label);
    setError(null);
    setNote(null);
    const body: Record<string, unknown> = { step, sandbox: trimmed(f) };
    if (step === "enable") body.plan_id = shown?.plan_id;
    return apiPost<{ plan?: SandboxPlan; installed?: string }>(SANDBOX_KEY, body)
      .then(
        (r) => {
          if (r.plan) setPlan(r.plan);
          if (r.installed) setNote(t(r.installed === "installed" ? "sandbox.installed" : "sandbox.present"));
          if (step === "enable") setEnabled(true);
        },
        (e: unknown) => {
          setError(why(e));
          if (step === "enable") setPlan(null); // a refused enable: check again before the next try
        },
      )
      .finally(() => setBusy(null));
  };

  const edit = (k: Field, v: string) => {
    setForm({ ...f, [k]: v });
    setConfirmed(false);
    setError(null);
  };

  return (
    <section className={bare ? "sbx bare" : "card sbx"} aria-labelledby={bare ? undefined : "sbx-h"}>
      {!bare && <h2 id="sbx-h">{t("sandbox.heading")}</h2>}
      {enabled ? <Restarting onDone={restarted} /> : <ModeLine s={s} />}
      <dl className="sbx-compare">
        <dt>{t("sandbox.hostHead")}</dt>
        <dd>{t("sandbox.hostReach")}</dd>
        <dt>{t("sandbox.coiHead")}</dt>
        <dd>{t("sandbox.coiReach")}</dd>
      </dl>
      {s.file.error && (
        <div className="flash bad" role="alert">
          <i className="dot bad" />
          <span>{t("sandbox.fileError", { error: s.file.error })}</span>
        </div>
      )}

      <form
        className="sbx-form"
        onSubmit={(e) => {
          e.preventDefault();
          if (!busy && empty.length === 0) void post("check", "check");
        }}
      >
        {FIELDS.map((k) => (
          <label key={k}>
            <span>{t(`sandbox.field.${k}`)}</span>
            <input
              value={f[k]}
              onChange={(e) => edit(k, e.target.value)}
              spellCheck={false}
              autoCapitalize="off"
              autoComplete="off"
              readOnly={on}
              placeholder={t(`sandbox.placeholder.${k}`)}
            />
          </label>
        ))}
        <div className="sbx-bar">
          <button
            type="submit"
            className="btn primary"
            aria-disabled={busy !== null || undefined}
            disabled={empty.length > 0}
          >
            {busy === "check" ? t("sandbox.checking") : on ? t("sandbox.recheck") : t("sandbox.check")}
          </button>
          {empty.length > 0 && (
            <span className="muted">
              {t("sandbox.missing", {
                fields: empty.map((k) => t(`sandbox.field.${k}`)).join(", "),
              })}
            </span>
          )}
          {shown && (
            <span className="muted">{t("sandbox.checkedAt", { at: at(Date.parse(shown.checked_at) / 1000) })}</span>
          )}
        </div>
      </form>

      {error && (
        <div className="flash bad" role="alert">
          <i className="dot bad" />
          <span>✗ {error}</span>
        </div>
      )}
      {note && (
        <div className="flash ok" role="status">
          <i className="dot ok" />
          <span>{note}</span>
        </div>
      )}

      {shown && (
        <>
          <Checks checks={shown.checks} />
          {!shown.ready && (
            <p className="sbx-host muted">
              {t("sandbox.hostSetup")} <code>yaks sandbox setup</code>
            </p>
          )}
          {!on && installable(shown) && (
            <p className="sbx-install">
              <button
                type="button"
                className="btn"
                aria-disabled={busy !== null || undefined}
                onClick={() => !busy && void post("install_profile", "install")}
              >
                {busy === "install" ? t("sandbox.installing") : t("sandbox.install")}
              </button>
              <span className="muted">
                {tx("sandbox.installNote", {
                  source: <code>{s.source}</code>,
                  dest: <code>{`${s.profiles}/${f.profile.trim()}/config.toml`}</code>,
                })}
              </span>
            </p>
          )}
          {!on && <ImpactList plan={shown} />}
          {!on && !enabled && needsConfirm(shown) && (
            <label className="sbx-confirm">
              <input type="checkbox" checked={confirmed} onChange={(e) => setConfirmed(e.target.checked)} />
              <span>
                {t("sandbox.confirmBlocked", { types: shown.impact.blocked_types.map((x) => x.label).join(", ") })}
              </span>
            </label>
          )}
          {!on && !enabled && (
            <div className="sbx-bar">
              <button
                type="button"
                className="btn primary"
                disabled={!canEnable(shown, f, confirmed)}
                aria-disabled={busy !== null || undefined}
                onClick={() => !busy && void post("enable", "enable")}
              >
                {busy === "enable" ? t("sandbox.enabling") : t("sandbox.enable")}
              </button>
              <span className="muted">
                {shown.ready
                  ? t("sandbox.enableNote")
                  : [t("sandbox.notReady"), ...failing(shown).map((c) => checkLabel(c.key))].join(" · ")}
              </span>
            </div>
          )}
        </>
      )}

      <p className="muted sbx-off">
        {tx("sandbox.offHostOnly", {
          line: <code>{OFF_LINE}</code>,
          file: <code>config/busyyaks.yml</code>,
        })}
      </p>
      <p className="muted sbx-off">{tx("sandbox.push", { doc: <code>docs/DEPLOY.md § Sandbox</code> })}</p>
    </section>
  );
}
