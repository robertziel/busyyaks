// Projects: sticky toolbar (search with the `/` shortcut, counted chips, match count, expand all), the folder
// tree, the New project form, clone jobs, and the boards summary.
import { bareSlash } from "../lib/keymap";
import { useEffect, useLayoutEffect, useMemo, useRef, useState, type FormEvent } from "react";
import { Link, useNavigate } from "react-router-dom";
import { apiPost, invalidate, useResource } from "../api";
import { useFlash } from "../components/Flash";
import { ProjectsTable, useTree } from "../components/ProjectsTable";
import { Select } from "../components/Select";
import { ErrorState, Loading, RefreshError } from "../components/States";
import { now, projectPath } from "../lib/format";
import { CHIPS, chipCounts, repos, type ChipKey, type Filter } from "../lib/tree";
import { useTitle } from "../lib/title";
import type { BoardsData, CreateResult, ProjectsData } from "../types";
import { capLine } from "../vendor/agents_kanban";
import { t, tx } from "../i18n/today";

export function Projects() {
  useTitle(t("projects.title"));
  const { data, error, loading, reload } = useResource<ProjectsData>("/api/projects");
  const [text, setText] = useState("");
  const [chips, setChips] = useState<Set<ChipKey>>(() => new Set());
  const filter = useMemo<Filter>(() => ({ text, chips }), [text, chips]);
  const tree = useTree(data?.tree, filter);
  const search = useRef<HTMLInputElement>(null);
  const bar = useRef<HTMLElement>(null);

  useLayoutEffect(() => {
    const el = bar.current;
    if (!el) return;
    const measure = () => document.documentElement.style.setProperty("--bar-h", `${el.offsetHeight}px`);
    measure();
    const ro = new ResizeObserver(measure);
    ro.observe(el);
    return () => {
      ro.disconnect();
      document.documentElement.style.setProperty("--bar-h", "0px");
    };
  }, [data]);

  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      const a = document.activeElement as HTMLElement | null;
      const typing = a && (/input|textarea|select/i.test(a.tagName) || a.isContentEditable);
      if (bareSlash(e) && search.current && a !== search.current && !typing && !document.querySelector(".menu")) {
        e.preventDefault();
        search.current.focus();
      }
      if (e.key === "Escape" && a === search.current && text) setText("");
    };
    document.addEventListener("keydown", onKey);
    return () => document.removeEventListener("keydown", onKey);
  }, [text]);

  if (loading) return <Loading what={t("projects.loading")} />;
  if (error && !data) return <ErrorState error={error} what={t("projects.loading")} retry={reload} />;
  if (!data) return null;
  const counts = chipCounts(repos(data.tree), now() - 7 * 86400);
  // the host-wide session count, once here instead of on every row's launch bar (the rows hide it)
  const cap = data.launches.types.length
    ? capLine(data.launches.concurrency, data.launches.sessions_error ?? data.launcher_error)
    : null;
  const toggleChip = (k: ChipKey) =>
    setChips((prev) => {
      const n = new Set(prev);
      if (n.has(k)) n.delete(k);
      else n.add(k);
      return n;
    });

  return (
    <>
      {error && <RefreshError error={error} retry={reload} />}
      {data.launcher_error && (
        <div className="flash bad">
          <i className="dot bad" />
          <span>{t("launcherDown", { error: data.launcher_error })}</span>
        </div>
      )}
      <h1>{t("projects.heading", { n: data.total })}</h1>
      <section className="toolbar card" ref={bar}>
        <label className="search">
          <input
            ref={search}
            type="search"
            placeholder={t("projects.filter")}
            aria-label={t("projects.filter")}
            autoComplete="off"
            spellCheck={false}
            value={text}
            onChange={(e) => setText(e.target.value)}
          />
          <kbd aria-hidden="true">/</kbd>
        </label>
        <div className="chips" role="group" aria-label={t("projects.quickFilters")}>
          {CHIPS.map((c) => (
            <button
              key={c.key}
              type="button"
              className="chip"
              aria-pressed={chips.has(c.key)}
              onClick={() => toggleChip(c.key)}
            >
              {t(`projects.chip.${c.key}`)} <b>{counts[c.key]}</b>
            </button>
          ))}
        </div>
        <span className="spacer" />
        {cap && (
          <span className={`count sessions-cap ${cap.tone}`} title={t("projects.capTitle")}>
            <i className={`dot ${cap.tone}`} /> {cap.text}
          </span>
        )}
        {/* the match count only while a filter is on: unfiltered it repeats the heading's total */}
        <span className="muted count" aria-live="polite">
          {tree.active ? `${tree.shown} / ${tree.total}` : ""}
        </span>
        {tree.hasFolders && (
          <button type="button" className="btn small" onClick={() => tree.setAll(tree.anyClosed)}>
            {tree.anyClosed ? t("projects.expandAll") : t("projects.collapseAll")}
          </button>
        )}
      </section>
      <ProjectsTable
        rows={tree.rows}
        expanded={tree.expanded}
        active={tree.active}
        shown={tree.shown}
        onToggle={tree.toggle}
        launches={data.launches}
        launcherError={data.launcher_error}
      />

      <h2>{t("projects.new")}</h2>
      <CreateForm data={data} />
      {data.jobs.length > 0 && (
        <div className="scroll">
          <table className="data jobs">
            <thead>
              <tr>
                <th>{t("projects.jobs.clone", { n: data.jobs.length })}</th>
                <th>{t("projects.jobs.into")}</th>
                <th>{t("projects.jobs.status")}</th>
                <th>{t("projects.jobs.log")}</th>
              </tr>
            </thead>
            <tbody>
              {[...data.jobs].reverse().map((j, i) => (
                <tr key={`${j.path}-${i}`}>
                  <td className="mono url" title={j.url}>
                    {j.url}
                  </td>
                  <td className="mono">{j.path.replace(/^\/projects\//, "")}</td>
                  <td className="status nowrap">
                    <span className={`dot ${j.status === "done" ? "ok" : j.status === "failed" ? "bad" : ""}`} />{" "}
                    {j.status}
                    {j.exit != null && t("projects.jobs.exit", { n: j.exit })}
                  </td>
                  <td className="mono muted log" title={j.tail ?? ""}>
                    {j.tail}
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}

      <Boards />
    </>
  );
}

function CreateForm({ data }: { data: ProjectsData }) {
  const navigate = useNavigate();
  const { setFlash } = useFlash();
  const [root, setRoot] = useState(data.roots[0]?.path ?? "");
  const [name, setName] = useState("");
  const [url, setUrl] = useState("");
  const [busy, setBusy] = useState(false);
  const rootLabel = (prefix: string) => (prefix === "" ? "./" : prefix);
  // never rejects: a failed create is reported in the flash (catch below)
  const submit = async (e: FormEvent): Promise<void> => {
    e.preventDefault();
    setBusy(true);
    try {
      const r = await apiPost<CreateResult>("/api/create", { root, name, url });
      invalidate("/api/projects");
      invalidate("/api/today");
      if (r.cloning) {
        setFlash({ ok: true, text: t("projects.cloning", { path: r.path }) });
      } else {
        const target = r.slug ? projectPath(r.slug) : "/projects";
        void navigate(target); // BrowserRouter: navigate returns nothing to await
        setFlash({ ok: true, text: t("projects.created", { path: r.path }), path: target });
      }
      setName("");
      setUrl("");
    } catch (err) {
      setFlash({
        ok: false,
        text: t("projects.createFailed", { error: err instanceof Error ? err.message : String(err) }),
      });
    } finally {
      setBusy(false);
    }
  };
  return (
    <form className="create card" onSubmit={(e) => void submit(e)}>
      <div className="field">
        <span className="lbl" id="root-lbl">
          {t("projects.folder")}
        </span>
        <div className="sel">
          <Select
            options={data.roots.map((r) => ({ value: r.path, label: rootLabel(r.prefix) }))}
            value={root}
            onChange={setRoot}
            ariaLabelledBy="root-lbl"
          />
        </div>
      </div>
      <label className="field">
        <span className="lbl">{t("projects.name")}</span>
        <input
          value={name}
          onChange={(e) => setName(e.target.value)}
          placeholder={t("projects.namePlaceholder")}
          pattern="[A-Za-z0-9][A-Za-z0-9._-]{0,99}"
          autoComplete="off"
          spellCheck={false}
        />
      </label>
      <label className="field grow">
        <span className="lbl">
          {t("projects.cloneUrl")} <span className="muted">{t("projects.cloneUrlHint")}</span>
        </span>
        <input
          value={url}
          onChange={(e) => setUrl(e.target.value)}
          placeholder={t("projects.cloneUrlPlaceholder")}
          autoComplete="off"
          spellCheck={false}
        />
      </label>
      <button
        className="btn primary"
        disabled={!!data.launcher_error || busy}
        title={data.launcher_error ? t("projects.launcherDown") : undefined}
      >
        {busy ? t("projects.creating") : t("projects.create")}
      </button>
    </form>
  );
}

function Boards() {
  const { data, error, loading, reload } = useResource<BoardsData>("/api/boards");
  return (
    <>
      <h2>
        {t("boards.heading")}
        {data ? ` · ${data.boards.length}` : ""}
        {data && (
          <span className="ak-root kb-h2-pills" style={data.theme}>
            <span
              className={`kb-waiting${data.waiting === 0 ? " zero" : ""}`}
              title={t("boards.waitingTitle", {
                columns: data.waiting_columns.map((k) => data.columns.find((c) => c.key === k)?.label ?? k).join(" + "),
              })}
            >
              {tx("boards.waiting", { n: <b>{data.waiting}</b> })}
            </span>
            {data.approved > 0 && (
              <span className="kb-held kb-carried" title={t("boards.approvedTitle")}>
                {tx("boards.approved", { n: <b>{data.approved}</b> })}
              </span>
            )}
          </span>
        )}
      </h2>
      {loading && <Loading what={t("boards.loading")} inline />}
      {error && !data && <ErrorState error={error} what={t("boards.loading")} retry={reload} />}
      {data && data.boards.length === 0 && <p className="muted">{t("boards.none")}</p>}
      {data && data.boards.length > 0 && (
        <div className="scroll ak-root" style={data.theme}>
          <table className="data kb-boards">
            <thead>
              <tr>
                <th>{t("repo")}</th>
                {data.columns.map((c) => (
                  <th className="n" key={c.key}>
                    <span className={`kb-pill kb-c-${c.key}`}>
                      <i />
                      {c.label}
                    </span>
                  </th>
                ))}
                <th className="n">{t("boards.waitingCol")}</th>
                <th className="n">{t("boards.total")}</th>
              </tr>
            </thead>
            <tbody>
              {data.boards.map((b) => (
                <tr key={b.project}>
                  <td>
                    <Link to={`${projectPath(b.project)}?tab=board`} title={b.columns.map((c) => c.label).join(" → ")}>
                      {b.project}
                    </Link>
                    {b.columns.some((c) => !data.columns.find((tc) => tc.key === c.key)) && (
                      <>
                        {" "}
                        <span
                          className="tag"
                          title={t("boards.ownColumnsTitle", {
                            columns: b.columns
                              .filter((c) => !data.columns.find((tc) => tc.key === c.key))
                              .map((c) => c.label)
                              .join(", "),
                          })}
                        >
                          {t("boards.ownColumns")}
                        </span>
                      </>
                    )}
                    {b.backlog_md && (
                      <>
                        {" "}
                        <span className="tag bmd">{t("boards.backlogMd")}</span>
                      </>
                    )}
                  </td>
                  {data.columns.map((c) => (
                    <td
                      key={c.key}
                      className={`n${(b.counts[c.key] ?? 0) === 0 ? " zero" : ""}`}
                      title={
                        b.counts[c.key] == null
                          ? t("boards.noColumn", { project: b.project, column: c.label })
                          : undefined
                      }
                    >
                      {b.counts[c.key] ?? "—"}
                    </td>
                  ))}
                  <td className={`n${b.waiting === 0 ? " zero" : " kb-wait-n"}`}>{b.waiting}</td>
                  <td className="n">
                    <b>{b.total}</b>
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
    </>
  );
}
