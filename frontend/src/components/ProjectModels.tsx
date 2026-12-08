// The project Settings tab's Models: one row per agent type and subagent, one column per harness (launcher)
// it runs. A cell is the global model (Settings → Agents & launchers) or this project's override, marked; Clear takes
// the override away (the global value again). Save = POST …/models {base, doc}; 409 = saved elsewhere since.
import { useEffect, useState, type FormEvent } from "react";
import { ApiError, apiPost, useResource } from "../api";
import { t } from "../i18n/project";
import {
  cell,
  choices,
  modelsPath,
  overridden,
  rows,
  sameOverrides,
  setCell,
  type Overrides,
  type ProjectModelsData,
} from "../lib/projectModels";
import { SESSION } from "../lib/agentSettings";
import { Select } from "./Select";
import { ErrorState, Loading } from "./States";

const GLOBAL = ""; // the select's "use the global model" value

export function ProjectModels({ slug, onUnsaved }: { slug: string; onUnsaved: (n: number) => void }) {
  const key = modelsPath(slug);
  const { data, error, loading, reload } = useResource<ProjectModelsData>(key);
  const [form, setForm] = useState<Overrides | null>(null);
  const [loaded, setLoaded] = useState<ProjectModelsData | null>(null);
  const [saving, setSaving] = useState(false);
  const [status, setStatus] = useState<{ text: string; tone: string } | null>(null);
  const unsaved = form && loaded && !sameOverrides(form, loaded.overrides) ? 1 : 0;

  // the first read becomes the form; a newer one only while nothing is edited
  if (data && (!loaded || (!unsaved && data.revision?.id !== loaded.revision?.id))) {
    setForm(data.overrides);
    setLoaded(data);
  }
  useEffect(() => {
    onUnsaved(unsaved);
    return () => onUnsaved(0);
  }, [unsaved, onUnsaved]);

  if (loading) return <Loading what={t("models.loading")} />;
  if (error && !data) return <ErrorState error={error} what={t("models.loading")} retry={reload} />;
  if (!data || !form || !loaded) return null;

  const harnesses = Object.keys(loaded.harnesses);
  const save = async (e: FormEvent) => {
    e.preventDefault();
    if (saving || !unsaved) return;
    setSaving(true);
    setStatus(null);
    try {
      const d = await apiPost<ProjectModelsData>(key, { base: loaded.revision?.id ?? null, doc: form });
      setForm(d.overrides);
      setLoaded(d);
      setStatus({ text: t("models.saved", { id: d.revision?.id ?? "—" }), tone: "ok" });
      await reload();
    } catch (err) {
      const conflict = err instanceof ApiError && err.status === 409;
      const msg = err instanceof Error ? err.message : String(err);
      setStatus({ text: conflict ? t("models.conflict", { error: msg }) : msg, tone: "bad" });
    } finally {
      setSaving(false);
    }
  };

  return (
    <form className="pr pm" onSubmit={(e) => void save(e)} noValidate>
      <div className="pr-bar">
        <h2>{t("models.title")}</h2>
        <span className="pr-scope mono" role="status">
          {t("models.count", { n: overridden(form) })}
        </span>
      </div>
      <p className="pr-global">{t("models.hint")}</p>
      <div className="pm-scroll">
        <table className="as-preview pm-table">
          <thead>
            <tr>
              <th>{t("models.colAgent")}</th>
              {harnesses.map((h) => (
                <th key={h} className="mono">
                  {h}
                </th>
              ))}
            </tr>
          </thead>
          <tbody>
            {rows(loaded).map((r) => (
              <tr key={`${r.level}/${r.key}`}>
                <th scope="row">
                  {r.label} <code className="mono">{r.key}</code>{" "}
                  <span className="pm-level">{r.level === "types" ? t("models.type") : t("models.subagent")}</span>
                </th>
                {harnesses.map((h) => {
                  if (!r.harnesses.includes(h))
                    return <td key={h} className="pm-off" aria-label={t("models.notRun")} />;
                  const c = cell(loaded, form, r, h);
                  const label = t("models.cellLabel", { key: r.key, harness: h });
                  return (
                    <td key={h} className={c.override ? "pm-over" : undefined}>
                      <Select
                        ariaLabel={label}
                        value={c.override ?? GLOBAL}
                        disabled={saving}
                        onChange={(v) => setForm(setCell(form, r, h, v === GLOBAL ? null : v))}
                        options={[
                          {
                            value: GLOBAL,
                            label:
                              c.global === SESSION
                                ? t("models.globalSession")
                                : c.global
                                  ? t("models.global", { id: c.global })
                                  : t("models.globalNone"),
                          },
                          ...choices(loaded, h, c).map((id) => ({ value: id, label: id })),
                        ]}
                      />
                      {c.override && (
                        <>
                          {" "}
                          <span className="pm-tag">{t("models.overridden")}</span>{" "}
                          <button
                            type="button"
                            className="btn small"
                            disabled={saving}
                            aria-label={t("models.clearLabel", { key: r.key, harness: h })}
                            onClick={() => setForm(setCell(form, r, h, null))}
                          >
                            {t("models.clear")}
                          </button>
                        </>
                      )}
                    </td>
                  );
                })}
              </tr>
            ))}
          </tbody>
        </table>
      </div>
      <div className="pr-actions">
        <button type="submit" className="btn primary" disabled={!unsaved || saving}>
          {saving ? t("common.saving") : t("common.save")}
        </button>
        <button
          type="button"
          className="btn"
          disabled={!unsaved || saving}
          onClick={() => {
            setForm(loaded.overrides);
            setStatus(null);
          }}
        >
          {t("models.discard")}
        </button>
        <span className={`pr-status ${status?.tone ?? "muted"}`} role="status">
          {status?.text ??
            (loaded.revision
              ? t("models.revision", { id: loaded.revision.id, author: loaded.revision.author })
              : t("models.none"))}
        </span>
      </div>
    </form>
  );
}
