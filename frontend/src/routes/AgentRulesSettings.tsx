// /settings/agent-rules — Agent rules: busyyaks's OWN skills layers, i.e. every global markdown a session busyyaks
// launches gets (GET /api/settings/agent-rules, read by bin/launcher from the checkout it launches from). Top: the agent
// types — what each is (its purpose, from the agent settings) and the files its entry skill holds, in launch order.
// Then one full-width card per FILE, grouped by who gets it (every session · per agent type · on demand · this
// deployment), each editable: Save → POST {files: {path: {base, body}}} → the writer service writes the checkout (the
// launch's own checks first; 409 = changed on disk, 422 = refused, verbatim). The files are tracked in the busyyaks
// repo: a save leaves an uncommitted change, said with the list — never a commit.
import { useState, type FormEvent } from "react";
import { Link } from "react-router-dom";
import { ApiError, apiGet, apiPost, useResource } from "../api";
import { RuleCard } from "../components/RuleCard";
import { ErrorState, Loading } from "../components/States";
import {
  anchor,
  budget,
  bytes,
  changedPaths,
  changes,
  editedWhere,
  fieldRefusal,
  gitTag,
  groups,
  openSet,
  purpose,
  RULES_PATH,
  role,
  saveRefusal,
  SOURCE_LABEL,
  stripFront,
  toDraft,
  toggleOpen,
  typeTitle,
  uncommitted,
  what,
  whoGets,
  type AgentRulesData,
  type Draft,
} from "../lib/agentRules";
import { useTitle } from "../lib/title";
import { t, tx } from "../i18n/settings";
import { locale } from "../vendor/agents_kanban";

type Form = { loaded: AgentRulesData; draft: Draft };

// the agent types and the order their entry skill holds the files
export function TypesTable({ data }: { data: AgentRulesData }) {
  const all = data.agent_types;
  return (
    <section className="card ar-types" aria-labelledby="ar-types-h">
      <h2 id="ar-types-h">{t("rules.typesHeading")}</h2>
      <ol className="ar-type-list">
        {all.map((ty) => (
          <li key={ty.key} className={`ar-type ${role(ty, all)}`}>
            <div className="ar-type-head">
              <b className="ar-type-name">{typeTitle(ty)}</b>
              <code className="ar-type-key">{ty.key}</code>
              <span className="ar-type-purpose">{purpose(ty, all)}</span>
              <span className="ar-type-bytes mono" title={t("rules.bytesTitle")}>
                {t("rules.bytes", {
                  n: (ty.start_bytes ?? 0).toLocaleString(locale()),
                  max: data.limits.max_start_bytes.toLocaleString(locale()),
                })}
              </span>
            </div>
            <ol className="ar-order">
              {(ty.start ?? []).map((p) => (
                <li key={p}>
                  <a href={`#${anchor(p)}`} className="mono">
                    {p}
                  </a>
                </li>
              ))}
              <li className="muted">
                {tx("rules.projectAdds", {
                  file: <code>.busyyaks/skills/agents/{ty.key}.md</code>,
                  mode: <code>mode: replace</code>,
                })}
              </li>
            </ol>
            {(ty.on_demand ?? []).length > 0 && (
              <p className="ar-ondemand muted">
                {tx("rules.onDemand", {
                  skills: (ty.on_demand ?? []).map((s, i) => (
                    <span key={s}>
                      {i > 0 && ", "}
                      <code>{s}</code>
                    </span>
                  )),
                })}
              </p>
            )}
          </li>
        ))}
      </ol>
    </section>
  );
}

export function AgentRulesView({
  data,
  form,
  open,
  saving,
  status,
  onLoadNewest = null,
  onToggle,
  onChange,
}: {
  data: AgentRulesData;
  form: Form;
  open: string[];
  saving: boolean;
  status: { tone: string; text: string };
  onLoadNewest?: (() => void) | null; // a 409: the files on disk moved — load them (drops the edits)
  onToggle: (id: string) => void;
  onChange: (path: string, v: string) => void;
}) {
  const { loaded, draft } = form;
  const changed = changedPaths(draft, loaded);
  const dirty = uncommitted(data);
  return (
    <>
      <div className="ar-bar">
        <h1>{t("rules.heading")}</h1>
        <span className="ar-checkout mono" title={data.checkout.host}>
          {data.checkout.host}
        </span>
        <span className="muted ar-scope">{t("rules.scope")}</span>
      </div>
      {!data.checkout.mount && (
        <div className="flash bad" role="status">
          <i className="dot" />
          <span>{t("rules.readOnly", { error: data.checkout.error ?? "" })}</span>
        </div>
      )}
      {dirty && (
        <div className="flash warn" role="status">
          <i className="dot" />
          <span>
            {dirty.text} · {dirty.paths.join(" · ")}
          </span>
        </div>
      )}
      {data.git_error && data.checkout.mount && (
        <div className="flash bad" role="status">
          <i className="dot" />
          <span>{t("rules.gitUnknown", { error: data.git_error })}</span>
        </div>
      )}
      <TypesTable data={data} />
      {groups(loaded).map((g) => (
        <section key={g.key} className="ar-group" aria-labelledby={`ar-g-${g.key}`}>
          <header className="ar-group-head">
            <h2 id={`ar-g-${g.key}`}>{g.title}</h2>
            <span className="muted">{g.note}</span>
          </header>
          {g.files.map((f) => {
            const id = anchor(f.path);
            const value = draft[f.path] ?? "";
            const isChanged = changed.includes(f.path);
            const b = budget({ ...f, body: value }, loaded);
            return (
              <RuleCard
                key={f.path}
                id={id}
                path={f.path}
                what={what(f, loaded.agent_types)}
                who={whoGets(f, loaded.agent_types)}
                source={SOURCE_LABEL[f.source]}
                where={editedWhere(f)}
                size={{ n: f.kind === "core" ? bytes(stripFront(value)) : bytes(value), max: b.max, tip: b.tip }}
                git={gitTag(f.git, isChanged)}
                value={value}
                html={f.html}
                changed={isChanged}
                refusal={isChanged ? fieldRefusal(f, value, loaded) : null}
                error={f.error}
                readOnly={saving || !data.checkout.mount}
                open={open.includes(id)}
                onToggle={() => onToggle(id)}
                onChange={(v) => onChange(f.path, v)}
              />
            );
          })}
        </section>
      ))}
      <div className="ar-actions">
        <button className="btn primary" disabled={!!saveRefusal(draft, loaded) || saving} aria-describedby="ar-why">
          {saving ? t("common.saving") : changed.length ? t("rules.saveN", { n: changed.length }) : t("common.save")}
        </button>
        <span id="ar-why" className={`ar-status ${status.tone}`} role="status">
          {status.text}
        </span>
        {onLoadNewest && (
          <button type="button" className="btn small" onClick={onLoadNewest}>
            {t("rules.loadNewest")}
          </button>
        )}
      </div>
      <p className="muted ar-foot">
        {tx("rules.foot", {
          file: <code>.busyyaks/skills/agents/&lt;type&gt;.md</code>,
          projects: <Link to="/projects">{t("rules.projects")}</Link>,
        })}
      </p>
    </>
  );
}

export function AgentRulesSettings() {
  useTitle(t("rules.tabTitle"));
  const { data, error, loading, reload } = useResource<AgentRulesData>(RULES_PATH);
  const [form, setForm] = useState<Form | null>(null);
  // a link to one file (#rule-…) opens its card
  const [open, setOpen] = useState<string[]>(() => {
    const opened = openSet();
    const id = window.location.hash.slice(1);
    return id.startsWith("rule-") && !opened.includes(id) ? [...opened, id] : opened;
  });
  const [saving, setSaving] = useState(false);
  const [saveError, setSaveError] = useState<{ status: number; text: string } | null>(null);
  const [saved, setSaved] = useState<string[] | null>(null);

  // the first read becomes the form; a newer one only while nothing is edited
  const [seen, setSeen] = useState<AgentRulesData | null>(null);
  if (data && data !== seen) {
    setSeen(data); // state adjusted while rendering, once per read
    setForm((f) => (!f || changedPaths(f.draft, f.loaded).length === 0 ? { loaded: data, draft: toDraft(data) } : f));
  }

  if (loading) return <Loading what={t("rules.what")} />;
  if (error && !data) return <ErrorState error={error} what={t("rules.what")} retry={reload} />;
  if (!data || !form) return null;

  const refusal = saveRefusal(form.draft, form.loaded);
  const status = saveError
    ? {
        tone: "bad",
        text:
          saveError.status === 409
            ? t("rules.conflict", { text: saveError.text })
            : saveError.status === 422
              ? t("rules.refused", { text: saveError.text })
              : t("rules.failed", { status: saveError.status || t("rules.noAnswer"), text: saveError.text }),
      }
    : saved
      ? { tone: "ok", text: t("rules.written", { paths: saved.join(", ") }) }
      : { tone: "muted", text: refusal ?? "" };
  const save = async (e: FormEvent) => {
    e.preventDefault();
    if (refusal || saving) return;
    setSaving(true);
    setSaveError(null);
    try {
      const names = changedPaths(form.draft, form.loaded);
      const next = await apiPost<AgentRulesData>(RULES_PATH, { files: changes(form.draft, form.loaded) });
      setForm({ loaded: next, draft: toDraft(next) });
      setSaved(names);
      await reload();
    } catch (err) {
      setSaveError(
        err instanceof ApiError ? { status: err.status, text: err.message } : { status: 0, text: String(err) },
      );
    } finally {
      setSaving(false);
    }
  };
  const loadNewest = async () => {
    try {
      const fresh = await apiGet<AgentRulesData>(RULES_PATH);
      setForm({ loaded: fresh, draft: toDraft(fresh) });
      setSaveError(null);
      await reload();
    } catch (err) {
      setSaveError(
        err instanceof ApiError ? { status: err.status, text: err.message } : { status: 0, text: String(err) },
      );
    }
  };
  return (
    <form className="ar" onSubmit={(e) => void save(e)} noValidate>
      <AgentRulesView
        data={data}
        form={form}
        open={open}
        saving={saving}
        status={status}
        onLoadNewest={saveError?.status === 409 ? () => void loadNewest() : null}
        onToggle={(id) => setOpen((o) => toggleOpen(id, o))}
        onChange={(p, v) => {
          setForm({ loaded: form.loaded, draft: { ...form.draft, [p]: v } });
          setSaveError(null);
          setSaved(null);
        }}
      />
    </form>
  );
}
