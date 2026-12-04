// The session links form (card 777): the Terminal URL template and the iTerm attach command every agent session row
// shows — rendered by Settings → Terminal and the /hello wizard's Links step. Save writes a new revision (base = the one
// loaded, null when none); the server's refusal is shown verbatim, a 409 offers the newer revision.
import { useState, type FormEvent } from "react";
import { ApiError, apiPost, invalidate, useResource } from "../api";
import { at } from "../lib/format";
import {
  ATTACH_EXAMPLE,
  emptyDraft,
  linksRefusal,
  preview,
  TERMINAL_KEY,
  URL_EXAMPLE,
  type LinksDoc,
  type TerminalSettingsData,
} from "../lib/terminalLinks";
import { ErrorState, Loading } from "./States";
import { t } from "../i18n/settings";

// every read that shows a session link
const DEPENDENT = [TERMINAL_KEY, "/api/agents", "/api/projects", "/api/setup"];
const SAMPLE = "my_session";
// the placeholders shown as written (the help names them)
const LITERAL = { session: "{session}", socket: "{socket}" };

// flat: inside another card (the /hello step) — no card of its own, no doubled border and padding
export function TerminalLinks({ flat = false }: { flat?: boolean }) {
  const r = useResource<TerminalSettingsData>(TERMINAL_KEY);
  // the operator's edits; until the first one the form shows the saved links (emptyDraft of the read)
  const [edited, setDraft] = useState<LinksDoc | null>(null);
  const [busy, setBusy] = useState(false);
  const [failed, setFailed] = useState<{ text: string; stale: boolean } | null>(null);
  const [saved, setSaved] = useState(false);

  if (r.error && !r.data) return <ErrorState error={r.error} what={t("terminal.what")} retry={r.reload} />;
  if (!r.data) return <Loading what={t("terminal.what")} />;
  const data = r.data;
  const draft = edited ?? emptyDraft(data);
  const refusal = linksRefusal(draft, data.doc, busy);
  const shown = preview(draft, SAMPLE);

  const save = async (e: FormEvent) => {
    e.preventDefault();
    if (refusal) return;
    setBusy(true);
    setFailed(null);
    setSaved(false);
    try {
      await apiPost(TERMINAL_KEY, { base: data.revision?.id ?? null, doc: draft });
      DEPENDENT.forEach((k) => invalidate(k));
      setSaved(true);
    } catch (err) {
      const status = err instanceof ApiError ? err.status : 0;
      setFailed({ text: err instanceof Error ? err.message : String(err), stale: status === 409 });
    } finally {
      setBusy(false);
    }
  };
  const reload = () => {
    setDraft(null);
    setFailed(null);
    invalidate(TERMINAL_KEY);
  };

  return (
    <form className={flat ? "tl-form" : "card tl-form"} onSubmit={(e) => void save(e)} aria-labelledby="tl-h">
      <h2 id="tl-h">{t("terminal.formHeading")}</h2>
      <p className="muted tl-state" role="status">
        {data.revision
          ? t("terminal.savedBy", { author: data.revision.author, at: at(data.revision.at), n: data.revisions })
          : t("terminal.noneYet")}
      </p>
      <label className="tl-field">
        <span>{t("terminal.url")}</span>
        <input
          type="url"
          className="mono"
          value={draft.terminal_url}
          placeholder={URL_EXAMPLE}
          onChange={(e) => setDraft({ ...draft, terminal_url: e.target.value })}
          spellCheck={false}
        />
        <small className="muted">{t("terminal.urlHelp", LITERAL)}</small>
      </label>
      <label className="tl-field">
        <span>{t("terminal.attach")}</span>
        <input
          type="text"
          className="mono"
          value={draft.ssh_attach}
          placeholder={ATTACH_EXAMPLE}
          onChange={(e) => setDraft({ ...draft, ssh_attach: e.target.value })}
          spellCheck={false}
        />
        <small className="muted">{t("terminal.attachHelp", LITERAL)}</small>
      </label>
      <dl className="tl-preview">
        <dt>{t("terminal.previewUrl", { session: SAMPLE })}</dt>
        <dd className="mono">{draft.terminal_url ? shown.url : "—"}</dd>
        <dt>{t("terminal.previewAttach", { session: SAMPLE })}</dt>
        <dd className="mono">{draft.ssh_attach ? shown.attach : "—"}</dd>
      </dl>
      <div className="tl-actions">
        <button type="submit" className="btn" disabled={refusal !== null} title={refusal ?? undefined}>
          {t("terminal.save")}
        </button>
        {refusal && <span className="muted tl-why">{refusal}</span>}
        {saved && !refusal && <span className="tl-ok">{t("terminal.saved")}</span>}
      </div>
      {failed && (
        <div className="tl-fail" role="alert">
          <span>{failed.text}</span>
          {failed.stale && (
            <button type="button" className="btn small" onClick={reload}>
              {t("common.reload")}
            </button>
          )}
        </div>
      )}
    </form>
  );
}
