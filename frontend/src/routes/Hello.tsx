// /hello — the setup wizard (re-enterable settings + harness detection). Eight steps, any of them
// reachable from the stepper and named in the URL (?step=checks|skin|projects|git|links|agents|sandbox|summary): Checks (every check
// GET /api/setup ran; first run: the trotting yak ticks them in), Skin (this browser's skin, applied live), Projects
// (the host dir — typed or picked from a host dir browser, checked and applied by bin/launcher; card 532), Git host
// (optional, Settings → Git hosts' cards), Agents (the agent CLIs the launcher finds on the host — GET /api/setup/harnesses —
// and which allowlisted commands become launchers + the default: a new agent settings revision) and Summary (the
// current values, an Edit per row). Two modes from GET /api/setup's `completed`: a FIRST RUN (the shell opens /hello
// while <meta name="setup"> is "pending"; Skip setup / Open busyyaks POST /api/setup/complete) and a REOPEN from the
// settings cog (lands on Summary, Close / Done write nothing). The Agents draft lives here, so jumping steps keeps
// it; leaving with it unsaved brings you back to Agents. Every step carries "ask your agent to set it up for you"
// with a prompt to copy: the host-only parts (the launch.commands allowlist) are its job, never this page's.
import { Fragment, useEffect, useMemo, useRef, useState } from "react";
import { Link, useNavigate, useSearchParams } from "react-router-dom";
import { ApiError, apiGet, apiPost, invalidate, useResource } from "../api";
import { CopyChip } from "../components/Copy";
import { GitHosts } from "../components/GitHosts";
import { Sandbox } from "../components/Sandbox";
import { TerminalLinks } from "../components/TerminalLinks";
import { SkinSwitch, skinName } from "../components/Skin";
import { LangSwitch } from "../components/Lang";
import { ErrorState } from "../components/States";
import { YakLoader } from "../components/YakLoader";
import { type AgentSettingsData, type Invocation } from "../lib/agentSettings";
import {
  RESTART_BOTH,
  STEP_KEYS,
  stepLabel,
  agentPrompt,
  applyPhase,
  applyRows,
  childPath,
  crumbs,
  failureParts,
  parentPath,
  defaultFrom,
  draftDirty,
  harnessLine,
  harnessState,
  keepDefault,
  rowsError,
  rowsFrom,
  stepFrom,
  typeChanges,
  usedMissing,
  type BrowseData,
  type Check,
  type Harness,
  type HarnessesData,
  type Resolved,
  type RootPlan,
  type RootStatus,
  type Row,
  type SetupData,
  type StepKey,
} from "../lib/hello";
import { GIT_HOSTS_KEY, summaryLine, type GitHostsData } from "../lib/gitHosts";
import { TERMINAL_KEY, type TerminalSettingsData } from "../lib/terminalLinks";
import { markSetupDone } from "../lib/setupGate";
import { useTitle } from "../lib/title";
import { t, tx } from "../i18n/hello";
import { locale } from "../vendor/agents_kanban";

const KEY = "/api/setup";
const HARNESSES = "/api/setup/harnesses";
export const steps = () => STEP_KEYS.map((k) => stepLabel(k));
const TICK_MS = 420; // one boot check revealed per tick (first run)
const reducedMotion = () =>
  typeof window !== "undefined" && !!window.matchMedia?.("(prefers-reduced-motion: reduce)").matches;
const clock = (epoch: number) => new Date(epoch * 1000).toLocaleTimeString(locale(), { hour12: false });
const day = (epoch: number) => new Date(epoch * 1000).toISOString().slice(0, 10);
const why = (e: unknown) => (e instanceof ApiError ? `${e.status} · ${e.message}` : String(e));
// the boot animation plays once per tab (a reload or a deep link to Checks does not replay it)
const BOOTED = "busyyaks.hello-booted";
const readBooted = () => {
  try {
    return window.sessionStorage.getItem(BOOTED) === "1";
  } catch {
    return false;
  }
};
const writeBooted = () => {
  try {
    window.sessionStorage.setItem(BOOTED, "1");
  } catch {
    // storage refused (private window): the animation may play again, nothing else depends on it
  }
};

export function RestartBoth() {
  return (
    <>
      {/* two commands, run one after the other: never shown (or copied from the page's text) as one word */}
      {RESTART_BOTH.map((c, i) => (
        <Fragment key={c}>
          {i > 0 && <span className="muted"> {t("restart.then")} </span>}
          <CopyChip text={c} title={t("copy.command", { cmd: c })}>
            <code>{c}</code>
          </CopyChip>
        </Fragment>
      ))}
    </>
  );
}

function CheckRows({ checks }: { checks: Check[] }) {
  return (
    <>
      {checks.map((c) => (
        <li key={c.key} className={c.ok ? "ok" : "bad"}>
          <span className="hello-mark">{c.ok ? "✓" : "✗"}</span>
          <b>{c.label}</b>
          <span className="muted">{c.detail}</span>
        </li>
      ))}
    </>
  );
}

// the product's name, the same in every language (an identifier, never translated)
const BRAND = { head: "busy", tail: "yaks" } as const;

// first run: the boot screen, the checks ticking in
function Boot({ checks, onNext }: { checks: Check[] | null; onNext: () => void }) {
  const [shown, setShown] = useState(() => (reducedMotion() ? Infinity : 0));
  const total = checks?.length ?? 0;
  useEffect(() => {
    if (!checks || shown >= total) return;
    const t = window.setTimeout(() => setShown((n) => n + 1), TICK_MS);
    return () => window.clearTimeout(t);
  }, [checks, shown, total]);
  const doneBooting = !!checks && shown >= total;
  const failed = checks?.filter((c) => !c.ok).length ?? 0;
  return (
    <div className="hello-boot">
      <div className="hello-yak">
        <YakLoader variant="a" />
      </div>
      <h1 className="hello-brand">
        {BRAND.head}
        <span>{BRAND.tail}</span>
      </h1>
      <div className={`hello-dots${doneBooting ? " still" : ""}`} aria-hidden="true">
        {[0, 1, 2, 3, 4].map((i) => (
          <i
            key={i}
            style={{ animationDelay: `${i * 0.18}s` }}
            className={i < Math.ceil((Math.min(shown, total) / Math.max(total, 1)) * 5) ? "on" : ""}
          />
        ))}
      </div>
      <ul className="hello-checks" aria-live="polite">
        <CheckRows checks={(checks ?? []).slice(0, shown)} />
        {checks && shown < total && (
          <li className="pending">
            <span className="hello-mark">·</span>
            <b>{checks[shown]!.label}</b>
          </li>
        )}
      </ul>
      {doneBooting && (
        <div className="hello-actions">
          <span className="muted">
            {t("checks.ok", { ok: total - failed, total })}
            {failed > 0 && <b className="hello-bad"> {t("checks.failed", { n: failed })}</b>}
          </span>
          <button type="button" className="btn primary" onClick={onNext} autoFocus>
            {failed > 0 ? t("checks.continueAnyway") : t("checks.start")}
          </button>
        </div>
      )}
    </div>
  );
}

// reopen: the checks at once, failed first, re-readable
function Checks({ checks, onRecheck, rechecking }: { checks: Check[]; onRecheck: () => void; rechecking: boolean }) {
  const failed = checks.filter((c) => !c.ok);
  return (
    <section className="hello-step">
      <StepHeading>{stepLabel("checks")}</StepHeading>
      <p className="muted">
        {t("checks.ok", { ok: checks.length - failed.length, total: checks.length })}
        {failed.length > 0 && <b className="hello-bad"> {t("checks.failed", { n: failed.length })}</b>}
      </p>
      <ul className="hello-checks">
        <CheckRows checks={[...failed, ...checks.filter((c) => c.ok)]} />
      </ul>
      <div className="hello-actions">
        <span />
        <button type="button" className="btn" aria-busy={rechecking} disabled={rechecking} onClick={onRecheck}>
          {rechecking ? t("checks.checking") : t("checks.recheck")}
        </button>
      </div>
    </section>
  );
}

// the step's heading takes the focus when the step changes (a screen reader hears where it is)
function StepHeading({ children }: { children: React.ReactNode }) {
  const ref = useRef<HTMLHeadingElement>(null);
  useEffect(() => ref.current?.focus({ preventScroll: true }), []);
  return (
    <h2 ref={ref} tabIndex={-1}>
      {children}
    </h2>
  );
}

function AskAgent({ prompt, open }: { prompt: string; open: boolean }) {
  return (
    <details className="hello-ask" open={open || typeof window === "undefined" || window.innerWidth > 760}>
      <summary>
        <b>{t("ask.summary")}</b>
      </summary>
      <span className="muted">{t("ask.where")}</span>
      <pre>{prompt}</pre>
      <CopyChip text={prompt} title={t("ask.copy")}>
        <span className="btn small">{t("ask.copy")}</span>
      </CopyChip>
    </details>
  );
}

export function Skin() {
  const [, bump] = useState(0);
  useEffect(() => {
    const on = () => bump((n) => n + 1);
    document.addEventListener("busyyaks:skin", on);
    return () => document.removeEventListener("busyyaks:skin", on);
  }, []);
  return (
    <section className="hello-step">
      <StepHeading>{stepLabel("skin")}</StepHeading>
      <div className="hello-skin">
        <SkinSwitch />
      </div>
      <p className="muted hello-host">{tx("skin.note", { name: skinName(), file: <code>custom/skins/</code> })}</p>
    </section>
  );
}

// the language, on the Skin step: a choice reloads the page in it — the URL's ?step= keeps this step. An unsaved Agents
// draft would not survive the reload: the switch is off then, saying why
export function Language({ unsaved }: { unsaved: boolean }) {
  return (
    <section className="hello-step hello-lang">
      <div className="hello-subhead">
        <b>{t("lang.heading")}</b>
        <span className="muted">{t("lang.note")}</span>
      </div>
      <LangSwitch refusal={unsaved ? t("lang.unsavedAgents") : null} />
    </section>
  );
}

// the session links (card 777): each points at the operator's own tool / host, so nothing is shipped — until saved a
// session row shows no Terminal / iTerm link (the Summary says so)
function Links() {
  return (
    <section className="hello-step">
      <StepHeading>{stepLabel("links")}</StepHeading>
      <p className="muted">{t("links.note")}</p>
      <TerminalLinks flat />
    </section>
  );
}

// optional: Next with nothing connected is fine — every page that needs a host says so and links here
function GitHost() {
  return (
    <section className="hello-step">
      <StepHeading>{stepLabel("git")}</StepHeading>
      <p className="muted">{t("git.note")}</p>
      <GitHosts />
    </section>
  );
}

// where agent sessions run: on this host, or each in its own coi container — enable only, never off
function SandboxStep() {
  return (
    <section className="hello-step">
      <StepHeading>{stepLabel("sandbox")}</StepHeading>
      <p className="muted">{t("sandbox.note")}</p>
      <Sandbox bare />
    </section>
  );
}

function Projects({ data }: { data: SetupData }) {
  const p = data.projects;
  const scan = data.checks.find((c) => c.key === "scanner");
  const none = p.repos === 0;
  return (
    <section className="hello-step">
      <StepHeading>{stepLabel("projects")}</StepHeading>
      <div className={`hello-proj-now ${none || (scan && !scan.ok) ? "bad" : "ok"}`}>
        <div className="hello-proj-dir">
          <span className="hello-proj-label">{t("projects.dir")}</span>
          <code className="hello-proj-path">{p.host_root}</code>
        </div>
        <dl className="hello-proj-stats">
          <div>
            <dt>{t("projects.repos")}</dt>
            <dd className={none ? "hello-bad" : ""}>{p.repos}</dd>
          </div>
          <div>
            <dt>{t("projects.mount")}</dt>
            <dd>
              <code>{p.mount}</code>
            </dd>
          </div>
          <div>
            <dt>{t("projects.depth")}</dt>
            <dd>{p.search_depth}</dd>
          </div>
          {scan && (
            <div>
              <dt>{t("projects.scan")}</dt>
              <dd className={scan.ok ? "hello-ok" : "hello-bad"} title={scan.detail}>
                {scan.ok ? t("projects.scanOk") : t("projects.scanFailed")}
              </dd>
            </div>
          )}
        </dl>
        {none && <p className="hello-bad">{t("projects.none", { dir: p.host_root })}</p>}
        {scan && !scan.ok && <p className="hello-bad">{scan.detail}</p>}
        {p.sample.length > 0 && (
          <div className="hello-chips hello-proj-sample">
            {p.sample.slice(0, SAMPLE).map((s) => (
              <span key={s} className="chip">
                {s}
              </span>
            ))}
            {p.repos > Math.min(SAMPLE, p.sample.length) && (
              <span className="muted">{t("projects.more", { n: p.repos - Math.min(SAMPLE, p.sample.length) })}</span>
            )}
          </div>
        )}
        <div className="hello-proj-roots muted">
          {t("projects.roots")}{" "}
          {p.roots.map((r) => (
            <code key={r.path}>
              {r.path}
              {r.prefix && ` → ${r.prefix}`}
            </code>
          ))}
        </div>
      </div>
      <RootEditor current={p.host_root} />
    </section>
  );
}

const SAMPLE = 6; // repo names shown under the current dir
const ROOT_API = "/api/setup/projects-root";
const POLL_MS = 2000;

// the host dir picker: a breadcrumb of the dir, its subdirs (git repos marked) as rows, "Use this dir" in the footer
function DirBrowser({ start, onPick, onClose }: { start: string; onPick: (dir: string) => void; onClose: () => void }) {
  const [at, setAt] = useState(start);
  const [data, setData] = useState<BrowseData | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [loading, setLoading] = useState(true);
  const [shownAt, setShownAt] = useState(at);
  if (shownAt !== at) {
    setShownAt(at); // a new dir: no old error, loading again (state adjusted while rendering)
    setError(null);
    setLoading(true);
  }
  useEffect(() => {
    const ctl = new AbortController();
    apiGet<BrowseData>(`/api/setup/browse?path=${encodeURIComponent(at)}`, ctl.signal).then(
      (d) => {
        setData(d);
        setLoading(false);
      },
      (e: unknown) => {
        if (ctl.signal.aborted) return;
        setData(null); // never offer the previous dir while this one's error shows
        setError(why(e));
        setLoading(false);
      },
    );
    return () => ctl.abort();
  }, [at]);
  const trail = crumbs(data?.path ?? at);
  return (
    <div className="hello-browse" role="group" aria-label={t("browse.aria")}>
      <nav className="hello-crumbs" aria-label={t("browse.crumbs")}>
        {trail.map((c, i) => (
          <span key={c.path}>
            {i > 1 && <i aria-hidden="true">/</i>}
            {i === trail.length - 1 ? (
              <b aria-current="location">{c.name}</b>
            ) : (
              <button type="button" onClick={() => setAt(c.path)}>
                {c.name}
              </button>
            )}
          </span>
        ))}
      </nav>
      {error && (
        <div className="flash bad" role="alert">
          <i className="dot bad" />
          <span>{error}</span>
        </div>
      )}
      <ul className={`hello-browse-list${loading ? " stale" : ""}`} aria-busy={loading}>
        {at !== "/" && (
          <li>
            <button type="button" onClick={() => setAt(data?.parent ?? parentPath(at))}>
              <span className="hello-dir up" aria-hidden="true" />
              <span className="hello-dir-name">..</span>
              <span className="muted">{t("browse.up")}</span>
            </button>
          </li>
        )}
        {data?.entries.map((e) => (
          <li key={e.name}>
            <button type="button" onClick={() => setAt(childPath(data.path, e.name))}>
              <span className={`hello-dir${e.git ? " git" : ""}`} aria-hidden="true" />
              <span className="hello-dir-name">{e.name}</span>
              {e.git && <span className="hello-badge ok">{t("browse.git")}</span>}
              <span className="hello-dir-go" aria-hidden="true">
                ›
              </span>
            </button>
          </li>
        ))}
        {data && data.entries.length === 0 && <li className="muted hello-browse-empty">{t("browse.empty")}</li>}
        {data?.truncated && (
          <li className="muted hello-browse-empty">{t("browse.truncated", { n: data.entries.length })}</li>
        )}
      </ul>
      <div className="hello-browse-foot">
        <span className="muted">
          {data ? t("browse.repos", { n: data.repos }) : loading ? t("browse.reading") : ""}
        </span>
        <button type="button" className="btn small" onClick={onClose}>
          {t("browse.cancel")}
        </button>
        <button
          type="button"
          className="btn small primary"
          disabled={!data || !!error || loading}
          onClick={() => data && !loading && onPick(data.path)}
        >
          {t("browse.use")}
        </button>
      </div>
    </div>
  );
}

// the plan bin/launcher checked: old → new, what moves, what restarts; Apply in its footer. aria-disabled only while
// busy: any [aria-disabled] — "false" too — is dimmed by the shared .btn[aria-disabled] rule (reports.css)
export function PlanCard({
  plan,
  busy,
  onApply,
  onCancel,
}: {
  plan: RootPlan;
  busy: boolean;
  onApply: () => void;
  onCancel: () => void;
}) {
  return (
    <section className="hello-plan" aria-label={t("plan.aria")}>
      <header>
        <b>{t("plan.checked")}</b>
        <span className="muted">{t("plan.checkedNote")}</span>
      </header>
      <div className="hello-plan-move">
        <span className="hello-proj-label">{t("plan.from")}</span>
        <code className="old">{plan.from}</code>
        <span className="hello-proj-label">{t("plan.to")}</span>
        <code className="new">{plan.to}</code>
      </div>
      <dl className="hello-proj-stats">
        <div>
          <dt>{t("plan.repos")}</dt>
          <dd className={plan.repos === 0 ? "hello-warn" : ""}>{plan.repos}</dd>
        </div>
        <div>
          <dt>{t("plan.trusted")}</dt>
          <dd>{plan.trusted.length}</dd>
        </div>
        <div>
          <dt>{t("plan.loseTrust")}</dt>
          <dd className={plan.loses_trust.length ? "hello-warn" : ""}>{plan.loses_trust.length}</dd>
        </div>
        <div>
          <dt>{t("plan.restarts")}</dt>
          <dd>{plan.services.length + 1}</dd>
        </div>
      </dl>
      <div className="hello-plan-block">
        <h3>{t("plan.roots")}</h3>
        <ul className="hello-plan-map">
          {plan.roots.map((r) => (
            <li key={r.path}>
              <code>{r.path}</code>
              <span className="muted">→</span>
              <code>{r.host}</code>
            </li>
          ))}
        </ul>
      </div>
      {plan.trusted.length > 0 && (
        <div className="hello-plan-block">
          <h3>{t("plan.trustedMove")}</h3>
          <ul className="hello-plan-map">
            {plan.trusted.map((t) => (
              <li key={t.path} className="moved">
                <code className="old">{t.from}</code>
                <code>
                  <span className="muted">→ </span>
                  {t.to}
                </code>
              </li>
            ))}
          </ul>
        </div>
      )}
      {plan.loses_trust.length > 0 && (
        <div className="hello-plan-block warn">
          <h3>{t("plan.loseTrustHead")}</h3>
          <p className="muted">{t("plan.loseTrustNote")}</p>
          <ul className="hello-plan-map">
            {plan.loses_trust.map((d) => (
              <li key={d}>
                <code>{d}</code>
              </li>
            ))}
          </ul>
        </div>
      )}
      <div className="hello-plan-block">
        <h3>{t("plan.restarts")}</h3>
        <div className="hello-chips">
          {[...plan.services, "launcher"].map((s) => (
            <span key={s} className="chip">
              {s}
            </span>
          ))}
        </div>
      </div>
      <footer>
        <span className="muted">{t("plan.backup")}</span>
        {/* aria-disabled while busy: a refused Apply keeps the focus on it */}
        <button
          type="button"
          className="btn small"
          onClick={() => !busy && onCancel()}
          aria-disabled={busy || undefined}
        >
          {t("plan.cancel")}
        </button>
        <button
          type="button"
          className="btn small primary"
          onClick={() => !busy && onApply()}
          aria-disabled={busy || undefined}
        >
          {t("plan.apply")}
        </button>
      </footer>
    </section>
  );
}

// where an apply stands: .env → services → reload, the running step marked
function Applying({ plan, phase }: { plan: RootPlan; phase: ReturnType<typeof applyPhase> | null }) {
  const ref = useRef<HTMLElement>(null);
  useEffect(() => ref.current?.focus({ preventScroll: true }), []); // Apply unmounted the editor: focus lands here
  const at = phase === "restarting" ? 1 : 0;
  const steps = [
    [t("apply.env"), t("apply.envWhat")],
    [t("apply.restart"), t("apply.restartWhat", { services: plan.services.join(" · ") })],
    [t("apply.reload"), t("apply.reloadWhat")],
  ];
  return (
    <section ref={ref} tabIndex={-1} className="hello-plan hello-applying" role="status" aria-live="polite">
      <header>
        <b>{t("apply.heading")}</b>
        <span className="hello-dots" aria-hidden="true">
          <i className="on" />
          <i />
          <i />
        </span>
      </header>
      <div className="hello-plan-move">
        <span className="hello-proj-label">{t("plan.from")}</span>
        <code className="old">{plan.from}</code>
        <span className="hello-proj-label">{t("plan.to")}</span>
        <code className="new">{plan.to}</code>
      </div>
      <ol className="hello-progress">
        {steps.map(([name, what], i) => (
          <li
            key={name}
            className={i < at ? "past" : i === at ? "now" : ""}
            aria-current={i === at ? "step" : undefined}
          >
            <span className="hello-progress-mark">{i < at ? "✓" : i + 1}</span>
            <b>{name}</b>
            <span className="muted">{what}</span>
          </li>
        ))}
      </ol>
    </section>
  );
}

// the projects dir: type it or pick it → Check (bin/launcher's plan) → Apply (.env rewritten, compose recreated, the
// launcher restarted) → wait until the restarted stack runs on it, then reload
function RootEditor({ current }: { current: string }) {
  const [draft, setDraft] = useState(current);
  const [browsing, setBrowsing] = useState(false);
  const [plan, setPlan] = useState<RootPlan | null>(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [applying, setApplying] = useState<string | null>(null);
  const [phase, setPhase] = useState<ReturnType<typeof applyPhase> | null>(null);
  const [failure, setFailure] = useState<ReturnType<typeof failureParts> | null>(null);
  const browseRef = useRef<HTMLButtonElement>(null);
  const inputRef = useRef<HTMLInputElement>(null);
  const failureRef = useRef<HTMLDivElement>(null);
  useEffect(() => {
    if (failure) failureRef.current?.focus(); // the Applying panel that held the focus is gone
  }, [failure]);

  useEffect(() => {
    if (!applying) return;
    // one read at a time: the next is scheduled after the answer, so a slow read never overlaps or lands out of order
    let gone = false;
    let t = 0;
    const poll = () => {
      apiGet<RootStatus>(ROOT_API)
        .then(
          (s) => {
            if (gone) return;
            const ph = applyPhase(s, applying);
            setPhase(ph);
            if (ph === "failed" && s.last) {
              setFailure(failureParts(s.last));
              setApplying(null);
              setPlan(null); // a retry checks the host again (UI policy: the launcher re-compares the plan's digest)
            }
            if (ph === "done") window.location.reload();
          },
          () => {
            if (!gone) setPhase("restarting");
          },
        )
        .finally(() => {
          if (!gone) t = window.setTimeout(poll, POLL_MS);
        });
    };
    t = window.setTimeout(poll, POLL_MS);
    return () => {
      gone = true;
      window.clearTimeout(t);
    };
  }, [applying]);

  const target = draft.trim();
  const check = () => {
    setBusy(true);
    setError(null);
    setFailure(null);
    setPlan(null);
    apiPost<{ plan: RootPlan }>(ROOT_API, { step: "plan", path: target })
      .then(
        (r) => setPlan(r.plan),
        (e: unknown) => setError(why(e)),
      )
      .finally(() => setBusy(false));
  };
  const apply = () => {
    if (!plan) return;
    setBusy(true);
    setError(null);
    setFailure(null);
    apiPost(ROOT_API, { step: "apply", path: plan.to, plan_id: plan.plan_id })
      .then(
        () => {
          setPhase("applying");
          setApplying(plan.to);
        },
        (e: unknown) => setError(why(e)),
      )
      .finally(() => setBusy(false));
  };
  const stale = plan !== null && plan.to !== target;
  const same = target === current;

  if (applying && plan) return <Applying plan={plan} phase={phase} />;

  return (
    <div className="hello-root">
      <div className="hello-subhead">
        <b>{t("root.heading")}</b>
        <span className="muted">{t("root.note")}</span>
      </div>
      <form
        className="hello-root-row"
        onSubmit={(e) => {
          e.preventDefault();
          if (!busy && target !== "" && !same) check();
        }}
      >
        <div className={`hello-path-field${error ? " bad" : ""}`}>
          <input
            ref={inputRef}
            type="text"
            spellCheck={false}
            autoCapitalize="off"
            autoComplete="off"
            aria-label={t("root.input")}
            aria-invalid={!!error}
            value={draft}
            onChange={(e) => {
              setDraft(e.target.value);
              setError(null);
            }}
          />
          <button ref={browseRef} type="button" onClick={() => setBrowsing((b) => !b)} aria-expanded={browsing}>
            {t("root.browse")}
          </button>
        </div>
        {/* aria-disabled while busy: a disabled button drops the focus the click put on it */}
        <button
          type="submit"
          className="btn primary"
          aria-disabled={busy || undefined}
          disabled={target === "" || same}
        >
          {busy && !plan ? t("root.checking") : t("root.check")}
        </button>
      </form>
      {same && !plan && <p className="muted hello-root-hint">{t("root.same")}</p>}
      {browsing && (
        <DirBrowser
          start={target.startsWith("/") ? target : current}
          onClose={() => {
            setBrowsing(false);
            browseRef.current?.focus();
          }}
          onPick={(d) => {
            setDraft(d);
            setBrowsing(false);
            browseRef.current?.focus();
            setPlan(null);
            setError(null);
          }}
        />
      )}
      {error && (
        <div className="flash bad" role="alert">
          <i className="dot bad" />
          <span>✗ {error}</span>
        </div>
      )}
      {failure && (
        <div ref={failureRef} tabIndex={-1} className="flash bad hello-failure" role="alert">
          <i className="dot bad" />
          <span>
            <b>{t("root.failed")}</b>
            <span>{failure.reason}</span>
            <span>{failure.env}</span>
            <span className="muted">{tx("root.log", { path: <code>{failure.log}</code> })}</span>
          </span>
        </div>
      )}
      {plan && stale && <p className="muted hello-root-hint">{t("root.stale")}</p>}
      {plan && !stale && (
        <PlanCard
          plan={plan}
          busy={busy}
          onApply={apply}
          onCancel={() => {
            setPlan(null);
            inputRef.current?.focus();
          }}
        />
      )}
    </div>
  );
}

type Detect = {
  data: HarnessesData | undefined;
  error: ApiError | undefined;
  checking: boolean;
  recheck: () => void;
};

const commandWords = (c: Invocation) => {
  const words = [c.command, ...c.args].join(" ");
  return c.via_shell ? t("agents.viaShell", { words }) : words;
};
// the launch.commands head of the line to paste (YAML keys: identifiers, never translated)
const YAML_HEAD = "launch:\n  commands:\n";
// an existing launcher's own invocation (one no allowlist entry matches: its row still names what it runs)
const launcherWords = (agents: AgentSettingsData, key: string) => {
  const l = agents.doc.launchers.find((x) => x.key === key);
  return l ? commandWords(l) : key;
};

function HarnessCard({ h, commands, resolved }: { h: Harness; commands: Invocation[]; resolved: Resolved[] }) {
  const st = harnessState(h, resolved);
  return (
    <article className={`hello-harness ${st.tone}`} aria-label={t("harness.aria", { label: h.label, badge: st.badge })}>
      <header>
        <b>{h.label}</b>
        <span className={`hello-badge ${st.tone}`}>{st.badge}</span>
        {!h.launchable && <span className="hello-badge warn">{t("harness.notSupported")}</span>}
      </header>
      {h.found ? (
        <>
          <div className="hello-ver">
            {h.version ??
              (h.type === "file" ? (
                <span className="hello-bad">{t("harness.versionError", { error: h.version_error ?? "" })}</span>
              ) : null)}
            {h.type !== "file" && <span className="muted">{t("harness.shellNoVersion", { type: h.type ?? "" })}</span>}
          </div>
          {h.path && <code className="hello-path">{h.path}</code>}
        </>
      ) : (
        <div className="muted">{tx("harness.notInstalled", { command: <code>{h.command}</code> })}</div>
      )}
      {h.launchable ? (
        <div className="hello-allowed">
          <span className={h.allowed.length === 0 && h.found ? "hello-warn" : "muted"}>
            {h.allowed.length === 0
              ? t("harness.noneAllowed", { label: h.label })
              : t("harness.allowedOfKind", { label: h.label })}
          </span>
          {h.allowed.map((i) => {
            const r = resolved.find((x) => x.at === i);
            return (
              <span key={i} className={r?.found === false ? "hello-bad" : r?.found ? "hello-ok" : "muted"}>
                <code>{commands[i] ? commandWords(commands[i]) : "?"}</code>{" "}
                {r && r.found !== null
                  ? r.found
                    ? t("harness.resolvedFound", { type: r.type ?? "" })
                    : t("harness.resolvedMissing")
                  : t("harness.unknown")}
              </span>
            );
          })}
        </div>
      ) : (
        <div className="muted">{t("harness.cannotLaunch")}</div>
      )}
      {h.found && h.allow_note && <div className="hello-warn">{h.allow_note}</div>}
      {h.found && h.launchable && h.allowed.length === 0 && h.allow_line && (
        <div className="hello-allow">
          <span className="muted">{tx("harness.addTo", { file: <code>config/busyyaks.yml</code> })}</span>
          <pre>
            <span className="muted">{YAML_HEAD}</span>
            {`    ${h.allow_line}`}
          </pre>
          <div className="hello-chips">
            <CopyChip text={`    ${h.allow_line}`} title={t("harness.copyLineTitle")}>
              <span className="btn small">{t("harness.copyLine")}</span>
            </CopyChip>
            <span className="muted">{t("harness.thenRestart")}</span>
            <RestartBoth />
          </div>
        </div>
      )}
      {!h.found && (
        <a
          className="btn small"
          href={h.install_url}
          target="_blank"
          rel="noopener noreferrer"
          aria-label={t("harness.installAria", { label: h.label, host: new URL(h.install_url).host })}
        >
          {t("harness.install")}
        </a>
      )}
    </article>
  );
}

const INSTALL_LAUNCHER = "deploy/install-launcher.sh";

function Harnesses({ detect, commands }: { detect: Detect; commands: Invocation[] }) {
  const { data, error, checking, recheck } = detect;
  const found = data?.harnesses.filter((h) => h.found).length ?? 0;
  return (
    <div className="hello-harnesses" aria-live="polite" aria-busy={checking}>
      <div className="hello-subhead">
        <b>{t("harness.heading")}</b>
        <span
          className="muted"
          title={
            data ? t("harness.elapsed", { ms: data.elapsed_ms.toLocaleString(locale()), shell: data.shell }) : undefined
          }
        >
          {checking && !data && t("harness.checking")}
          {data && t("harness.found", { found, total: data.harnesses.length, time: clock(data.checked_at) })}
        </span>
        <button type="button" className="btn small" disabled={checking} aria-busy={checking} onClick={recheck}>
          {checking ? t("harness.rechecking") : t("harness.recheck")}
        </button>
      </div>
      {error && !checking ? (
        <div className="flash bad hello-unavailable" role="alert">
          <i className="dot bad" />
          <span title={`${error.status} · ${error.message}`}>
            {tx(
              error.status === 503 // the API's own status for "launcher unreachable" (SetupAPI.harnesses)
                ? "harness.launcherDown"
                : "harness.checkFailed",
              {
                error: error.message,
                cmd: (
                  <CopyChip text={INSTALL_LAUNCHER} title={t("copy.command", { cmd: INSTALL_LAUNCHER })}>
                    <code>{INSTALL_LAUNCHER}</code>
                  </CopyChip>
                ),
              },
            )}
          </span>
        </div>
      ) : (
        <>
          {data && !data.allowlist_in_sync && (
            <div className="flash bad" role="alert">
              <i className="dot bad" />
              <span>{tx("harness.outOfSync", { key: <code>launch.commands</code>, restart: <RestartBoth /> })}</span>
            </div>
          )}
          <div className={`hello-harness-grid${checking && data ? " stale" : ""}`}>
            {data
              ? data.harnesses.map((h) => (
                  <HarnessCard key={h.key} h={h} commands={commands} resolved={data.commands} />
                ))
              : [0, 1, 2].map((i) => <article key={i} className="hello-harness skeleton" aria-hidden="true" />)}
          </div>
        </>
      )}
    </div>
  );
}

type Draft = { rows: Row[]; def: string };
// "2 agent types change · 1 follows the lead": the types that choose a launcher, then the ones under the lead
const changeCount = (changes: { under: string | null }[]) => {
  const own = changes.filter((c) => !c.under).length;
  const follow = changes.length - own;
  return [own ? t("agents.typesChange", { n: own }) : "", follow ? t("agents.followLead", { n: follow }) : ""]
    .filter(Boolean)
    .join(" · ");
};

// the saved default: the lead's first launcher (the Launch menu's first entry); no lead type or no launcher → "" (said
// as an issue on the Summary, never another type's launcher shown in its place)
const defaultOf = (agents: AgentSettingsData) =>
  agents.doc.agent_types.find((t) => t.key === "lead")?.launchers[0] ?? "";
type SaveState = {
  saving: boolean;
  error: ApiError | Error | null;
  saved: number | null;
};

function hostCell(r: Row, detect: Detect) {
  if (r.at < 0) return <span className="muted">—</span>;
  if (detect.error || !detect.data)
    return <span className="muted">{detect.checking ? "…" : t("harness.unknown")}</span>;
  const c = detect.data.commands.find((x) => x.at === r.at);
  if (!c) return <span className="muted">{t("harness.unknown")}</span>;
  if (c.found === null) return <span className="muted">{t("harness.unknown")}</span>; // the launcher has not read it yet
  return c.found ? (
    <span className="hello-ok">{t("harness.resolvedFound", { type: c.type ?? "" })}</span>
  ) : (
    <span className="hello-bad">{t("harness.resolvedMissing")}</span>
  );
}

function Agents({
  agents,
  draft,
  setDraft,
  dirty,
  edited,
  firstRun,
  save,
  discard,
  reload,
  saveState,
  detect,
  flash,
  kindLabels,
}: {
  kindLabels: Record<string, string>;
  agents: AgentSettingsData;
  draft: Draft;
  setDraft: (d: Draft) => void;
  dirty: boolean;
  edited: boolean; // the operator changed something (Discard undoes it; a stale saved launcher alone is not an edit)
  firstRun: boolean;
  save: () => void;
  discard: () => void;
  reload: () => void;
  saveState: SaveState;
  detect: Detect;
  flash: string | null;
}) {
  const { rows, def } = draft;
  const problem = rowsError(rows, def);
  const set = (i: number, r: Partial<Row>) => {
    const next = rows.map((x, j) => (j === i ? { ...x, ...r } : x));
    setDraft({ rows: next, def: keepDefault(next, def) });
  };
  const dropped = rows.filter((r) => r.existing && r.at < 0);
  const changes = problem ? [] : typeChanges(agents.doc, applyRows(agents.doc, agents.commands, rows, def));
  const missing = usedMissing(rows, detect.data?.commands ?? null);
  const kinds = useMemo(
    () =>
      [...new Set(rows.map((r) => (r.at >= 0 ? agents.commands[r.at]!.kind : "")))].map((k) => ({
        kind: k,
        label: k ? (kindLabels[k] ?? t("agents.kindNoHarness", { kind: k })) : t("agents.notAllowed"),
      })),
    [rows, agents.commands, kindLabels],
  );
  // the first view says what to do; an error shows red only once the operator changed something
  const pristine = !dirty && problem === t("rows.none");
  const baseDef = defaultOf(agents);
  const defMove =
    def !== baseDef ? t("agents.defaultMove", { from: baseDef || "—", to: def }) : t("agents.default", { def });
  const status = pristine
    ? t("agents.pristine")
    : (problem ??
      (changes.length
        ? t("agents.statusChanges", { move: defMove, changes: changeCount(changes) })
        : dirty
          ? t("agents.statusLaunchersChange", { move: defMove })
          : t("agents.statusNothing", { def })));

  return (
    <section className="hello-step">
      <StepHeading>{stepLabel("agents")}</StepHeading>
      <Harnesses detect={detect} commands={agents.commands} />
      <div className="hello-subhead">
        <b>{t("agents.launchers")}</b>
        <span className="muted">
          <span title={t("agents.revisionTitle", { id: agents.revision.id, author: agents.revision.author })}>
            {t("agents.allowed", { n: agents.commands.length, day: day(agents.revision.at) })}
          </span>
        </span>
      </div>
      {agents.error && (
        <div className="flash bad" role="alert">
          <i className="dot bad" />
          <span>{t("agents.savedDoNotRun", { error: agents.error })}</span>
        </div>
      )}
      <table className="hello-agents">
        <thead>
          <tr>
            <th>{t("agents.colUse")}</th>
            <th>{t("agents.colCommand")}</th>
            <th>{t("agents.colHost")}</th>
            <th>{t("agents.colKey")}</th>
            <th>{t("agents.colLabel")}</th>
            <th>{t("agents.colDefault")}</th>
          </tr>
        </thead>
        {kinds.map((g) => (
          <tbody key={g.kind}>
            <tr className="group">
              <th colSpan={6} scope="rowgroup">
                {t("agents.groupRows", {
                  label: g.label,
                  n: rows.filter((r) => (r.at >= 0 ? agents.commands[r.at]!.kind : "") === g.kind).length,
                })}
              </th>
            </tr>
            {rows.map((r, i) => {
              const c = r.at >= 0 ? agents.commands[r.at] : undefined;
              if ((c?.kind ?? "") !== g.kind) return null;
              return (
                <tr key={`${r.key}-${i}`} className={c ? (r.use ? "on" : "") : "off"}>
                  <td>
                    <input
                      type="checkbox"
                      aria-label={t("agents.useAria", { key: r.key })}
                      checked={r.use}
                      disabled={!c}
                      onChange={(e) => set(i, { use: e.target.checked })}
                    />
                  </td>
                  <td>
                    {c ? (
                      <code>{commandWords(c)}</code>
                    ) : (
                      <>
                        <code>{launcherWords(agents, r.key)}</code>{" "}
                        <span className="hello-bad">{t("agents.notAllowed")}</span>
                      </>
                    )}
                  </td>
                  <td>{hostCell(r, detect)}</td>
                  <td data-label={t("agents.colKey")}>
                    <input
                      value={r.key}
                      disabled={r.existing || !r.use}
                      spellCheck={false}
                      aria-label={t("agents.keyAria", { key: r.key })}
                      onChange={(e) =>
                        setDraft({
                          rows: rows.map((x, j) => (j === i ? { ...x, key: e.target.value } : x)),
                          def: def === r.key ? e.target.value : def,
                        })
                      }
                    />
                  </td>
                  <td data-label={t("agents.colLabel")}>
                    <input
                      value={r.label}
                      disabled={!r.use}
                      aria-label={t("agents.labelAria", { key: r.key })}
                      onChange={(e) => set(i, { label: e.target.value })}
                    />
                  </td>
                  <td
                    className="hello-def"
                    data-label={t("agents.colDefault")}
                    title={r.use ? undefined : c ? t("agents.tickFirst") : t("agents.notAllowed")}
                  >
                    <input
                      type="radio"
                      name="hello-default"
                      aria-label={t(
                        r.use ? "agents.defaultAria" : c ? "agents.defaultAriaTick" : "agents.defaultAriaNotAllowed",
                        { key: r.key },
                      )}
                      checked={def === r.key && r.use}
                      disabled={!r.use}
                      onChange={() => setDraft({ rows, def: r.key })}
                    />
                  </td>
                </tr>
              );
            })}
          </tbody>
        ))}
      </table>
      {dropped.length > 0 && (
        <p className="hello-bad">{t("agents.dropped", { keys: dropped.map((r) => r.key).join(", ") })}</p>
      )}
      {missing.length > 0 && (
        <p className="hello-warn">{t("agents.usedMissing", { n: missing.length, list: missing.join(", ") })}</p>
      )}
      <p className="muted hello-host">
        {tx("agents.moreCommands", {
          file: <code>config/busyyaks.yml</code>,
          key: <code>launch.commands</code>,
          restart: <RestartBoth />,
        })}
        {firstRun
          ? t("agents.everyFieldLater")
          : tx("agents.everyField", { link: <Link to="/settings">{t("agents.settingsLink")}</Link> })}
      </p>
      {changes.length > 0 && (
        <table className="hello-changes" aria-label={t("agents.changesAria")}>
          <thead>
            <tr>
              <th>{t("agents.colType")}</th>
              <th>{t("agents.colNow")}</th>
              <th>{t("agents.colAfter")}</th>
            </tr>
          </thead>
          <tbody>
            {changes.map((c) => (
              <tr key={c.type} className={c.under ? "muted" : undefined}>
                <td>
                  {c.label}
                  {c.under && (
                    <span className="muted">
                      {t("agents.runsLeads", {
                        lead: agents.doc.agent_types.find((x) => x.key === c.under)?.label ?? c.under,
                      })}
                    </span>
                  )}
                </td>
                <td>
                  <code>{c.launchers[0].join(", ") || "—"}</code>
                </td>
                <td>
                  <code>{c.launchers[1].join(", ")}</code>
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      )}
      <div className={`hello-actions hello-savebar${dirty ? " dirty" : ""}`} id="hello-savebar" tabIndex={-1}>
        <span className={problem && !pristine ? "hello-bad" : "muted"}>{status}</span>
        <span className="hello-chips">
          {edited && (
            <button type="button" className="btn" onClick={discard}>
              {t("agents.discard")}
            </button>
          )}
          <button
            type="button"
            className="btn primary"
            disabled={!!problem || saveState.saving || (!dirty && !firstRun)}
            onClick={save}
          >
            {saveState.saving
              ? t("agents.saving")
              : firstRun
                ? dirty
                  ? t("agents.saveContinue")
                  : t("agents.continue")
                : t("agents.save")}
          </button>
        </span>
      </div>
      {flash && (
        <div className="flash warn" role="alert">
          <i className="dot warn" />
          <span>{flash}</span>
        </div>
      )}
      {saveState.saved !== null && !dirty && (
        <div className="flash ok" role="status" id="hello-saved" tabIndex={-1}>
          <i className="dot ok" />
          <span>{t("agents.saved", { id: saveState.saved })}</span>
        </div>
      )}
      {saveState.error && (
        <div className="flash bad" role="alert">
          <i className="dot bad" />
          <span>{why(saveState.error)}</span>
          {saveState.error instanceof ApiError && saveState.error.status === 409 && (
            <button type="button" className="btn small" title={t("agents.discardsTitle")} onClick={reload}>
              {t("agents.loadNewest")}
            </button>
          )}
        </div>
      )}
    </section>
  );
}

// the saved launchers, each with what stops it on this host (null = nothing found wrong)
export type Summary = {
  launchers: { key: string; label: string; problem: string | null }[];
  def: string;
};

// the Summary's facts: the current skin, projects, harnesses, launchers, checks and daily report — each with its
// step to edit it (onEdit null: none, e.g. a test render)
export function ReadyFacts({
  data,
  summary,
  harnesses,
  gitHost,
  links,
  checks = data.checks,
  firstRun = false,
  onEdit = null,
}: {
  data: SetupData;
  summary: Summary;
  harnesses?: { data?: HarnessesData; error?: ApiError } | null;
  gitHost?: { data?: GitHostsData; error?: ApiError };
  links?: { data?: TerminalSettingsData; error?: ApiError };
  checks?: Check[];
  firstRun?: boolean;
  onEdit?: ((s: StepKey) => void) | null;
}) {
  const edit = (s: StepKey, label = t("facts.edit")) =>
    onEdit && (
      <button type="button" className="btn small" onClick={() => onEdit(s)}>
        {label}
      </button>
    );
  const failed = checks.filter((c) => !c.ok);
  const dr = data.daily_report;
  const hd = harnesses?.data;
  return (
    <dl className="hello-facts">
      <dt>{t("facts.skin")}</dt>
      <dd>
        {skinName()}
        {edit("skin")}
      </dd>
      <dt>{t("facts.repos")}</dt>
      <dd>
        {data.projects.repos}
        {data.projects.host_root && <code>{data.projects.host_root}</code>}
        {edit("projects")}
      </dd>
      {gitHost !== undefined && (
        <>
          <dt>{t("facts.gitHost")}</dt>
          <dd>
            {gitHost.data ? (
              <span className={gitHost.data.connections.length > 0 ? "" : "muted"}>
                {summaryLine(gitHost.data.connections)}
              </span>
            ) : gitHost.error ? (
              <span className="hello-bad">{t("facts.unavailable", { error: gitHost.error.message })}</span>
            ) : (
              t("facts.checking")
            )}
            {edit("git")}
          </dd>
        </>
      )}
      {links !== undefined && (
        <>
          <dt>{t("facts.links")}</dt>
          <dd>
            {links.data ? (
              links.data.doc ? (
                <code>{links.data.doc.ssh_attach}</code>
              ) : (
                <span className="hello-warn">{t("facts.linksNone")}</span>
              )
            ) : links.error ? (
              <span className="hello-bad">{t("facts.unavailable", { error: links.error.message })}</span>
            ) : (
              t("facts.checking")
            )}
            {edit("links")}
          </dd>
        </>
      )}
      {harnesses !== undefined && (
        <>
          <dt>{t("facts.harnesses")}</dt>
          <dd>
            {hd ? (
              hd.harnesses.map((h) => (
                <span key={h.key} className={h.launchable ? `hello-${harnessState(h, hd.commands).tone}` : "muted"}>
                  {harnessLine(h, hd.commands)}
                </span>
              ))
            ) : harnesses?.error ? (
              <span className="hello-bad">{t("facts.unavailable", { error: harnesses.error.message })}</span>
            ) : (
              t("facts.checking")
            )}
            {edit("agents")}
          </dd>
        </>
      )}
      <dt>{t("facts.launchers")}</dt>
      <dd>
        {summary.launchers.map((l) => (
          <span key={l.key} className={l.problem ? "hello-bad" : ""}>
            {l.problem ? `✗ ${l.label} · ${l.problem}` : l.label}
          </span>
        ))}
        {edit("agents")}
      </dd>
      <dt>{t("facts.default")}</dt>
      <dd>
        {summary.launchers.find((l) => l.key === summary.def)?.problem ? (
          <span className="hello-bad">
            ✗ <code>{summary.def}</code> · {summary.launchers.find((l) => l.key === summary.def)?.problem}
          </span>
        ) : (
          <code>{summary.def}</code>
        )}
        {edit("agents")}
      </dd>
      <dt>{t("facts.checks")}</dt>
      <dd>
        {t("checks.ok", { ok: checks.length - failed.length, total: checks.length })}
        {failed.map((c) => (
          <span key={c.key} className="hello-bad">
            ✗ {c.label}
          </span>
        ))}
        {edit("checks", t("facts.view"))}
      </dd>
      {dr && (
        <>
          <dt>{t("facts.dailyReport")}</dt>
          <dd>
            {dr.configured ? (
              <code>{dr.schedule}</code>
            ) : (
              <span className="hello-bad">{dr.saved ? `✗ ${dr.reason}` : t("facts.notSetUp")}</span>
            )}
            {onEdit &&
              (firstRun ? (
                <span className="muted">{t("facts.dailyLater")}</span>
              ) : (
                <Link className="btn small" to="/settings/daily-report" aria-label={t("facts.dailyEditAria")}>
                  {t("facts.edit")}
                </Link>
              ))}
          </dd>
        </>
      )}
    </dl>
  );
}

export function Hello() {
  const navigate = useNavigate();
  const [params, setParams] = useSearchParams();
  const { data, error, reload, refreshing } = useResource<SetupData>(KEY);
  const hr = useResource<HarnessesData>(HARNESSES);
  const gh = useResource<GitHostsData>(GIT_HOSTS_KEY);
  const tl = useResource<TerminalSettingsData>(TERMINAL_KEY);
  const [saved, setSaved] = useState<AgentSettingsData | null>(null);
  const [draft, setDraftState] = useState<(Draft & { rev: number }) | null>(null);
  const [saveState, setSaveState] = useState<SaveState>({
    saving: false,
    error: null,
    saved: null,
  });
  const [flash, setFlash] = useState<string | null>(null);
  const [finishing, setFinishing] = useState(false);
  const [finishError, setFinishError] = useState<string | null>(null);
  const [booted, setBooted] = useState(readBooted);

  const firstRun = data ? data.completed === null : true;
  const step = stepFrom(params.get("step"), !firstRun);
  // a phone scrolls the stepper in its own box: the current step is brought into view on each change
  const stepsRef = useRef<HTMLOListElement>(null);
  useEffect(() => {
    stepsRef.current?.querySelector("li.now")?.scrollIntoView({ block: "nearest", inline: "nearest" });
  }, [step]);
  useTitle(t("frame.title", { step: stepLabel(step) }));

  const agents = saved && data && saved.revision.id >= data.agents.revision.id ? saved : (data?.agents ?? null);
  const base = useMemo((): Draft | null => {
    if (!agents) return null;
    const rows = rowsFrom(agents.doc, agents.commands);
    return { rows, def: defaultFrom(agents.doc, rows) };
  }, [agents]);
  const current: Draft | null = draft && agents && draft.rev === agents.revision.id ? draft : base;
  // a saved launcher no allowlist entry matches (launch.commands lost it) is a change Save makes: removing it — so the
  // page counts it as unsaved even before any edit (else Save stays disabled and the revision keeps a launcher that
  // cannot run)
  const stale = !!base?.rows.some((r) => r.existing && r.at < 0);
  const edited = !!(current && base && draftDirty(current.rows, current.def, base.rows, base.def));
  const dirty = stale || edited;
  const setDraft = (d: Draft) => {
    if (agents) setDraftState({ ...d, rev: agents.revision.id });
    setFlash(null);
  };

  const detect: Detect = {
    data: hr.error ? undefined : hr.data,
    error: hr.error,
    checking: hr.loading || hr.refreshing,
    recheck: () => void hr.reload(),
  };

  const go = (s: StepKey) => {
    const next = new URLSearchParams(params);
    next.set("step", s);
    setParams(next, { replace: true });
  };

  // leaving with an unsaved Agents draft: back to Agents, the save bar focused, said
  const guarded = (leave: () => void) => () => {
    if (dirty) {
      go("agents");
      setFlash(t("agents.unsavedFlash"));
      window.setTimeout(() => document.getElementById("hello-savebar")?.focus(), 0);
      return;
    }
    leave();
  };

  const finish = async () => {
    setFinishing(true);
    setFinishError(null);
    try {
      await apiPost<SetupData>("/api/setup/complete", {});
      markSetupDone();
      invalidate(KEY);
      void navigate("/");
    } catch (e) {
      setFinishError(why(e));
      setFinishing(false);
    }
  };
  const close = () => void navigate("/");

  const save = async () => {
    if (!agents || !current) return;
    if (firstRun && !dirty) {
      go("summary"); // nothing changed: no new revision
      return;
    }
    setSaveState({ saving: true, error: null, saved: null });
    setFlash(null);
    try {
      const doc = applyRows(agents.doc, agents.commands, current.rows, current.def);
      const s = await apiPost<AgentSettingsData>("/api/settings/agents", {
        base: agents.revision.id,
        doc,
      });
      invalidate("/api/settings/agents");
      setSaved(s);
      setDraftState(null);
      setSaveState({ saving: false, error: null, saved: s.revision.id });
      void reload(); // the checks (Agent launchers) read the saved revision: never show the old verdict as current
      if (firstRun) go("summary");
      else window.setTimeout(() => document.getElementById("hello-saved")?.focus(), 0);
    } catch (e) {
      setSaveState({
        saving: false,
        error: e instanceof Error ? e : new Error(String(e)),
        saved: null,
      });
    }
  };

  const reloadNewest = async () => {
    setSaved(null);
    setDraftState(null);
    setSaveState({ saving: false, error: null, saved: null });
    invalidate("/api/settings/agents");
    await reload();
  };

  const resolved = hr.error ? null : (hr.data?.commands ?? null);
  const summary = useMemo((): Summary | null => {
    if (!agents || !base) return null;
    const launchers = base.rows
      .filter((r) => r.existing)
      .map((r) => {
        const host = resolved?.find((c) => c.at === r.at);
        const problem = r.at < 0 ? t("agents.notAllowed") : host?.found === false ? t("summary.notFound") : null;
        return { key: r.key, label: r.label, problem };
      });
    return { launchers, def: defaultOf(agents) || "—" };
  }, [agents, base, resolved]);
  // the boot checks + one read from the launch shell: are the saved launchers' commands on the host
  const checks = useMemo((): Check[] => {
    if (!data) return [];
    if (!resolved || !base) return data.checks;
    const missing = usedMissing(base.rows, resolved);
    const used = base.rows.filter((r) => r.use && r.at >= 0).length;
    const host: Check = missing.length
      ? {
          key: "host",
          label: t("checks.hostLabel"),
          ok: false,
          detail: t("checks.hostMissing", { list: missing.join(", ") }),
        }
      : {
          key: "host",
          label: t("checks.hostLabel"),
          ok: true,
          detail: t("checks.hostFound", { found: used, total: used }),
        };
    return [...data.checks, host];
  }, [data, resolved, base]);
  const usable = summary ? summary.launchers.filter((l) => !l.problem).length : 0;
  const issues = [
    ...(summary && usable === 0 ? [t("summary.noUsable")] : []),
    ...(summary && summary.def === "—" ? [t("summary.noDefault")] : []),
    ...checks.filter((c) => !c.ok).map((c) => c.label),
    ...(hr.error ? [t("summary.harnessCheck")] : []),
    ...(hr.data && !hr.data.allowlist_in_sync ? [t("summary.outOfSync")] : []),
  ];

  const prompt = data
    ? agentPrompt(
        data.projects,
        data.agents.commands,
        window.location.origin,
        hr.error ? { error: `${hr.error.status} · ${hr.error.message}` } : hr.data ? { data: hr.data } : null,
      )
    : "";
  const marks: Partial<Record<StepKey, string>> = {};
  if (checks.some((c) => !c.ok)) marks.checks = "!";
  if (
    agents?.error ||
    hr.error ||
    (hr.data && !hr.data.allowlist_in_sync) ||
    (current && usedMissing(current.rows, resolved).length)
  )
    marks.agents = "!";
  const showBoot = firstRun && step === "checks" && !booted;
  const at = STEP_KEYS.indexOf(step);

  return (
    <div className="hello">
      <header className="hello-top">
        <nav aria-label={t("frame.stepsNav")}>
          <ol ref={stepsRef} className="hello-steps">
            {STEP_KEYS.map((s, i) => (
              <li
                key={s}
                className={[s === step ? "now" : firstRun && i < at ? "past" : "", marks[s] ? "mark" : ""]
                  .join(" ")
                  .trim()}
              >
                <button
                  type="button"
                  aria-current={s === step ? "step" : undefined}
                  aria-label={[
                    stepLabel(s),
                    marks[s] ? t("step.needsAttention") : "",
                    s === "agents" && dirty ? t("step.unsaved") : "",
                  ]
                    .filter(Boolean)
                    .join(" · ")}
                  disabled={!data}
                  onClick={() => go(s)}
                >
                  <span>{marks[s] ?? i + 1}</span>
                  <em>{stepLabel(s)}</em>
                  {s === "agents" && dirty && <i className="hello-dirty" aria-hidden="true" />}
                </button>
              </li>
            ))}
          </ol>
        </nav>
        {firstRun ? (
          <button
            type="button"
            className="btn small"
            disabled={finishing}
            title={t("frame.reopenHint")}
            onClick={guarded(() => void finish())}
          >
            {t("frame.skip")}
          </button>
        ) : (
          <button type="button" className="btn small" onClick={guarded(close)}>
            {t("frame.close")}
          </button>
        )}
      </header>
      {error && !data && <ErrorState error={error} what={t("frame.errorWhat")} retry={reload} />}
      {!data && !error && <Boot checks={null} onNext={() => {}} />}
      {showBoot && data && (
        <Boot
          checks={checks}
          onNext={() => {
            setBooted(true);
            writeBooted();
            go("skin");
          }}
        />
      )}
      {data && agents && current && !showBoot && (
        <div className="hello-body">
          <div className="hello-main">
            {step === "checks" && (
              <Checks
                checks={checks}
                onRecheck={() => {
                  void reload();
                  void hr.reload();
                }}
                rechecking={refreshing}
              />
            )}
            {step === "skin" && (
              <>
                <Skin />
                <Language unsaved={dirty} />
              </>
            )}
            {step === "projects" && <Projects data={data} />}
            {step === "git" && <GitHost />}
            {step === "links" && <Links />}
            {step === "sandbox" && <SandboxStep />}
            {step === "agents" && (
              <Agents
                agents={agents}
                draft={current}
                setDraft={setDraft}
                dirty={dirty}
                edited={edited}
                firstRun={firstRun}
                save={() => void save()}
                discard={() => {
                  setDraftState(null);
                  setFlash(null);
                }}
                reload={() => void reloadNewest()}
                saveState={saveState}
                detect={detect}
                flash={flash}
                kindLabels={data.kinds}
              />
            )}
            {step === "summary" && summary && (
              <section className="hello-step">
                <StepHeading>
                  {firstRun ? (issues.length ? t("summary.notReady") : t("summary.ready")) : t("summary.setup")}
                  {issues.length > 0 && <span className="hello-bad"> {t("summary.issues", { n: issues.length })}</span>}
                </StepHeading>
                {issues.length > 0 && <p className="hello-bad">✗ {issues.join(" · ")}</p>}
                {data.completed && (
                  <p className="muted">
                    {t("summary.setUpBy", { author: data.completed.author, day: day(data.completed.at) })}
                  </p>
                )}
                <ReadyFacts
                  data={data}
                  summary={summary}
                  harnesses={{ data: detect.data, error: detect.error }}
                  gitHost={{ data: gh.data, error: gh.error }}
                  links={{ data: tl.data, error: tl.error }}
                  checks={checks}
                  firstRun={firstRun}
                  onEdit={go}
                />
                <div className="hello-actions">
                  <span />
                  {firstRun ? (
                    <button
                      type="button"
                      className="btn primary"
                      disabled={finishing}
                      onClick={guarded(() => void finish())}
                    >
                      {finishing ? t("summary.finishing") : issues.length ? t("summary.openAnyway") : t("summary.open")}
                    </button>
                  ) : (
                    <button type="button" className="btn primary" onClick={guarded(close)}>
                      {t("summary.done")}
                    </button>
                  )}
                </div>
              </section>
            )}
            <div className="hello-nav">
              {at > 0 ? (
                <button type="button" className="btn" onClick={() => go(STEP_KEYS[at - 1]!)}>
                  {t("frame.back")}
                </button>
              ) : (
                <span />
              )}
              {at < STEP_KEYS.length - 1 && (
                <button type="button" className="btn" onClick={() => go(STEP_KEYS[at + 1]!)}>
                  {t("frame.next")}
                </button>
              )}
            </div>
            {finishError && (
              <div className="flash bad" role="alert">
                <i className="dot bad" />
                <span>{finishError}</span>
              </div>
            )}
          </div>
          <AskAgent prompt={prompt} open={firstRun} />
        </div>
      )}
    </div>
  );
}
