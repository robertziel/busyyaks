// /settings/daily-report — Daily report: how the daily report runs (schedule, cutoff, timeouts, gateway,
// models, runner), saved as a new revision of the database's daily report settings. The runner is one of this host's
// allowlisted entries (config/busyyaks.yml daily_report_runners); the server validates and its refusal is shown
// verbatim; Save is refused when someone saved in between (409: reload).
import { Select } from "../components/Select";
import { useEffect, useMemo, useState } from "react";
import { ApiError, apiPost, useResource } from "../api";
import { ErrorState, Loading } from "../components/States";
import { at } from "../lib/format";
import { useTitle } from "../lib/title";
import { t } from "../i18n/settings";
import {
  FIELDS,
  entryLine,
  fieldHint,
  fromDraft,
  hasRunner,
  pickRunner,
  sameDoc,
  toDraft,
  type DailyReportSettingsData,
  type Draft,
} from "../lib/dailyReportSettings";

const KEY = "/api/settings/daily-report";

export function DailyReportSettings() {
  useTitle(t("daily.tabTitle"));
  const { data, error, loading, reload } = useResource<DailyReportSettingsData>(KEY);
  const [draft, setDraft] = useState<Draft | null>(null);
  const [base, setBase] = useState<number | null | undefined>(undefined); // undefined = not loaded; null = none saved
  const [loadedFrom, setLoadedFrom] = useState<DailyReportSettingsData | null>(null);
  const [saveError, setSaveError] = useState<string | null>(null);
  const [saving, setSaving] = useState(false);

  const dirty = useMemo(
    () => !!draft && !!loadedFrom && !sameDoc(fromDraft(loadedFrom, draft), fromDraft(loadedFrom, toDraft(loadedFrom))),
    [draft, loadedFrom],
  );

  // a read of a NEWER revision becomes the form while nothing is edited; an edited form keeps its edits
  useEffect(() => {
    if (!data) return;
    const id = data.revision?.id ?? null;
    if (draft === null || base === undefined || (!dirty && (id ?? 0) > (base ?? 0))) {
      setDraft(toDraft(data));
      setBase(id);
      setLoadedFrom(data);
    }
  }, [data, draft, base, dirty]);

  if (loading) return <Loading what={t("daily.what")} />;
  if (error && !data) return <ErrorState error={error} what={t("daily.what")} retry={reload} />;
  if (!data || !draft || base === undefined || !loadedFrom) return null;

  const stale = (data.revision?.id ?? 0) > (base ?? 0);
  const discard = () => {
    setDraft(toDraft(data));
    setBase(data.revision?.id ?? null);
    setLoadedFrom(data);
    setSaveError(null);
  };
  const save = async () => {
    setSaving(true);
    setSaveError(null);
    try {
      const saved = await apiPost<DailyReportSettingsData>(KEY, {
        base,
        doc: fromDraft(loadedFrom, draft),
      });
      setDraft(toDraft(saved));
      setBase(saved.revision?.id ?? null);
      setLoadedFrom(saved);
      await reload();
    } catch (e) {
      setSaveError(e instanceof ApiError ? `${e.status} · ${e.message}` : String(e));
    } finally {
      setSaving(false);
    }
  };
  const field = (k: keyof Draft["fields"], v: string) => setDraft({ ...draft, fields: { ...draft.fields, [k]: v } });

  return (
    <>
      <h1>{t("daily.heading")}</h1>
      <p className="muted as-meta">
        {data.revision
          ? `${t("common.revisionMeta", { id: data.revision.id, author: data.revision.author, at: at(data.revision.at) })} · ${t("common.kept", { n: data.revisions })}`
          : t("daily.neverSaved")}{" "}
        · {t("daily.allowlist", { n: data.runners.length })}
        {stale && <b className="as-stale"> · {t("common.editingStale", { base: base ?? "" })}</b>}
      </p>
      {data.error && (
        <div className="flash bad" role="alert">
          <i className="dot bad" />
          <span>{t("daily.notConfigured", { error: data.error })}</span>
        </div>
      )}
      <div className="as-bar">
        <button
          type="button"
          className="btn primary"
          disabled={(!dirty && base !== null) || !hasRunner(draft) || saving}
          onClick={() => void save()}
        >
          {saving ? t("common.saving") : t("common.save")}
        </button>
        <button type="button" className="btn" disabled={!dirty || saving} onClick={discard}>
          {t("common.discard")}
        </button>
        <button type="button" className="btn" disabled={saving} onClick={() => void reload()}>
          {t("common.reload")}
        </button>
        {dirty && <span className="muted">{t("common.unsaved")}</span>}
      </div>
      {saveError && (
        <div className="flash bad" role="alert">
          <i className="dot bad" />
          <span>{saveError}</span>
        </div>
      )}

      <section className="card as-section">
        <h2>{t("daily.run")}</h2>
        <fieldset className="as-item">
          <legend>{t("daily.legendRun")}</legend>
          {FIELDS.map((k) => (
            <label key={k} className="as-wide" title={fieldHint(k)}>
              {k}{" "}
              <input
                value={draft.fields[k]}
                onChange={(e) => field(k, e.target.value)}
                spellCheck={false}
                placeholder={fieldHint(k)}
                inputMode={k === "probe_timeout" ? "numeric" : undefined}
              />
            </label>
          ))}
        </fieldset>
      </section>

      <section className="card as-section">
        <h2>{t("daily.runner")}</h2>
        <fieldset className="as-item">
          <legend>
            {draft.runner >= 0 ? data.runners[draft.runner]!.type : (draft.saved?.type ?? t("daily.none"))}
          </legend>
          <label className="as-wide">
            {t("daily.runs")}{" "}
            <Select
              className="sel-btn wide"
              value={draft.runner < 0 ? "off" : String(draft.runner)}
              onChange={(v) => setDraft(pickRunner(data, draft, Number(v)))}
              options={[
                ...(draft.runner < 0
                  ? [
                      {
                        value: "off",
                        disabled: true,
                        label: draft.saved
                          ? t("common.notAllowlisted", { line: String(draft.saved.type) })
                          : data.runners.length
                            ? t("daily.pickRunner")
                            : t("daily.noRunner"),
                      },
                    ]
                  : []),
                ...data.runners.map((r, i) => ({ value: String(i), label: entryLine(r) })),
              ]}
            />
          </label>
          {Object.keys(draft.extra).map((k) => (
            <label key={k} className="as-wide">
              {k}{" "}
              <input
                value={draft.extra[k]}
                onChange={(e) =>
                  setDraft({
                    ...draft,
                    extra: { ...draft.extra, [k]: e.target.value },
                  })
                }
                inputMode="numeric"
                spellCheck={false}
              />
            </label>
          ))}
        </fieldset>
      </section>

      {data.history.length > 0 && (
        <section className="card as-section">
          <h2>
            {t("common.history", { n: data.revisions })}
            {data.revisions > data.history.length && t("common.historyNewest", { n: data.history.length })}
          </h2>
          <table className="as-preview">
            <thead>
              <tr>
                <th>{t("common.colRevision")}</th>
                <th>{t("common.colAuthor")}</th>
                <th>{t("common.colSaved")}</th>
              </tr>
            </thead>
            <tbody>
              {data.history.map((h) => (
                <tr key={h.id}>
                  <td>{h.id}</td>
                  <td>{h.author}</td>
                  <td>{at(h.at)}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </section>
      )}
    </>
  );
}
