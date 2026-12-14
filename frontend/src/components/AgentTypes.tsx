// Settings → Agents & launchers, the agent types: one tile per type — its face in
// its colour, name, key, what it is, its description, counts — a click opens the type's editor in a drawer, "Create
// agent" asks key / label / description (or starts from a preset) and opens the new type's drawer. Every edit stays
// in the page's draft: the page's Save writes the revision (the drawer carries the same Save / Discard).
import { Select } from "./Select";
import { useEffect, useRef, useState, type CSSProperties, type ReactNode } from "react";
import { t as tr } from "../i18n/settings";
import { AgentFace, typeToken } from "../vendor/agents_kanban";
import {
  COLUMN_TYPES,
  createRefusal,
  faceColor,
  isLeadType,
  leadChoices,
  toggleLauncher,
  typeTags,
  type AgentSettingsData,
  type Preset,
  type SkillsUnknown,
  type TypeCounts,
  type TypeDraft,
} from "../lib/agentSettings";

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

// the type's whole editor (the drawer's body): name, place on the board, launch, names & caps, prompt
function TypeEditor({
  t,
  data,
  launchers,
  choices,
  types,
  clash,
  onChange,
}: {
  t: TypeDraft;
  data: AgentSettingsData;
  launchers: string[];
  choices: (launcher: string, current: string) => string[]; // the ids that launcher's harness runs
  types: TypeDraft[];
  clash: string[] | undefined;
  onChange: (t: TypeDraft) => void;
}) {
  const isLead = isLeadType(types, t.key);
  return (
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
        <label className="as-wide" title={tr("agents.descriptionTitle")}>
          {tr("agents.description")}{" "}
          <input
            value={t.description}
            maxLength={200}
            placeholder={tr("agents.descriptionPlaceholder")}
            onChange={(e) => onChange({ ...t, description: e.target.value })}
          />
        </label>
        <ColorPick t={t} data={data} clash={clash} onChange={(color) => onChange({ ...t, color })} />
      </fieldset>

      <fieldset className="as-item">
        <legend>{tr("agents.legendPlace")}</legend>
        <label className="as-wide" title={tr("agents.underTitle")}>
          {tr("agents.runsUnder")}{" "}
          <Select
            className="sel-btn wide"
            value={t.under}
            onChange={(under) => onChange({ ...t, under })}
            options={[
              { value: "", label: tr("agents.noLead") },
              ...leadChoices(types, t).map((k) => ({ value: k, label: k })),
            ]}
          />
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
              <input type="checkbox" checked={t.optIn} onChange={(e) => onChange({ ...t, optIn: e.target.checked })} />{" "}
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
        {t.launchers.map((k) => {
          // card 744: a null model = the harness's own pick (the engine passes no model flag) — offered here and
          // refused at the save for opencode, which hands its model to the host in the per-run config
          const kind = data.doc.launchers.find((l) => l.key === k)?.kind;
          return (
            <label key={k}>
              {tr("agents.modelOn", { launcher: k })}{" "}
              <ModelSelect
                value={t.models[k] ?? ""}
                ids={choices(k, t.models[k] ?? "")}
                defaultLabel={kind === "opencode" ? null : tr("agents.modelDefault")}
                onChange={(v) => onChange({ ...t, models: { ...t.models, [k]: v } })}
              />
            </label>
          );
        })}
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
        <label title={isLead ? tr("agents.maxCardsLead") : tr("agents.maxCardsHint")}>
          {tr("agents.maxCards")}{" "}
          <input
            type="number"
            min={1}
            disabled={isLead}
            placeholder={isLead ? tr("agents.maxCardsLeadNone") : tr("agents.maxCardsNone")}
            value={isLead ? "" : (t.maxCards ?? "")}
            onChange={(e) => onChange({ ...t, maxCards: capOf(e.target.value) })}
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
  );
}

// one tile of the grid: a button that opens the type's drawer
export function AgentTile({
  t,
  data,
  counts,
  skillsWhy,
  clash,
  changed,
  onOpen,
}: {
  t: TypeDraft;
  data: AgentSettingsData;
  counts: TypeCounts;
  skillsWhy: Record<SkillsUnknown, string>; // why the skill count is unknown (its title when it is)
  clash: string[] | undefined;
  changed: boolean;
  onOpen: () => void;
}) {
  const [place] = typeTags(t);
  // how it starts and whether a board must ask for it; what it takes is the Takes count (its columns in the title)
  const rest = [
    t.launchable ? tr("agents.tagLaunchBar") : tr("agents.tagSpawned"),
    ...(t.optIn ? [tr("agents.tagOptIn")] : []),
  ];
  return (
    <button type="button" className="as-tile" onClick={onOpen} aria-haspopup="dialog">
      <span className="as-tile-head">
        <TypeFace t={t} css={faceColor(t, data)} size={24} />
        <b className="as-tile-label">{t.label || t.key || tr("agents.newType")}</b>
        <code className="mono">{t.key || tr("agents.noKeyYet")}</code>
        {place !== t.key.trim() && <span className="as-tag strong">{place}</span>}
        {changed && <span className="as-tag warn">{tr("agents.tileUnsaved")}</span>}
      </span>
      <span className={`as-tile-desc${t.description.trim() ? "" : " none"}`}>
        {t.description.trim() || tr("agents.noDescription")}
      </span>
      <span className="as-tile-chips">
        <span className="as-chip">{tr("agents.chipLaunchers", { n: counts.launchers })}</span>
        <span
          className="as-chip"
          title={counts.skills ? counts.skills.join(" · ") || tr("agents.chipSkillsNone") : skillsWhy[counts.unknown!]}
        >
          {counts.skills ? tr("agents.chipSkills", { n: counts.skills.length }) : tr("agents.chipSkillsUnknown")}
        </span>
        <span className="as-chip" title={t.takes.join(" · ")}>
          {tr("agents.chipTakes", { n: counts.takes })}
        </span>
        {rest.map((x) => (
          <span key={x} className="as-chip dim">
            {x}
          </span>
        ))}
        {clash && <span className="as-chip warn">{tr("agents.colourShared")}</span>}
      </span>
    </button>
  );
}

// a modal <dialog> (focus held, Escape closes) laid out as a side drawer on a desktop, a full sheet on a phone
function Drawer({
  open,
  labelId,
  onClose,
  className,
  children,
}: {
  open: boolean;
  labelId: string;
  onClose: () => void;
  className: string;
  children: ReactNode;
}) {
  const ref = useRef<HTMLDialogElement>(null);
  useEffect(() => {
    const d = ref.current;
    if (!d) return;
    if (open && !d.open) {
      d.showModal();
      // showModal focuses the first focusable (the header's Close): a field marked data-autofocus takes it instead
      d.querySelector<HTMLElement>("[data-autofocus]")?.focus();
    }
    if (!open && d.open) d.close();
  }, [open]);
  return (
    <dialog
      ref={ref}
      className={className}
      aria-labelledby={labelId}
      onClose={onClose}
      // a click on the backdrop (the dialog element itself, outside its content) closes it
      onClick={(e) => e.target === e.currentTarget && ref.current?.close()}
    >
      {open && children}
    </dialog>
  );
}

// card 744: one model of a launcher's harness. ids = the ids its harness runs; a "" value is unpicked for a role
// (the save refuses it) or the harness's own pick for a type (the engine passes no model flag and the harness picks
// its live default) — defaultLabel, when given, offers that as an explicit option
export function ModelSelect({
  value,
  ids,
  onChange,
  label,
  defaultLabel,
  extra,
}: {
  value: string;
  ids: string[];
  onChange: (v: string) => void;
  label?: string;
  defaultLabel?: string | null;
  extra?: { value: string; label: string } | null;
}) {
  return (
    <Select
      value={value}
      ariaLabel={label}
      placeholder={tr("agents.modelPick")}
      onChange={onChange}
      options={[
        ...(defaultLabel ? [{ value: "", label: defaultLabel }] : []),
        ...(extra ? [extra] : []),
        ...ids.filter((id) => id !== extra?.value).map((id) => ({ value: id, label: id })),
      ]}
    />
  );
}

export function TypeDrawer({
  t,
  data,
  launchers,
  choices,
  types,
  clash,
  dirty,
  saving,
  error,
  onChange,
  onRemove,
  onSave,
  onDiscard,
  onClose,
}: {
  t: TypeDraft | null;
  data: AgentSettingsData;
  launchers: string[];
  choices: (launcher: string, current: string) => string[];
  types: TypeDraft[];
  clash: string[] | undefined;
  dirty: boolean;
  saving: boolean;
  error: string | null; // the page's save refusal: the modal drawer hides the page's own line
  onChange: (t: TypeDraft) => void;
  onRemove: () => void;
  onSave: () => void;
  onDiscard: () => void;
  onClose: () => void;
}) {
  return (
    <Drawer open={t !== null} labelId="as-drawer-h" onClose={onClose} className="as-drawer">
      {t && (
        <>
          <header className="as-drawer-head">
            <TypeFace t={t} css={faceColor(t, data)} size={32} />
            <div>
              <h2 id="as-drawer-h">
                {t.label || t.key || tr("agents.newType")} <code className="mono">{t.key}</code>
              </h2>
              <p className="muted">{t.description.trim() || typeTags(t).join(" · ")}</p>
            </div>
            <button type="button" className="btn small" onClick={onClose}>
              {tr("agents.close")}
            </button>
          </header>
          <div className="as-drawer-body">
            <TypeEditor
              t={t}
              data={data}
              launchers={launchers}
              choices={choices}
              types={types}
              clash={clash}
              onChange={onChange}
            />
          </div>
          {error && (
            <div className="flash bad as-drawer-err" role="alert">
              <i className="dot bad" />
              <span>{error}</span>
            </div>
          )}
          <footer className="as-drawer-foot">
            <button type="button" className="btn primary" disabled={!dirty || saving} onClick={onSave}>
              {saving ? tr("common.saving") : tr("common.save")}
            </button>
            <button
              type="button"
              className="btn"
              disabled={!dirty || saving}
              onClick={onDiscard}
              title={tr("agents.discardAllTitle")}
            >
              {tr("agents.discardAll")}
            </button>
            {dirty && <span className="muted">{tr("common.unsaved")}</span>}
            <button type="button" className="btn small stop-btn as-drawer-remove" onClick={onRemove}>
              {tr("agents.removeType", { name: t.label || t.key || tr("agents.thisType") })}
            </button>
          </footer>
        </>
      )}
    </Drawer>
  );
}

// "Create agent": key, label, one line — or one of the presets not added yet
export function CreateAgent({
  open,
  draft,
  presets,
  onCreate,
  onPreset,
  onClose,
}: {
  open: boolean;
  draft: { types: TypeDraft[] } & Parameters<typeof createRefusal>[0];
  presets: Preset[];
  onCreate: (key: string, label: string, description: string) => void;
  onPreset: (p: Preset) => void;
  onClose: () => void;
}) {
  const [key, setKey] = useState("");
  const [label, setLabel] = useState("");
  const [description, setDescription] = useState("");
  // opening starts a blank form: state adjusted while rendering
  const [wasOpen, setWasOpen] = useState(open);
  if (open !== wasOpen) {
    setWasOpen(open);
    if (open) {
      setKey("");
      setLabel("");
      setDescription("");
    }
  }
  const refusal = createRefusal(draft, key, label);
  return (
    <Drawer open={open} labelId="as-create-h" onClose={onClose} className="as-create">
      <form
        className="as-create-form"
        onSubmit={(e) => {
          e.preventDefault();
          if (!refusal) onCreate(key, label, description);
        }}
      >
        <header className="as-drawer-head">
          <div>
            <h2 id="as-create-h">{tr("agents.createHeading")}</h2>
            <p className="muted">{tr("agents.createHint")}</p>
          </div>
          <button type="button" className="btn small" onClick={onClose}>
            {tr("agents.close")}
          </button>
        </header>
        <div className="as-item">
          <label title={tr("agents.keyTitle")}>
            {tr("agents.key")}{" "}
            <input value={key} onChange={(e) => setKey(e.target.value)} spellCheck={false} data-autofocus />
          </label>
          <label>
            {tr("agents.label")} <input value={label} onChange={(e) => setLabel(e.target.value)} />
          </label>
          <label className="as-wide">
            {tr("agents.description")}{" "}
            <input
              value={description}
              maxLength={200}
              placeholder={tr("agents.descriptionPlaceholder")}
              onChange={(e) => setDescription(e.target.value)}
            />
          </label>
        </div>
        <div className="as-bar">
          <button type="submit" className="btn primary" disabled={refusal !== null}>
            {tr("agents.create")}
          </button>
          {refusal && <span className="muted">{refusal}</span>}
        </div>
        {presets.length > 0 && (
          <div className="as-presets">
            <span className="muted">{tr("agents.fromPreset")}</span>
            {presets.map((p) => (
              <button key={p.key} type="button" className="as-preset" onClick={() => onPreset(p)}>
                <b>{p.label}</b> <code className="mono">{p.key}</code>
                <span className="muted">{p.description}</span>
              </button>
            ))}
          </div>
        )}
      </form>
    </Drawer>
  );
}
