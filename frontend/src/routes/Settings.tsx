// /settings — Agents & launchers: the launchers (the commands that start an agent session, each one on
// this host's allowlist) and the agent types (what a session is), saved as a new revision of the database's agent
// settings. The server validates (the engine + the allowlist) and its refusal is shown verbatim; Save is refused when
// someone saved in between (409: reload).
import { useEffect, useMemo, useState, type CSSProperties } from "react";
import { ApiError, apiPost, useResource } from "../api";
import { ErrorState, Loading } from "../components/States";
import { at } from "../lib/format";
import { useTitle } from "../lib/title";
import { t as tr } from "../i18n/settings";
import { AgentFace, typeToken } from "../vendor/agents_kanban";
import {
  COLUMN_TYPES,
  colorClashes,
  faceColor,
  freeColor,
  typeTags,
  fromDraft,
  invocationIndex,
  leadChoices,
  invocationLine,
  newLauncher,
  newType,
  fromPreset,
  presetsLeft,
  removeLauncher,
  renameLauncher,
  sameDoc,
  toDraft,
  toggleLauncher,
  withInvocation,
  type AgentDoc,
  type AgentSettingsData,
  type Invocation,
  type Draft,
  type Launcher,
  type TypeDraft,
} from "../lib/agentSettings";

const KEY = "/api/settings/agents";

function Checks({
  name,
  all,
  on,
  onChange,
}: {
  name: string;
  all: readonly string[];
  on: string[];
  onChange: (v: string[]) => void;
}) {
  return (
    <span className="as-checks" role="group" aria-label={name}>
      {all.map((v) => (
        <label key={v}>
          <input
            type="checkbox"
            checked={on.includes(v)}
            onChange={(e) => onChange(e.target.checked ? [...on, v] : on.filter((x) => x !== v))}
          />{" "}
          {v}
        </label>
      ))}
    </span>
  );
}

const capOf = (v: string): number | null => (v.trim() === "" ? null : Number(v));

function LauncherRow({
  l,
  commands,
  onChange,
  onRename,
  onRemove,
}: {
  l: Launcher;
  commands: Invocation[];
  onChange: (l: Launcher) => void;
  onRename: (key: string) => void;
  onRemove: () => void;
}) {
  // the launcher IS one of the host's allowlisted invocations (kind, command, args, via shell); only its key and label
  // are the dashboard's. One that matches none (the host list changed since it was saved) is shown, never selectable.
  const at = invocationIndex(commands, l);
  return (
    <fieldset className="as-item">
      <legend>{l.key || tr("agents.newLauncher")}</legend>
      <label>
        {tr("agents.key")} <input value={l.key} onChange={(e) => onRename(e.target.value)} spellCheck={false} />
      </label>
      <label>
        {tr("agents.label")} <input value={l.label} onChange={(e) => onChange({ ...l, label: e.target.value })} />
      </label>
      <label className="as-wide">
        {tr("agents.runs")}{" "}
        <select
          value={at < 0 ? "off" : String(at)}
          onChange={(e) => onChange(withInvocation(l, commands[Number(e.target.value)]!))}
        >
          {at < 0 && (
            <option value="off" disabled>
              {tr("common.notAllowlisted", { line: invocationLine(l) })}
            </option>
          )}
          {commands.map((c, i) => (
            <option key={i} value={String(i)}>
              {invocationLine(c)}
            </option>
          ))}
        </select>
      </label>
      <button type="button" className="btn small stop-btn" onClick={onRemove}>
        {tr("agents.remove")}
      </button>
    </fieldset>
  );
}

// a type's face as every board draws it, in the colour the draft gives it (a session name as the eyes' seed)
export function TypeFace({
  t,
  css,
  size = 28,
}: {
  t: Pick<TypeDraft, "key" | "label">;
  css: string | null;
  size?: number;
}) {
  const key = t.key.trim() || "new";
  const style = (css ? { [typeToken(key)]: css } : {}) as CSSProperties;
  return (
    <span className="as-face" style={style}>
      <AgentFace
        name={`${key}-sample`}
        type={key}
        size={size}
        title={tr("agents.faceTitle", { name: t.label || key })}
      />
    </span>
  );
}

// the colour of a type's faces — one of the palette (skin tokens: it reads in every skin), or none of its
// own (the theme's for the key, else a hue from the key)
function ColorPick({
  t,
  data,
  clash,
  onChange,
}: {
  t: TypeDraft;
  data: AgentSettingsData;
  clash: string[] | undefined;
  onChange: (color: string) => void;
}) {
  const fallback = data.face_theme[t.key.trim()];
  return (
    <div className="as-wide">
      {tr("agents.colour")}
      <span
        className="as-swatches"
        role="radiogroup"
        aria-label={tr("agents.colourGroup", { name: t.key || tr("agents.newType") })}
      >
        <button
          type="button"
          role="radio"
          aria-checked={t.color === ""}
          className={`as-swatch auto${t.color === "" ? " on" : ""}`}
          style={fallback ? ({ "--sw": fallback } as CSSProperties) : undefined}
          title={fallback ? tr("agents.swatchThemeTitle") : tr("agents.swatchAutoTitle")}
          onClick={() => onChange("")}
        >
          {fallback ? tr("agents.swatchTheme") : tr("agents.swatchAuto")}
        </button>
        {Object.entries(data.colors).map(([name, css]) => (
          <button
            key={name}
            type="button"
            role="radio"
            aria-checked={t.color === name}
            aria-label={name}
            title={name}
            className={`as-swatch${t.color === name ? " on" : ""}`}
            style={{ "--sw": css } as CSSProperties}
            onClick={() => onChange(name)}
          />
        ))}
      </span>
      {clash && <span className="as-clash">{tr("agents.sameColour", { types: clash.join(", ") })}</span>}
    </div>
  );
}

function TypeCard({
  t,
  data,
  launchers,
  types,
  clash,
  startOpen,
  onChange,
  onRemove,
}: {
  t: TypeDraft;
  data: AgentSettingsData;
  launchers: string[];
  types: TypeDraft[];
  clash: string[] | undefined;
  startOpen: boolean;
  onChange: (t: TypeDraft) => void;
  onRemove: () => void;
}) {
  const [open, setOpen] = useState(startOpen);
  return (
    <details className="as-type" open={open} onToggle={(e) => setOpen(e.currentTarget.open)}>
      <summary>
        <TypeFace t={t} css={faceColor(t, data)} />
        <span className="as-type-name">
          <b>{t.label || t.key || tr("agents.newType")}</b>{" "}
          <code className="mono">{t.key || tr("agents.noKeyYet")}</code>
        </span>
        <span className="as-tags">
          {typeTags(t).map((x) => (
            <span key={x} className="as-tag">
              {x}
            </span>
          ))}
          {clash && <span className="as-tag warn">{tr("agents.colourShared")}</span>}
        </span>
      </summary>
      <div className="as-groups">
        <fieldset className="as-item">
          <legend>{tr("agents.legendName")}</legend>
          <label>
            {tr("agents.label")} <input value={t.label} onChange={(e) => onChange({ ...t, label: e.target.value })} />
          </label>
          <label title={tr("agents.keyTitle")}>
            {tr("agents.key")}{" "}
            <input value={t.key} onChange={(e) => onChange({ ...t, key: e.target.value })} spellCheck={false} />
          </label>
          <ColorPick t={t} data={data} clash={clash} onChange={(color) => onChange({ ...t, color })} />
        </fieldset>

        <fieldset className="as-item">
          <legend>{tr("agents.legendPlace")}</legend>
          <label title={tr("agents.underTitle")}>
            {tr("agents.runsUnder")}{" "}
            <select value={t.under} onChange={(e) => onChange({ ...t, under: e.target.value })}>
              <option value="">{tr("agents.noLead")}</option>
              {leadChoices(types, t).map((k) => (
                <option key={k} value={k}>
                  {k}
                </option>
              ))}
            </select>
          </label>
          <div className="as-wide">
            <span className="as-checks">
              <label title={tr("agents.standaloneTitle")}>
                <input
                  type="checkbox"
                  checked={t.standalone}
                  onChange={(e) => onChange({ ...t, standalone: e.target.checked })}
                />{" "}
                {tr("agents.standalone")}
              </label>
              <label title={tr("agents.optInTitle")}>
                <input
                  type="checkbox"
                  checked={t.optIn}
                  onChange={(e) => onChange({ ...t, optIn: e.target.checked })}
                />{" "}
                {tr("agents.optIn")}
              </label>
            </span>
          </div>
          <div className="as-wide">
            {tr("agents.takes")}{" "}
            <Checks
              name={tr("agents.takesGroup", { key: t.key })}
              all={COLUMN_TYPES}
              on={t.takes}
              onChange={(v) => onChange({ ...t, takes: v })}
            />
          </div>
        </fieldset>

        <fieldset className="as-item">
          <legend>{tr("agents.legendLaunch")}</legend>
          <div className="as-wide">
            {tr("agents.launchers")}{" "}
            <span className="as-checks" role="group" aria-label={tr("agents.launchersGroup", { key: t.key })}>
              {launchers.map((k) => (
                <label key={k}>
                  <input
                    type="checkbox"
                    checked={t.launchers.includes(k)}
                    onChange={(e) => onChange(toggleLauncher(t, k, e.target.checked))}
                  />{" "}
                  {k}
                </label>
              ))}
            </span>
          </div>
          {t.launchers.map((k) => (
            <label key={k}>
              {tr("agents.modelOn", { launcher: k })}{" "}
              <input
                value={t.models[k] ?? ""}
                placeholder={tr("agents.modelPlaceholder")}
                spellCheck={false}
                onChange={(e) => onChange({ ...t, models: { ...t.models, [k]: e.target.value } })}
              />
            </label>
          ))}
          <label title={tr("agents.launchableTitle")}>
            <span>
              <input
                type="checkbox"
                checked={t.launchable}
                onChange={(e) => onChange({ ...t, launchable: e.target.checked })}
              />{" "}
              {tr("agents.launchable")}
            </span>
          </label>
          <label title={tr("agents.buttonTextTitle")}>
            {tr("agents.buttonText")}{" "}
            <input
              value={t.launchLabel}
              placeholder={t.label || tr("agents.buttonTextPlaceholder")}
              disabled={!t.launchable}
              onChange={(e) => onChange({ ...t, launchLabel: e.target.value })}
            />
          </label>
        </fieldset>

        <fieldset className="as-item">
          <legend>{tr("agents.legendNames")}</legend>
          <label>
            {tr("agents.agentName")}{" "}
            <input value={t.agent_name} onChange={(e) => onChange({ ...t, agent_name: e.target.value })} />
          </label>
          <label>
            {tr("agents.tmuxSession")}{" "}
            <input value={t.session_name} onChange={(e) => onChange({ ...t, session_name: e.target.value })} />
          </label>
          <label title={tr("agents.noCap")}>
            {tr("agents.max")}{" "}
            <input
              type="number"
              min={0}
              value={t.max ?? ""}
              onChange={(e) => onChange({ ...t, max: capOf(e.target.value) })}
            />
          </label>
          <label title={tr("agents.noCap")}>
            {tr("agents.maxPerProject")}{" "}
            <input
              type="number"
              min={0}
              value={t.max_per_project ?? ""}
              onChange={(e) => onChange({ ...t, max_per_project: capOf(e.target.value) })}
            />
          </label>
        </fieldset>

        <fieldset className="as-item">
          <legend>{tr("agents.legendPrompt")}</legend>
          <label className="as-wide">
            <span>
              <input
                type="checkbox"
                checked={t.hasPrompt}
                onChange={(e) => onChange({ ...t, hasPrompt: e.target.checked })}
              />{" "}
              {tr("agents.prompt", { vars: "{slug} {dir} {session} {agent} {type} {cards}" })}
            </span>
            {t.hasPrompt && (
              <textarea
                rows={6}
                value={t.prompt}
                spellCheck={false}
                onChange={(e) => onChange({ ...t, prompt: e.target.value })}
              />
            )}
          </label>
        </fieldset>
      </div>
      <button type="button" className="btn small stop-btn" onClick={onRemove}>
        {tr("agents.removeType", { name: t.label || t.key || tr("agents.thisType") })}
      </button>
    </details>
  );
}

export function Settings() {
  useTitle(tr("agents.tabTitle"));
  const { data, error, loading, reload } = useResource<AgentSettingsData>(KEY);
  const [draft, setDraft] = useState<Draft | null>(null);
  const [base, setBase] = useState<number | null>(null);
  const [saveError, setSaveError] = useState<string | null>(null);
  const [saving, setSaving] = useState(false);

  // the doc the form was built from: the draft is "edited" only when it differs from this
  const [loaded, setLoaded] = useState<AgentDoc | null>(null);
  const dirty = useMemo(
    () => !!draft && !!loaded && !sameDoc(fromDraft(draft), fromDraft(toDraft(loaded))),
    [draft, loaded],
  );

  // a read of a NEWER revision (first load, Reload, another tab's save) becomes the form while nothing is edited;
  // an edited form keeps its edits and shows the stale marker instead
  useEffect(() => {
    if (!data) return;
    if (draft === null || base === null || (!dirty && data.revision.id > base)) {
      setDraft(toDraft(data.doc));
      setBase(data.revision.id);
      setLoaded(data.doc);
    }
  }, [data, draft, base, dirty]);

  if (loading) return <Loading what={tr("agents.what")} />;
  if (error && !data) return <ErrorState error={error} what={tr("agents.what")} retry={reload} />;
  if (!data || !draft || base === null) return null;

  const stale = data.revision.id > base; // a NEWER revision than the form's (right after a save the cached read is the older one)
  const launcherKeys = draft.launchers.map((l) => l.key);
  const clashes = colorClashes(draft, data);

  const discard = () => {
    setDraft(toDraft(data.doc));
    setBase(data.revision.id);
    setLoaded(data.doc);
    setSaveError(null);
  };
  const save = async () => {
    setSaving(true);
    setSaveError(null);
    try {
      // the form takes the saved revision from the answer itself (the cached read is still the old one until reload)
      const saved = await apiPost<AgentSettingsData>(KEY, { base, doc: fromDraft(draft) });
      setDraft(toDraft(saved.doc));
      setBase(saved.revision.id);
      setLoaded(saved.doc);
      await reload();
    } catch (e) {
      setSaveError(e instanceof ApiError ? `${e.status} · ${e.message}` : String(e));
    } finally {
      setSaving(false);
    }
  };

  return (
    <>
      <h1>{tr("agents.heading")}</h1>
      <p className="muted as-meta">
        {tr("common.revisionMeta", { id: data.revision.id, author: data.revision.author, at: at(data.revision.at) })} ·{" "}
        {tr("common.kept", { n: data.history.length })} · {tr("agents.allowlist", { n: data.commands.length })}
        {stale && <b className="as-stale"> · {tr("common.editingStale", { base })}</b>}
      </p>
      {data.error && (
        <div className="flash bad" role="alert">
          <i className="dot bad" />
          <span>{tr("agents.notRunning", { error: data.error })}</span>
        </div>
      )}
      <div className="as-bar">
        <button type="button" className="btn primary" disabled={!dirty || saving} onClick={() => void save()}>
          {saving ? tr("common.saving") : tr("common.save")}
        </button>
        <button type="button" className="btn" disabled={!dirty || saving} onClick={discard}>
          {tr("common.discard")}
        </button>
        <button
          type="button"
          className="btn"
          disabled={saving}
          onClick={() => void reload()} // a newer revision then becomes the form unless it is edited (effect above)
        >
          {tr("common.reload")}
        </button>
        {dirty && <span className="muted">{tr("common.unsaved")}</span>}
      </div>
      {saveError && (
        <div className="flash bad" role="alert">
          <i className="dot bad" />
          <span>{saveError}</span>
        </div>
      )}

      <section className="card as-section">
        <h2>{tr("agents.launchersHeading", { n: draft.launchers.length })}</h2>
        {draft.launchers.map((l, i) => (
          <LauncherRow
            key={i}
            l={l}
            commands={data.commands}
            onChange={(nl) => setDraft({ ...draft, launchers: draft.launchers.map((x, j) => (j === i ? nl : x)) })}
            onRename={(k) => setDraft(renameLauncher(draft, i, k))}
            onRemove={() => setDraft(removeLauncher(draft, i))}
          />
        ))}
        <button
          type="button"
          className="btn small"
          onClick={() => setDraft({ ...draft, launchers: [...draft.launchers, newLauncher(data.commands)] })}
        >
          {tr("agents.addLauncher")}
        </button>
      </section>

      <section className="card as-section">
        <h2>{tr("agents.typesHeading", { n: draft.types.length })}</h2>
        <p className="muted as-hint">{tr("agents.typesHint")}</p>
        {draft.types.map((t, i) => (
          <TypeCard
            key={i}
            t={t}
            data={data}
            launchers={launcherKeys}
            types={draft.types}
            clash={clashes[i]}
            startOpen={i >= (loaded?.agent_types.length ?? 0)}
            onChange={(nt) => setDraft({ ...draft, types: draft.types.map((x, j) => (j === i ? nt : x)) })}
            onRemove={() => setDraft({ ...draft, types: draft.types.filter((_, j) => j !== i) })}
          />
        ))}
        <div className="as-bar">
          <button
            type="button"
            className="btn small"
            onClick={() =>
              setDraft({
                ...draft,
                types: [...draft.types, { ...newType(draft.launchers), color: freeColor(draft, data) }],
              })
            }
          >
            {tr("agents.addType")}
          </button>
          {presetsLeft(draft, data.presets).map((p) => (
            <button
              key={p.key}
              type="button"
              className="btn small"
              title={p.description}
              onClick={() =>
                setDraft({
                  ...draft,
                  types: [...draft.types, { ...fromPreset(draft, p), color: freeColor(draft, data) }],
                })
              }
            >
              {tr("agents.addPreset", { label: p.label })}
            </button>
          ))}
        </div>
      </section>

      <section className="card as-section">
        <h2>{tr("agents.commandsHeading", { id: data.revision.id })}</h2>
        <table className="as-preview">
          <thead>
            <tr>
              <th>{tr("agents.colType")}</th>
              <th>{tr("agents.colLauncher")}</th>
              <th title={tr("agents.argvTitle")}>{tr("agents.argvHead")}</th>
            </tr>
          </thead>
          <tbody>
            {data.preview.map((p) => (
              <tr key={`${p.type}/${p.launcher}`}>
                <td>{p.type}</td>
                <td>{p.launcher}</td>
                <td>
                  <code>{p.argv.join(" ")}</code>
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      </section>
    </>
  );
}
