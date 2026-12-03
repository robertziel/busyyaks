// /settings — Agents & launchers: the launchers (the commands that start an agent session, each one on
// this host's allowlist) and the agent types (what a session is), saved as a new revision of the database's agent
// settings. The server validates (the engine + the allowlist) and its refusal is shown verbatim; Save is refused when
// someone saved in between (409: reload).
import { Select } from "../components/Select";
import { useEffect, useMemo, useState } from "react";
import { ApiError, apiPost, useResource } from "../api";
import { ErrorState, Loading } from "../components/States";
import { at } from "../lib/format";
import { useTitle } from "../lib/title";
import { t as tr } from "../i18n/settings";
import { AgentTile, CreateAgent, TypeDrawer } from "../components/AgentTypes";
import { SubagentModels } from "../components/SubagentModels";
import { RULES_PATH, type AgentRulesData } from "../lib/agentRules";
import {
  changedTypes,
  colorClashes,
  createdType,
  freeColor,
  fromDraft,
  invocationIndex,
  invocationLine,
  newLauncher,
  modelChoices,
  modelsOf,
  modelsText,
  fromPreset,
  presetsLeft,
  removeLauncher,
  renameLauncher,
  sameDoc,
  savedKeys,
  toDraft,
  typeCounts,
  withInvocation,
  type AgentDoc,
  type AgentSettingsData,
  type Invocation,
  type Draft,
  type Launcher,
  type Preset,
} from "../lib/agentSettings";

const KEY = "/api/settings/agents";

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
        <Select
          className="sel-btn wide"
          value={at < 0 ? "off" : String(at)}
          onChange={(v) => onChange(withInvocation(l, commands[Number(v)]!))}
          options={[
            ...(at < 0
              ? [{ value: "off", label: tr("common.notAllowlisted", { line: invocationLine(l) }), disabled: true }]
              : []),
            ...commands.map((c, i) => ({ value: String(i), label: invocationLine(c) })),
          ]}
        />
      </label>
      <label className="as-wide" title={tr("agents.launcherModelsTitle")}>
        {tr("agents.launcherModels")}{" "}
        <input
          value={modelsText(l.models)}
          placeholder={tr("agents.launcherModelsPlaceholder")}
          spellCheck={false}
          onChange={(e) => onChange({ ...l, models: modelsOf(e.target.value) })}
        />
      </label>
      <button type="button" className="btn small stop-btn" onClick={onRemove}>
        {tr("agents.remove")}
      </button>
    </fieldset>
  );
}

export function Settings() {
  useTitle(tr("agents.tabTitle"));
  const { data, error, loading, reload } = useResource<AgentSettingsData>(KEY);
  // what each saved type's sessions get (Settings → Agent rules): the tiles' skill counts; a failed read is said there
  const rules = useResource<AgentRulesData>(RULES_PATH);
  const [editing, setEditing] = useState<number | null>(null); // the draft type the drawer edits (by index)
  const [creating, setCreating] = useState(false);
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
  const changed = loaded ? changedTypes(draft, loaded) : draft.types.map(() => false);
  const saved = loaded ? savedKeys(loaded) : new Set<string>();
  const skillsWhy = {
    unsaved: tr("agents.skillsUnsaved"),
    unread: rules.error ? tr("agents.skillsUnread", { error: rules.error.message }) : tr("agents.skillsLoading"),
    missing: tr("agents.skillsMissing"),
  };
  const editType = editing !== null ? (draft.types[editing] ?? null) : null;
  const addType = (nt: Draft["types"][number]) => {
    setDraft({ ...draft, types: [...draft.types, { ...nt, color: freeColor(draft, data) }] });
    setCreating(false);
    setEditing(draft.types.length);
  };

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
      // the agent rules too: a type the save created or re-keyed is named only by a read made after it
      await Promise.all([reload(), rules.reload()]);
    } catch (e) {
      setSaveError(e instanceof ApiError ? `${e.status} · ${e.message}` : String(e));
    } finally {
      setSaving(false);
    }
  };

  return (
    <>
      <div className="as-head">
        <div>
          <h1>{tr("agents.heading")}</h1>
          <p className="muted as-sub">{tr("agents.sub")}</p>
        </div>
        <button type="button" className="btn primary" onClick={() => setCreating(true)}>
          {tr("agents.createAgent")}
        </button>
      </div>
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
        <h2>{tr("agents.typesHeading", { n: draft.types.length })}</h2>
        <p className="muted as-hint">{tr("agents.typesHint")}</p>
        <div className="as-grid">
          {draft.types.map((t, i) => (
            <AgentTile
              key={i}
              t={t}
              data={data}
              counts={typeCounts(t, saved.has(t.key.trim()) && !changed[i], rules.data?.agent_types ?? null)}
              skillsWhy={skillsWhy}
              clash={clashes[i]}
              changed={changed[i] ?? false}
              onOpen={() => setEditing(i)}
            />
          ))}
        </div>
      </section>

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

      <SubagentModels
        subagents={draft.subagents}
        launchers={draft.launchers}
        onChange={(subagents) => setDraft({ ...draft, subagents })}
      />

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

      <TypeDrawer
        t={editType}
        data={data}
        launchers={launcherKeys}
        choices={(k, cur) => modelChoices(draft.launchers, k, cur)}
        types={draft.types}
        clash={editing !== null ? clashes[editing] : undefined}
        dirty={dirty}
        saving={saving}
        error={saveError}
        onChange={(nt) => setDraft({ ...draft, types: draft.types.map((x, j) => (j === editing ? nt : x)) })}
        onRemove={() => {
          setDraft({ ...draft, types: draft.types.filter((_, j) => j !== editing) });
          setEditing(null);
        }}
        onSave={() => void save()}
        onDiscard={() => {
          discard();
          setEditing(null);
        }}
        onClose={() => setEditing(null)}
      />
      <CreateAgent
        open={creating}
        draft={draft}
        presets={presetsLeft(draft, data.presets)}
        onCreate={(key, label, description) => addType(createdType(draft, key, label, description))}
        onPreset={(p: Preset) => addType(fromPreset(draft, p))}
        onClose={() => setCreating(false)}
      />
    </>
  );
}
