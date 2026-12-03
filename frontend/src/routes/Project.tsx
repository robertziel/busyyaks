// One repo: stats, launch bar with live tmux sessions, contribution graph, commits, notes — and the Board tab.
import { ProjectIcon } from "../components/ProjectIcon";
import { useCallback, useEffect, useRef, useState, type FormEvent } from "react";
import { useParams, useSearchParams } from "react-router-dom";
import { apiPost, revalidate, useResource } from "../api";
import { ProjectBoard } from "../components/Board";
import { Commits } from "../components/Commits";
import { useFlash } from "../components/Flash";
import { ContribCard } from "../components/Heatmap";
import { Html } from "../components/Html";
import { Launch } from "../components/Launch";
import { ProjectRules } from "../components/ProjectRules";
import { ProjectAgents } from "../components/ProjectAgents";
import { ProjectModels } from "../components/ProjectModels";
import { leaveRefusal } from "../lib/projectRules";
import { Sessions } from "../components/Sessions";
import { useStopSessions } from "../components/StopSessions";
import { ErrorState, Loading, RefreshError } from "../components/States";
import { ago, at, headTitle, num } from "../lib/format";
import { heldSessions } from "../lib/sessionLanes";
import { useTitle } from "../lib/title";
import { isMac, SendKeyToggle, sendKeyLabel, useSendKey } from "../vendor/agents_kanban";
import { noteKey } from "../lib/noteKey";
import { t } from "../i18n/project";
import type { Note, ProjectData, ProjectSessionsData, TmuxSession } from "../types";

// the session list's poll: the Agents read's cadence (Agents.tsx), so the two lanes' reads age alike (card 614)
export const SESSIONS_EVERY = 10_000;

export function Project() {
  const slug = useParams()["*"] ?? "";
  const [params, setParams] = useSearchParams();
  // the board is the project's default view; settings = its rules per agent type (ProjectRules)
  const tabParam = params.get("tab");
  const tab = tabParam === "overview" || tabParam === "settings" ? tabParam : "board";
  useTitle(slug);
  const key = `/api/projects/${slug.split("/").map(encodeURIComponent).join("/")}`;
  const { data, error, loading, reload } = useResource<ProjectData>(key);
  // the sessions section + its launch bar + the launcher banner read the polled list only — never the page's one-off
  // read: a session the lead spawned, another tab started or that ended shows without a reload (card 614)
  const live = useResource<ProjectSessionsData>(`${key}/sessions`, { every: SESSIONS_EVERY });
  const reloadLive = live.reload;
  // the list the launcher last gave for THIS page: a launcher hiccup answers no sessions, which must not empty the lanes
  // (card 275, heldSessions)
  const lastGood = useRef<{ key: string; sessions: TmuxSession[] } | null>(null);
  // written after the commit, never during render: a good answer is shown as is, so the ref is read only on a hiccup
  useEffect(() => {
    if (live.data && !live.data.launcher_error) lastGood.current = { key, sessions: live.data.sessions };
  }, [key, live.data]);
  const held = heldSessions(live.data, lastGood.current?.key === key ? lastGood.current.sessions : null);
  const sessionsError = [live.error?.message, held.held].filter((x): x is string => !!x).join(" · ") || null;
  const { busy: stopping, stop } = useStopSessions(slug, () => void reloadLive());
  // the Settings tab's unsaved edits (ProjectRules and ProjectAgents report theirs): leaving the tab would drop them
  // without a word
  const unsavedRules = useRef(0);
  const unsavedAgents = useRef(0);
  const onUnsaved = useCallback((n: number) => {
    unsavedRules.current = n;
  }, []);
  const onUnsavedAgents = useCallback((n: number) => {
    unsavedAgents.current = n;
  }, []);
  const unsavedModels = useRef(0);
  const onUnsavedModels = useCallback((n: number) => {
    unsavedModels.current = n;
  }, []);
  const { setFlash } = useFlash();
  if (loading) return <Loading what={t("project.loading", { slug })} />;
  if (error && !data) return <ErrorState error={error} what={slug} retry={reload} />;
  if (!data) return null;
  const p = data.project;
  const ls = live.data;
  const setTab = (to: "overview" | "board" | "settings") => {
    const refusal = leaveRefusal(tab, to, unsavedRules.current + unsavedAgents.current + unsavedModels.current);
    if (refusal) {
      setFlash({ ok: false, text: refusal });
      return;
    }
    const n = new URLSearchParams(params);
    if (to === "board") n.delete("tab");
    else {
      n.set("tab", to);
      n.delete("card");
      n.delete("archived");
    }
    setParams(n);
  };
  return (
    <>
      {error && <RefreshError error={error} retry={reload} />}
      {ls?.launcher_error && (
        <div className="flash bad">
          <i className="dot bad" />
          <span>{t("project.launcherDown", { error: ls.launcher_error })}</span>
        </div>
      )}
      {live.error && !ls && (
        <div className="flash bad">
          <i className="dot bad" />
          <span>{t("project.sessionsUnknown", { error: live.error.message })}</span>
        </div>
      )}
      <h1 className="proj-title">
        <ProjectIcon slug={p.slug} icon={p.icon} size={30} />
        <span className="proj-name">{p.slug}</span>
        <span className={`tag ${p.own ? "own" : "up"}`}>{p.own ? t("project.own") : t("project.upstream")}</span>
        {!p.present && <span className="tag bad">{t("project.notPresent")}</span>}
      </h1>
      <div className="tabs" role="tablist" aria-label={t("project.views")}>
        <button type="button" role="tab" aria-selected={tab === "board"} onClick={() => setTab("board")}>
          {t("project.tabBoard")}
        </button>
        <button type="button" role="tab" aria-selected={tab === "overview"} onClick={() => setTab("overview")}>
          {t("project.tabOverview")}
        </button>
        <button type="button" role="tab" aria-selected={tab === "settings"} onClick={() => setTab("settings")}>
          {t("project.tabSettings")}
        </button>
      </div>
      {ls && ls.launches.types.length > 0 && (
        <section className="launchbar card">
          <Sessions
            sessions={[...held.sessions].sort((a, b) => b.created - a.created)}
            launches={ls.launches}
            busy={stopping}
            stop={(names, what) => void stop(names, what)}
            launch={<Launch slug={p.slug} launches={ls.launches} launcherError={ls.launcher_error} compact />}
            reloadSessions={reloadLive}
            sessionsError={sessionsError}
          />
        </section>
      )}
      {tab === "board" ? (
        <ProjectBoard slug={p.slug} />
      ) : tab === "settings" ? (
        <>
          <ProjectAgents slug={p.slug} onUnsaved={onUnsavedAgents} />
          <ProjectModels slug={p.slug} onUnsaved={onUnsavedModels} />
          <ProjectRules slug={p.slug} onUnsaved={onUnsaved} />
        </>
      ) : (
        <>
          <section className="stats">
            <div>
              <b className="mono" title={headTitle(p)}>
                {p.head_label ?? "—"}
              </b>
              <span>{t("project.statBranch")}</span>
            </div>
            <div>
              <b>{ago(p.last_commit_at)}</b>
              <span>{t("project.statLastCommit")}</span>
            </div>
            <div>
              <b>{p.commits_window}</b>
              <span>{t("project.statCommits7d")}</span>
            </div>
            <div>
              <b>{p.mine_window}</b>
              <span>{t("project.statMine7d")}</span>
            </div>
            <div>
              <b className={p.dirty > 0 ? "warn" : ""}>{p.dirty}</b>
              <span>{t("project.statUncommitted")}</span>
            </div>
            <div>
              <b className={(p.unpushed ?? 0) > 0 ? "warn" : ""}>{num(p.unpushed)}</b>
              <span>{t("project.statUnpushed")}</span>
            </div>
          </section>
          <p className="mono muted">
            {p.repo_url ? (
              <a href={p.repo_url} target="_blank" rel="noopener">
                {p.remote}
              </a>
            ) : (
              (p.remote ?? t("project.noRemote"))
            )}{" "}
            {t("project.where", { path: p.path, when: ago(p.scanned_at) })}
          </p>

          <ContribCard counts={data.year} caption={t("project.contribCaption")} />

          <section className="grid2 wide-left">
            <div>
              <h2>{t("project.commitsHead", { count: data.commits.length })}</h2>
              <Commits commits={data.commits} showRepo={false} fold={30} />
            </div>
            <div>
              <h2>{t("project.notesHead", { count: data.notes.length })}</h2>
              <NoteForm slug={p.slug} onAdded={() => void revalidate(key)} />
              {data.notes.map((n: Note) => (
                <div className="card note" key={n.id}>
                  <div className="muted">
                    {n.author} · {at(n.created_at)}
                  </div>
                  <Html html={n.html} />
                </div>
              ))}
            </div>
          </section>
        </>
      )}
    </>
  );
}

function NoteForm({ slug, onAdded }: { slug: string; onAdded: () => void }) {
  const { setFlash } = useFlash();
  const [body, setBody] = useState("");
  const [busy, setBusy] = useState(false);
  const [sendKey] = useSendKey(); // card 710: the viewer's send key, the same choice as the card dialog's
  const form = useRef<HTMLFormElement>(null);
  // never rejects: a failed post is reported in the flash (catch below)
  const submit = async (e: FormEvent): Promise<void> => {
    e.preventDefault();
    if (!body.trim()) return;
    setBusy(true);
    try {
      await apiPost("/api/notes", { slug, body });
      setBody("");
      onAdded();
      setFlash({ ok: true, text: t("project.noteAdded") });
    } catch (err) {
      setFlash({
        ok: false,
        text: t("project.noteFailed", { error: err instanceof Error ? err.message : String(err) }),
      });
    } finally {
      setBusy(false);
    }
  };
  return (
    <form className="note" ref={form} onSubmit={(e) => void submit(e)}>
      <textarea
        rows={3}
        required
        value={body}
        onChange={(e) => setBody(e.target.value)}
        onKeyDown={(e) => {
          const act = noteKey(e.nativeEvent, sendKey, busy);
          if (act === "none") return;
          e.preventDefault();
          if (act === "send") form.current?.requestSubmit();
        }}
        aria-label={t("project.newNote")}
      />
      <div className="note-row">
        <button className="btn primary" disabled={busy}>
          {busy ? t("project.adding") : t("project.addNote")}
        </button>
        <span className="muted note-hint" title={sendKeyLabel(sendKey, isMac(navigator.platform))}>
          {sendKeyLabel(sendKey, isMac(navigator.platform))}
        </span>
        <SendKeyToggle />
      </div>
    </form>
  );
}
