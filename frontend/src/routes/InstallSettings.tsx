// /settings/install — Install (card 777): every .env value of this install, once edited by hand. bin/launcher reads
// and changes them (GET / POST /api/settings/install): Check = its plan (each value, the cross-checks, what restarts),
// Apply = .env rewritten, the stack recreated, the launcher restarted; the page follows that until the record says
// done (reload) or failed (its words, the old .env back). A secret is never shown: its hint and a Rotate box.
import { useEffect, useRef, useState } from "react";
import { Link } from "react-router-dom";
import { ApiError, apiGet, apiPost, useResource } from "../api";
import { Select } from "../components/Select";
import { ErrorState, Loading } from "../components/States";
import { at as when } from "../lib/format";
import {
  empty,
  grouped,
  INSTALL_KEY,
  installPhase,
  movedTo,
  request,
  signsOut,
  type Draft,
  type InstallField,
  type InstallPlan,
  type InstallRecord,
  type InstallShow,
} from "../lib/installSettings";
import { useTitle } from "../lib/title";
import { t } from "../i18n/settings";

const POLL_MS = 2000;
type Key = Parameters<typeof t>[0];
// the server's groups (lib/busyyaks/install_settings.rb GROUPS): a group with no catalogue entry throws (no fallback)
const groupLabel = (g: string) => t(`install.group.${g}` as Key);
const LAST: Record<InstallRecord["state"], Key> = {
  applying: "install.last.applying",
  done: "install.last.done",
  failed: "install.last.failed",
  interrupted: "install.last.interrupted",
};
const PHASE: Record<ReturnType<typeof installPhase>, Key> = {
  applying: "install.phase.applying",
  restarting: "install.phase.restarting",
  done: "install.phase.done",
  failed: "install.phase.failed",
};
const why = (e: unknown) => (e instanceof Error ? e.message : String(e));

export function InstallSettings() {
  useTitle(t("install.tabTitle"));
  const r = useResource<InstallShow>(INSTALL_KEY);
  const [draft, setDraft] = useState<Draft>({});
  const [rotate, setRotate] = useState<string[]>([]);
  const [clear, setClear] = useState<string[]>([]);
  const [plan, setPlan] = useState<InstallPlan | null>(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [started, setStarted] = useState<{
    at: string;
    plan: InstallPlan;
  } | null>(null);

  if (started)
    return (
      <Applying
        started={started}
        onFailed={() => {
          setStarted(null);
          setPlan(null);
          void r.reload();
        }}
      />
    );
  if (r.error && !r.data) return <ErrorState error={r.error} what={t("install.what")} retry={r.reload} />;
  if (!r.data) return <Loading what={t("install.what")} />;
  const data = r.data;
  const req = request(data.fields, draft, rotate, clear);
  const nothing = empty(req);
  const edited = () => {
    setPlan(null);
    setError(null);
  };
  const toggle = (list: string[], set: (l: string[]) => void, key: string) => {
    set(list.includes(key) ? list.filter((k) => k !== key) : [...list, key]);
    edited();
  };

  const check = () => {
    setBusy(true);
    setError(null);
    setPlan(null);
    apiPost<{ plan: InstallPlan }>(INSTALL_KEY, { step: "plan", ...req })
      .then(
        (res) => setPlan(res.plan),
        (e: unknown) => setError(why(e)),
      )
      .finally(() => setBusy(false));
  };
  const apply = () => {
    if (!plan) return;
    setBusy(true);
    setError(null);
    apiPost<{ state: InstallRecord }>(INSTALL_KEY, {
      step: "apply",
      ...req,
      plan_id: plan.plan_id,
    })
      .then(
        (res) => setStarted({ at: res.state.at, plan }),
        (e: unknown) => {
          setError(why(e));
          if (e instanceof ApiError && e.status === 409) setPlan(null);
        },
      )
      .finally(() => setBusy(false));
  };

  return (
    <div className="inst">
      <h1>{t("install.heading")}</h1>
      <p className="muted inst-meta">{t("install.meta")}</p>
      {data.applying && (
        <p className="inst-note" role="status">
          {t("install.running")}
        </p>
      )}
      {data.last && <LastApply last={data.last} />}
      {grouped(data).map(([group, fields]) => (
        <section key={group} className="card inst-group" aria-labelledby={`inst-${group}`}>
          <h2 id={`inst-${group}`}>{groupLabel(group)}</h2>
          <div className="inst-rows">
            {fields.map((f) => (
              <Row
                key={f.key}
                f={f}
                value={draft[f.key] ?? f.value ?? ""}
                onChange={(v) => {
                  setDraft({ ...draft, [f.key]: v });
                  edited();
                }}
                rotating={rotate.includes(f.key)}
                clearing={clear.includes(f.key)}
                onRotate={() => toggle(rotate, setRotate, f.key)}
                onClear={() => toggle(clear, setClear, f.key)}
              />
            ))}
          </div>
        </section>
      ))}
      <div className="card inst-foot" aria-live="polite">
        {plan ? (
          <PlanView plan={plan} />
        ) : (
          <p className="muted inst-why">{nothing ? t("install.unchanged") : t("install.checkFirst")}</p>
        )}
        {error && (
          <p className="inst-fail" role="alert">
            {error}
          </p>
        )}
        <div className="inst-actions">
          <button type="button" className="btn" disabled={busy || nothing} onClick={check}>
            {busy && !plan ? t("install.checking") : t("install.check")}
          </button>
          <button type="button" className="btn primary" disabled={busy || !plan} onClick={apply}>
            {t("install.apply")}
          </button>
        </div>
      </div>
    </div>
  );
}

function Row(props: {
  f: InstallField;
  value: string;
  onChange: (v: string) => void;
  rotating: boolean;
  clearing: boolean;
  onRotate: () => void;
  onClear: () => void;
}) {
  const { f } = props;
  const id = `inst-f-${f.key}`;
  return (
    <div className={`inst-row${f.edit === "no" ? " fixed" : ""}`}>
      <label className="inst-key" htmlFor={id}>
        <code>{f.key}</code>
        <small className="muted">{f.about}</small>
      </label>
      <div className="inst-val">
        {f.edit === "yes" && <Input id={id} f={f} value={props.value} onChange={props.onChange} />}
        {f.edit === "rotate" && (
          <div className="inst-secret">
            <span id={id} className="mono">
              {f.hint ?? t("install.notSet")}
            </span>
            <label>
              <input type="checkbox" checked={props.rotating} onChange={props.onRotate} disabled={props.clearing} />{" "}
              {t("install.rotate")}
            </label>
            {f.blank && f.set && (
              <label>
                <input type="checkbox" checked={props.clearing} onChange={props.onClear} disabled={props.rotating} />{" "}
                {t("install.clear")}
              </label>
            )}
          </div>
        )}
        {f.edit === "no" && (
          <>
            <span id={id} className="mono inst-ro">
              {f.hint ?? (f.value === null || f.value === "" ? "—" : f.value)}
            </span>
            <small className="muted">
              {f.reason}
              {f.key === "PROJECTS_ROOT" && (
                <>
                  {" · "}
                  <Link to="/hello">{t("install.toHello")}</Link>
                </>
              )}
            </small>
          </>
        )}
      </div>
    </div>
  );
}

function Input({
  id,
  f,
  value,
  onChange,
}: {
  id: string;
  f: InstallField;
  value: string;
  onChange: (v: string) => void;
}) {
  if (f.values)
    return <Select id={id} value={value} onChange={onChange} options={f.values.map((v) => ({ value: v, label: v }))} />;
  const numeric = f.kind === "int" || f.kind === "port";
  return (
    <input
      id={id}
      className="mono"
      inputMode={numeric ? "numeric" : undefined}
      value={value}
      placeholder={f.blank ? t("install.off") : undefined}
      spellCheck={false}
      autoComplete="off"
      onChange={(e) => onChange(e.target.value)}
    />
  );
}

function PlanView({ plan }: { plan: InstallPlan }) {
  return (
    <div className="inst-plan">
      <h2>{t("install.planHeading")}</h2>
      <dl>
        {plan.changes.map((c) => (
          <div key={c.key}>
            <dt className="mono">{c.key}</dt>
            <dd className="mono">
              {c.from || "—"} → {c.to || "—"}
            </dd>
          </div>
        ))}
        {plan.rotate.map((k) => (
          <div key={k}>
            <dt className="mono">{k}</dt>
            <dd>{t("install.rotated")}</dd>
          </div>
        ))}
        {plan.clear.map((k) => (
          <div key={k}>
            <dt className="mono">{k}</dt>
            <dd>{t("install.cleared")}</dd>
          </div>
        ))}
      </dl>
      <p className="muted inst-why">{t("install.restarts", { services: plan.services.join(" · ") })}</p>
      {signsOut(plan) && <p className="inst-warn">{t("install.signsOut")}</p>}
      {movedTo(plan, window.location) && (
        <p className="inst-warn">{t("install.moves", { url: movedTo(plan, window.location) ?? "" })}</p>
      )}
    </div>
  );
}

function LastApply({ last }: { last: InstallRecord }) {
  const bad = last.state === "failed" || last.state === "interrupted";
  return (
    <p className={bad ? "inst-fail" : "muted inst-last"} role={bad ? "alert" : undefined}>
      {t(LAST[last.state], {
        what: last.what,
        at: when(Date.parse(last.at) / 1000),
      })}
      {last.error && <> · {last.error}</>}
      {last.note && <> · {last.note}</>}
      {bad && last.env === "restored" && <> · {t("install.restored")}</>}
    </p>
  );
}

// the apply running: one read at a time (the next after the answer) until the record says done → reload, or failed
function Applying({ started, onFailed }: { started: { at: string; plan: InstallPlan }; onFailed: () => void }) {
  const [phase, setPhase] = useState<ReturnType<typeof installPhase>>("applying");
  const moved = movedTo(started.plan, window.location);
  const failedRef = useRef(onFailed);
  useEffect(() => {
    if (moved) return; // this origin goes away with the old port: the panel names the new one instead
    let gone = false;
    let timer = 0;
    const poll = () => {
      apiGet<InstallShow>(INSTALL_KEY)
        .then(
          (s) => {
            if (gone) return;
            const ph = installPhase(s, started.at);
            setPhase(ph);
            if (ph === "done") window.location.reload();
            if (ph === "failed") failedRef.current();
          },
          (e: unknown) => {
            if (gone) return;
            // a rotated session secret: the restarted stack no longer knows this session → the sign-in
            if (e instanceof ApiError && e.status === 401) window.location.reload();
            setPhase("restarting");
          },
        )
        .finally(() => {
          if (!gone) timer = window.setTimeout(poll, POLL_MS);
        });
    };
    timer = window.setTimeout(poll, POLL_MS);
    return () => {
      gone = true;
      window.clearTimeout(timer);
    };
  }, [started.at, moved]);

  return (
    <div className="inst">
      <h1>{t("install.heading")}</h1>
      <div className="card inst-foot" role="status" aria-live="polite">
        <PlanView plan={started.plan} />
        {moved ? (
          <p>
            <a href={moved}>{moved}</a>
          </p>
        ) : (
          <p className="inst-note">{t(PHASE[phase])}</p>
        )}
      </div>
    </div>
  );
}
