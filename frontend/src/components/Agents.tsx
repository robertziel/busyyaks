// Agents sidebar: /api/agents every 10 s; open sessions stay open across refreshes and reload their team
// (subagents · workflows · tasks) on every poll. herdr's states: blocked (needs input: the job is stopped on a
// dialog / permission prompt — answered here —, a card question, the collector's waiting_for) · review (its card waits in
// Human Check: a PR to review) · done (finished since you last opened it) · working · idle · unknown. The rows that wait
// for you are highlighted whole. Filters Needs you (the default on every load: blocked or review — unread is not) / All /
// Working / Teams.
// "done" said nothing about the work — it is now `unread` (a dot: the turn ended since you last opened it;
// opening the row marks it seen) and `finished` is a state the CARDS decide: every card it owns sits in a done column.
// Each row lists its open cards by column label (`#3 In progress`), `+N done`, or `no cards`.
// The row is compact (lib/agentRow.ts): the name owns line 1; the state is one coloured word on line 2, the
// subagents a figure, the launcher named only when it is not the one most sessions run; the open row says all of it.
// each project shows its active sessions only; the "N idle" toggle in its header unfolds the rest (remembered per project), and
// rows fold in and out with a height + fade transition (lib/agentFold.ts decides what is visible).
// Hide finished: a toggle beside the filters, remembered; it names how many it hides.
// Open terminal: the session's live tmux pane in the row (LiveTerminal), read-only until Take control.
import { ClaudeLink, CopyChip, ItermCopy, TerminalLink } from "./Copy";
import { LiveTerminal } from "./LazyTerminal";
import { ProjectIcon } from "./ProjectIcon";
import { ReapButton } from "./Reap";
import { YakLoader } from "./YakLoader";
import { useEffect, useState, type SyntheticEvent } from "react";
import { Link } from "react-router-dom";
import { ApiError, apiPost, invalidate, useResource } from "../api";
import { moodOf, AgentFace } from "../vendor/agents_kanban";
import { fold, groupKey, finishedHideable, hideFinishedStored, storeHideFinished, type Filter } from "../lib/agentFold";
import {
  stateLabel,
  cardFlags,
  engineNorm,
  engineTag,
  fullLines,
  rowLines,
  rowTitle,
  stateTag,
  subagentFigure,
} from "../lib/agentRow";
import { ago, projectPath } from "../lib/format";
import * as store from "../lib/store";
import type { AgentDialog, AgentSession, AgentsData, TeamData } from "../types";
import { t, tx } from "../i18n/shell";

const FILTERS: Filter[] = ["you", "all", "busy", "team"];
const filterLabel = (f: Filter): string =>
  f === "you"
    ? t("agents.filter.you")
    : f === "all"
      ? t("agents.filter.all")
      : f === "busy"
        ? t("agents.filter.busy")
        : t("agents.filter.team");
export type AgentTotals = { busy: number; blocked: number; review: number; unread: number };

export function Agents({ onTotals }: { onTotals: (t: AgentTotals | null) => void }) {
  const { data, error, loading } = useResource<AgentsData>("/api/agents", { every: 10_000 });
  // every load opens on Needs you; a click switches for this page only
  const [filter, setFilter] = useState<Filter>("you");
  const [hideFinished, setHideFinished] = useState(hideFinishedStored);
  const toggleHideFinished = () => {
    storeHideFinished(!hideFinished);
    setHideFinished(!hideFinished);
  };
  const [open, setOpen] = useState<Set<string>>(() => new Set());
  // the sessions whose live terminal is open here: connected only on Open terminal
  const [terms, setTerms] = useState<Set<string>>(() => new Set());
  const toggleTerm = (key: string) =>
    setTerms((prev) => {
      const n = new Set(prev);
      if (!n.delete(key)) n.add(key);
      return n;
    });
  const [unfolded, setUnfolded] = useState<Set<string>>(
    () => new Set(store.getJSON<string[]>("busyyaks.agunfold", [])),
  );
  const unfold = (k: string) =>
    setUnfolded((prev) => {
      const n = new Set(prev);
      if (n.has(k)) n.delete(k);
      else n.add(k);
      store.set("busyyaks.agunfold", JSON.stringify([...n]));
      return n;
    });

  useEffect(
    () =>
      onTotals(
        data
          ? {
              busy: data.totals.busy,
              blocked: data.totals.blocked,
              review: data.totals.review,
              unread: data.totals.unread,
            }
          : null,
      ),
    [data, onTotals],
  );

  const toggle = (s: AgentSession) => (e: SyntheticEvent<HTMLDetailsElement>) => {
    const isOpen = e.currentTarget.open;
    if (isOpen && s.unread)
      void apiPost("/api/agents/seen", { key: s.key }).then(
        () => invalidate("/api/agents"),
        () => undefined,
      );
    setOpen((prev) => {
      if (prev.has(s.key) === isOpen) return prev;
      const n = new Set(prev);
      if (isOpen) n.add(s.key);
      else n.delete(s.key);
      return n;
    });
  };

  if (!data) {
    return (
      <>
        <div className="ag-head">
          <b>{t("layout.agents")}</b>
          {loading && (
            <span className="ag-sum ag-loading" role="status">
              <YakLoader small /> {t("common.loading")}
            </span>
          )}
        </div>
        {error && (
          <p className="ag-err">
            <i className="dot bad" /> {error.message}
          </p>
        )}
      </>
    );
  }

  const tot = data.totals;
  const norm = engineNorm(data.groups);
  const nFinished = finishedHideable(data.groups, open);
  const nothingShown = data.groups.every((g) => !fold(g, filter, open, true, hideFinished).shown);
  return (
    <>
      <div className="ag-head">
        <b>{t("layout.agents")}</b>
        <span className="ag-sum">
          <span className="ag-sum-i">
            {tx("agents.sum.sessions", { n: tot.sessions, count: <b>{tot.sessions}</b> })}
          </span>{" "}
          ·{" "}
          <span className="ag-sum-i">
            {tx("agents.sum.blocked", { count: <b className={tot.blocked > 0 ? "bad" : ""}>{tot.blocked}</b> })}
          </span>{" "}
          ·{" "}
          <span className="ag-sum-i">
            {tx("agents.sum.review", { count: <b className={tot.review > 0 ? "rev" : ""}>{tot.review}</b> })}
          </span>{" "}
          ·{" "}
          <span className="ag-sum-i">
            {tx("agents.sum.unread", { count: <b className={tot.unread > 0 ? "done" : ""}>{tot.unread}</b> })}
          </span>{" "}
          · <span className="ag-sum-i">{tx("agents.sum.finished", { count: <b>{tot.finished}</b> })}</span> ·{" "}
          <span className="ag-sum-i">
            {tx("agents.sum.working", { count: <b className={tot.busy > 0 ? "ok" : ""}>{tot.busy}</b> })}
          </span>{" "}
          ·{" "}
          <span className="ag-sum-i">
            {tx("agents.sum.subagents", { n: tot.subagents, count: <b>{tot.subagents}</b> })}
          </span>
        </span>
      </div>
      <div className="ag-filter" role="group" aria-label={t("agents.filterLabel")}>
        {FILTERS.map((k) => (
          <button key={k} type="button" className="chip" aria-pressed={filter === k} onClick={() => setFilter(k)}>
            {filterLabel(k)}
            {k === "you" && tot.you > 0 && <b className="ag-n">{tot.you}</b>}
          </button>
        ))}
        <span className="spacer" />
        <button
          type="button"
          className="chip ag-hidefin"
          aria-pressed={hideFinished}
          title={hideFinished ? t("agents.showFinished") : t("agents.hideFinishedTitle")}
          onClick={toggleHideFinished}
        >
          {t("agents.hideFinished")}
          {nFinished > 0 && <b className="ag-n ag-nfin">{nFinished}</b>}
        </button>
        <ReapButton />
      </div>
      {error && (
        <p className="ag-err">
          <i className="dot bad" /> {t("agents.refreshFailed", { error: error.message })}
        </p>
      )}
      {(data.stale || data.collector_error) && (
        <p className="ag-err">
          <i className="dot bad" />{" "}
          {t("agents.collector", {
            stale: data.stale ? t("agents.snapshotOld", { s: Math.round(data.age_s) }) : "",
            error: data.collector_error ?? "",
          })}
        </p>
      )}
      <div className="ag-groups">
        {data.groups.map((g) => {
          const k = groupKey(g);
          const f = fold(g, filter, open, unfolded.has(k), hideFinished);
          if (!f.shown) return null;
          return (
            <section className={`ag-group${f.activeCount === 0 ? " ag-quiet" : ""}`} key={k}>
              <h5 className={`st-${g.state}`}>
                <span className="ag-gl">
                  <i className="ag-gdot" title={stateLabel(g.state)} />
                  {g.slug ? (
                    <Link to={projectPath(g.slug)} className="pname">
                      <ProjectIcon slug={g.slug} icon={g.icon} size={14} />
                      <span className="ag-glabel">{g.label}</span>
                    </Link>
                  ) : (
                    <span className="ag-glabel">{g.label}</span>
                  )}
                </span>
                {f.idleCount > 0 ? (
                  <button
                    type="button"
                    className="ag-more"
                    aria-expanded={f.unfolded}
                    title={
                      f.unfolded ? t("agents.idleHide", { n: f.idleCount }) : t("agents.idleShow", { n: f.idleCount })
                    }
                    onClick={() => unfold(k)}
                  >
                    <span>
                      {f.activeCount > 0 && (
                        <>
                          <b>{f.activeCount}</b> ·{" "}
                        </>
                      )}
                      {t("agents.idleCount", { n: f.idleCount })}
                    </span>
                    <i className="ag-chev" aria-hidden />
                  </button>
                ) : (
                  <span className="ag-gn">{f.activeCount}</span>
                )}
              </h5>
              {f.rows.map(({ s, visible }) => (
                <div
                  key={s.key}
                  className={`ag-row${visible ? "" : " folded"}`}
                  aria-hidden={visible ? undefined : true}
                >
                  <div className="ag-clip">
                    <details
                      className={`ag-s st-${s.state}${s.unread ? " ag-unread" : ""}`}
                      open={open.has(s.key)}
                      onToggle={toggle(s)}
                    >
                      <summary title={rowTitle(s)}>
                        <span className="ag-face">
                          <AgentFace
                            name={s.agent ?? s.name}
                            type={s.agent_type}
                            mood={moodOf({ state: s.state, phase: s.phase })}
                            size={28}
                          />
                          <i className="ag-dot" />
                        </span>
                        <Row s={s} norm={norm} />
                      </summary>
                      <div className="ag-body">
                        {s.dialogs.map((d) => (
                          <DialogBox key={d.hash} s={s} d={d} />
                        ))}
                        {s.asks.map((a) => (
                          <Link key={a.id} className="ag-ask" to={a.path} data-card-id={a.id}>
                            <b>{t("agents.cardRef", { id: a.id })}</b> {a.title}
                            {a.question && <span>{a.question}</span>}
                          </Link>
                        ))}
                        {s.reviews.map((r) => (
                          <span key={r.id} className="ag-rev">
                            <Link to={r.path} data-card-id={r.id}>
                              <b>{t("agents.cardRef", { id: r.id })}</b> {r.title}
                            </Link>
                            {r.pr_url && (
                              <a href={r.pr_url} target="_blank" rel="noreferrer">
                                {t("agents.prLink")}
                              </a>
                            )}
                          </span>
                        ))}
                        {s.waiting_for.map((w, i) => (
                          <p className="ag-wait" key={i}>
                            {t("agents.waiting", { what: w })}
                          </p>
                        ))}
                        {s.screen_errors.map((e, i) => (
                          <p className="ag-err" key={i}>
                            <i className="dot bad" /> {t("agents.screen", { error: e })}
                          </p>
                        ))}
                        {s.state_by && (
                          <p className="ag-facts">
                            {stateLabel(s.state)} · {s.state_by}
                          </p>
                        )}
                        {fullLines(s).length > 0 && (
                          <p className="ag-facts ag-full">
                            {fullLines(s).map((line, i) => (
                              <span key={i}>
                                <CardText text={line} ids={ownIds(s)} />
                              </span>
                            ))}
                          </p>
                        )}
                        <p className="ag-facts">
                          <CopyChip text={`tmux attach -t ${s.name}`} />
                          <ClaudeLink url={s.claude_url} name={s.name} />
                          <ItermCopy command={s.ssh_attach} />
                          <TerminalLink url={s.terminal_url} name={s.name} />
                          {s.engines.length > 0 && <> · {s.engines.join("·")}</>}
                          {s.model && <> · {s.model}</>}
                        </p>
                        {terms.has(s.key) ? (
                          <LiveTerminal session={s.name} socket={s.socket} overlay onClose={() => toggleTerm(s.key)} />
                        ) : (
                          <p className="ag-facts">
                            <button type="button" className="btn small" onClick={() => toggleTerm(s.key)}>
                              {t("agents.openTerminal")}
                            </button>
                          </p>
                        )}
                        <div className="ag-teamlist" aria-live="polite">
                          {open.has(s.key) && <Team session={s.name} socket={s.socket} />}
                        </div>
                      </div>
                    </details>
                  </div>
                </div>
              ))}
            </section>
          );
        })}
      </div>
      {nothingShown && (
        <p className="ag-empty muted">
          {filter === "you" ? t("agents.nothingNeedsYou") : t("agents.noMatch")} ·{" "}
          <span className="ag-sum-i">{tx("agents.sum.working", { count: <b>{tot.busy}</b> })}</span>
          {filter !== "all" ? (
            <>
              {" · "}
              <button type="button" className="ag-link" onClick={() => setFilter("all")}>
                {t("agents.allN", { n: tot.sessions })}
              </button>
            </>
          ) : (
            hideFinished &&
            nFinished > 0 && (
              <>
                {" · "}
                <button type="button" className="ag-link" onClick={toggleHideFinished}>
                  {t("agents.showNFinished", { n: nFinished })}
                </button>
              </>
            )
          )}
        </p>
      )}
      <p className="ag-foot muted">{t("agents.foot", { s: Math.round(data.age_s) })}</p>
    </>
  );
}

// The compact row (lib/agentRow.ts): line 1 = the name (it owns the width) + its age; line 2 = one state
// word + one detail that may be cut + its cards' tags (CI wait · ext. wait, whole) + the launcher when it is not
// the norm + the running subagents; line 3 only for a row that waits for you
export function Row({ s, norm }: { s: AgentSession; norm: string | null }) {
  const tag = stateTag(s);
  const lines = rowLines(s);
  const flags = cardFlags(s);
  const sub = subagentFigure(s);
  const eng = engineTag(s, norm);
  const ids = ownIds(s);
  return (
    <span className="ag-main">
      <span className="ag-l1">
        <span className="ag-name">
          {s.name}
          {s.attached && (
            <>
              {" "}
              <i className="ag-att" title={t("agents.attached")}>
                ●
              </i>
            </>
          )}
        </span>
        <span className="ag-ago">{ago(s.activity)}</span>
      </span>
      <span className="ag-l2">
        {tag && <span className={`ag-tag st-${tag.tone}`}>{tag.word}</span>}
        {s.unread && <span className="ag-tag ag-new">{t("agents.unread")}</span>}
        <span className={`ag-detail${lines.waits ? " ag-why" : ""}`}>
          <CardText text={lines.detail} ids={ids} />
        </span>
        {flags.map((f) => (
          <span key={f.word} className="ag-flag" title={f.title}>
            {f.word}
          </span>
        ))}
        {eng && <span className="ag-eng">{eng}</span>}
        {sub && (
          <span className="ag-fig" title={sub.title}>
            {sub.text}
          </span>
        )}
      </span>
      {lines.more && (
        <span className="ag-cards">
          <CardText text={lines.more} ids={ids} />
        </span>
      )}
    </span>
  );
}

// the session's own cards (its open cards, its questions, its reviews): the only #N its lines name as cards
const ownIds = (s: AgentSession) => new Set([...s.cards, ...s.asks, ...s.reviews].map((c) => c.id));

// a line split at the #N that are those cards — each one a mention the hover preview (CardPeek) opens
export function mentionParts(text: string, ids: ReadonlySet<number>): { text: string; card?: number }[] {
  const out: { text: string; card?: number }[] = [];
  let at = 0;
  for (const m of text.matchAll(/(?<![\w&])#(\d{1,9})(?!\d)/g)) {
    const n = Number(m[1]);
    if (!ids.has(n)) continue;
    if (m.index > at) out.push({ text: text.slice(at, m.index) });
    out.push({ text: m[0], card: n });
    at = m.index + m[0].length;
  }
  if (at < text.length) out.push({ text: text.slice(at) });
  return out;
}

function CardText({ text, ids }: { text: string; ids: ReadonlySet<number> }) {
  return (
    <>
      {mentionParts(text, ids).map((p, i) =>
        p.card ? (
          <span key={i} className="ag-mention" data-card-id={p.card}>
            {p.text}
          </span>
        ) : (
          <span key={i}>{p.text}</span>
        ),
      )}
    </>
  );
}

// A dialog on the session's screen, answered from here: the host presses the key only while the screen still shows
// this exact dialog (hash), else it refuses and nothing is typed. Free-text choices are shown, never clickable.
function DialogBox({ s, d }: { s: AgentSession; d: AgentDialog }) {
  const [busy, setBusy] = useState<string | null>(null);
  const [err, setErr] = useState<string | null>(null);
  const press = async (key: string) => {
    setBusy(key);
    setErr(null);
    try {
      await apiPost("/api/agents/answer", { session: s.name, socket: s.socket, hash: d.hash, key });
      invalidate("/api/agents");
    } catch (e) {
      setErr(e instanceof ApiError ? e.message : String(e));
    } finally {
      setBusy(null);
    }
  };
  return (
    <div className="ag-dialog">
      {d.command && <pre>{d.command}</pre>}
      {d.question && <p className="ag-q">{d.question}</p>}
      <div className="ag-opts">
        {d.options.map((o) => (
          <button
            key={o.key}
            type="button"
            className="btn small"
            disabled={!d.answerable || o.free || busy !== null}
            title={o.free ? t("agents.freeText") : undefined}
            onClick={() => void press(o.key)}
          >
            {o.key}. {o.label}
          </button>
        ))}
        {d.escape && (
          <button
            type="button"
            className="btn small"
            disabled={!d.answerable || busy !== null}
            onClick={() => void press("esc")}
          >
            {t("agents.esc")}
          </button>
        )}
      </div>
      {!d.answerable && <p className="muted">{t("agents.notDefaultServer")}</p>}
      {err && (
        <p className="ag-err">
          <i className="dot bad" /> {err}
        </p>
      )}
    </div>
  );
}

function Team({ session, socket }: { session: string; socket: string }) {
  const key = `/api/agents/team?session=${encodeURIComponent(session)}&socket=${encodeURIComponent(socket)}`;
  const { data, error } = useResource<TeamData>(key, { every: 10_000 });
  if (error && !data)
    return (
      <p className="ag-err">
        <i className="dot bad" /> {t("agents.team", { error: error.message })}
      </p>
    );
  if (!data) return <span className="muted">…</span>;
  const running = data.agents.filter((a) => a.state === "running").length;
  const none = !data.agents.length && !data.workflows.length && !data.tasks.length;
  return (
    <>
      {none && <p className="muted">{t("agents.teamNone")}</p>}
      {data.workflows.length > 0 && (
        <>
          <p className="ag-sub">{t("agents.workflows", { n: data.workflows.length })}</p>
          <ul className="ag-list">
            {data.workflows.slice(0, 6).map((w, i) => (
              <li key={i} className={w.state === "running" ? "st-busy" : "st-idle"}>
                <i className="ag-dot" />
                <span>{w.label}</span>
                <em>
                  {w.state}
                  {w.agents != null && ` · ${t("agents.workflowAgents", { n: w.agents })}`}
                </em>
              </li>
            ))}
          </ul>
        </>
      )}
      {data.agents.length > 0 && (
        <>
          <p className="ag-sub">{t("agents.subagents", { running, total: data.agents.length })}</p>
          <ul className="ag-list">
            {data.agents.slice(0, 12).map((a, i) => (
              <li key={i} className={a.state === "running" ? "st-busy" : "st-idle"}>
                <i className="ag-dot" />
                <span title={a.label}>{a.label.slice(0, 90)}</span>
                <em>
                  {a.type} {a.mtime ? ago(Math.floor(a.mtime)) : ""}
                </em>
              </li>
            ))}
          </ul>
          {data.agents.length > 12 && <p className="muted">{t("agents.more", { n: data.agents.length - 12 })}</p>}
        </>
      )}
      {data.tasks.length > 0 && (
        <>
          <p className="ag-sub">{t("agents.tasks", { n: data.tasks.length })}</p>
          <ul className="ag-list">
            {data.tasks.slice(0, 6).map((task, i) => (
              <li key={i} className={task.state === "running" ? "st-busy" : "st-idle"}>
                <i className="ag-dot" />
                <span>{task.label.slice(0, 90)}</span>
                <em>{task.state}</em>
              </li>
            ))}
          </ul>
        </>
      )}
    </>
  );
}
