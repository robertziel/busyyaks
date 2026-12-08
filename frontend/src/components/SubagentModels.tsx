// Settings → Agents & launchers → Subagent models: the roles a session dispatches (qa, reviewer, critic, …)
// and the model each runs on every launcher (harness). The skills name a role as {{model_arg:<role>}}; the launch
// writes the id chosen here. On a claude_code launcher the role may run the session's own model, an
// explicit pick (SESSION, "@session": dispatched with no model argument) — never what an unpicked cell becomes;
// the server refuses an unpicked cell, and @session on any other launcher, naming it.

import { t as tr } from "../i18n/settings";
import { modelChoices, newSubagent, SESSION, type Launcher, type SubagentDraft } from "../lib/agentSettings";
import { ModelSelect } from "./AgentTypes";

export function SubagentModels({
  subagents,
  launchers,
  onChange,
}: {
  subagents: SubagentDraft[];
  launchers: Launcher[];
  onChange: (s: SubagentDraft[]) => void;
}) {
  const set = (i: number, s: SubagentDraft) => onChange(subagents.map((x, j) => (j === i ? s : x)));
  return (
    <section className="card as-section">
      <h2>{tr("agents.subagentsHeading", { n: subagents.length })}</h2>
      <p className="muted as-hint">{tr("agents.subagentsHint")}</p>
      <div className="as-scroll">
        <table className="as-preview as-models">
          <thead>
            <tr>
              <th>{tr("agents.colSubagent")}</th>
              {launchers.map((l) => (
                <th key={l.key}>{l.key || tr("agents.newLauncher")}</th>
              ))}
              <th />
            </tr>
          </thead>
          <tbody>
            {subagents.map((s, i) => (
              <tr key={i}>
                <td>
                  <input
                    value={s.key}
                    aria-label={tr("agents.subagentKey")}
                    spellCheck={false}
                    onChange={(e) => set(i, { ...s, key: e.target.value })}
                  />
                </td>
                {launchers.map((l) => (
                  <td key={l.key} data-label={l.key || tr("agents.newLauncher")}>
                    <ModelSelect
                      value={s.models[l.key] ?? ""}
                      ids={modelChoices(launchers, l.key, s.models[l.key] ?? "")}
                      label={tr("agents.subagentModelOn", { key: s.key, launcher: l.key })}
                      extra={l.kind === "claude_code" ? { value: SESSION, label: tr("agents.subagentSession") } : null}
                      onChange={(v) => set(i, { ...s, models: { ...s.models, [l.key]: v } })}
                    />
                  </td>
                ))}
                <td>
                  <button
                    type="button"
                    className="btn small stop-btn"
                    onClick={() => onChange(subagents.filter((_, j) => j !== i))}
                  >
                    {tr("agents.remove")}
                  </button>
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
      <button type="button" className="btn small" onClick={() => onChange([...subagents, newSubagent(launchers)])}>
        {tr("agents.addSubagent")}
      </button>
    </section>
  );
}
