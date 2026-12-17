// The project's Board tab: the vendored agents_kanban Board (frontend/src/vendor/agents_kanban) bound to this app —
// its KanbanApi port over api.ts (session cookie + X-CSRF-Token, docs/API-kanban.md routes), the open card / panel /
// archived / on-hold flags in the URL (?card=&panel=&archived=&hold=), the router for same-origin links in rendered
// markdown, and the /api/boards cache invalidated after every write; the comment box's mic over /api/dictation when
// the config turns it on (<meta name="dictation">); the card dialog's Terminals section (CardTerminals) and its PR
// preview (PrPreview). No board logic lives here (test/unit/no_kanban_code_test.rb).
import { useCallback, useEffect, useMemo, useState } from "react";
import { useNavigate, useSearchParams } from "react-router-dom";
import { apiDelete, apiGet, apiPost, apiPostForm, apiUpload, dictationOn, invalidate, userEmail } from "../api";
import { projectPath } from "../lib/format";
import { boardChoice, cardPath, subBoardQuery } from "../lib/subBoard";
import { pickYak } from "./YakLoader";
import { cardTerminals } from "./CardTerminals";
import { prPreview } from "./PrPreview";
import { WorkflowFile } from "./WorkflowFile";
import { CHANGED as SHORTCUT_CHANGED, readShortcut } from "../lib/dictationShortcut";
import {
  Board as KanbanBoard,
  PANELS,
  type Attachment,
  type BoardData,
  type BoardShapeData,
  type CardData,
  type DictationApi,
  type KanbanApi,
  type BoardLive,
  type BoardPresence,
  type SessionsLive,
  type KeyCombo,
  type MoveResult,
  type Panel,
  type SplitResult,
  type Transcript,
} from "../vendor/agents_kanban";

const encSlug = (slug: string) => slug.split("/").map(encodeURIComponent).join("/");
// ?archived=1 (the archived list) and ?on_hold=1 (the On hold view)
const boardQuery = ({ archived, onHold }: { archived: boolean; onHold?: boolean }): string => {
  const q = [archived && "archived=1", onHold && "on_hold=1"].filter(Boolean).join("&");
  return q ? `?${q}` : "";
};

export function busyyaksKanbanApi(): KanbanApi {
  return {
    board: (slug, opts) => apiGet<BoardData>(`/api/projects/${encSlug(slug)}/board${boardQuery(opts)}`),
    boardRev: (slug, opts) =>
      apiGet<{ rev: string }>(`/api/projects/${encSlug(slug)}/board/rev${boardQuery(opts)}`).then((r) => r.rev),
    card: (id) => apiGet<CardData>(`/api/cards/${id}`),
    cardRev: (id) => apiGet<{ rev: string }>(`/api/cards/${id}/rev`).then((r) => r.rev),
    sessionsLive: (id) => apiGet<SessionsLive>(`/api/cards/${id}/live`),
    boardLive: (slug) => apiGet<BoardLive>(`/api/projects/${encSlug(slug)}/board/live`),
    boardPresence: (slug) => apiGet<BoardPresence>(`/api/projects/${encSlug(slug)}/board/presence`),
    createCard: (slug, body) => apiPost<CardData>(`/api/projects/${encSlug(slug)}/board`, body),
    move: (id, body) => apiPost<MoveResult>(`/api/cards/${id}/move`, body),
    update: (id, patch) => apiPost<CardData>(`/api/cards/${id}`, patch),
    assign: (id, assignee) => apiPost<CardData>(`/api/cards/${id}/assign`, { assignee }),
    archive: (id, archived) => apiPost<CardData>(`/api/cards/${id}/archive`, { archived }),
    // the operator's On hold (the card dialog's Put on hold / Release hold)
    // card #928: `also` = the cards of its chain the operator ticked, held / released with it in one request
    hold: (id, onHold, also) =>
      apiPost<CardData>(
        `/api/cards/${id}/hold`,
        also && also.length > 0 ? { on_hold: onHold, also } : { on_hold: onHold },
      ),
    // the operator splits a card into a sub-board (the card dialog's Split into sub-board)
    split: (id, branch) => apiPost<SplitResult>(`/api/cards/${id}/split`, { branch }),
    // card #907: the operator's Acknowledge of a gate wait (the card dialog's Acknowledge / Undo acknowledge)
    acknowledge: (id, acknowledged) => apiPost<CardData>(`/api/cards/${id}/acknowledge`, { acknowledged }),
    setOwner: (id, session) => apiPost<CardData>(`/api/cards/${id}/owner`, { session }),
    // when_green = "approve once CI is green" — sent only when set (the engine Api validates the field)
    approve: (id, approved, force, whenGreen) =>
      apiPost<CardData>(`/api/cards/${id}/approve`, {
        approved,
        ...(force ? { force } : {}),
        ...(whenGreen ? { when_green: whenGreen } : {}),
      }),
    // the operator takes an assigned PR off the card, with the reason (the rail row's ×)
    prUnassign: (id, prUrl, reason) => apiPost<CardData>(`/api/cards/${id}/pr-unassign`, { pr_url: prUrl, reason }),
    dialogAnswer: (id, key) => apiPost<CardData>(`/api/cards/${id}/dialog-answer`, { key }),
    // move: a comment action — {transition, column} beside the body, the card moved along it in one go
    comment: (id, body, move) => apiPost<CardData>(`/api/cards/${id}/comment`, move ? { body, ...move } : { body }),
    commentUpdate: (id, body) => apiPost<CardData>(`/api/comments/${id}`, { body }),
    commentDelete: (id) => apiDelete<CardData>(`/api/comments/${id}`),
    checklistCreate: (cardId, title) => apiPost<CardData>(`/api/cards/${cardId}/checklists`, { title }),
    checklistUpdate: (id, title) => apiPost<CardData>(`/api/checklists/${id}`, { title }),
    checklistDelete: (id) => apiDelete<CardData>(`/api/checklists/${id}`),
    itemCreate: (checklistId, body) => apiPost<CardData>(`/api/checklists/${checklistId}/items`, { body }),
    itemUpdate: (id, patch) => apiPost<CardData>(`/api/checklist-items/${id}`, patch),
    itemDelete: (id) => apiDelete<CardData>(`/api/checklist-items/${id}`),
    itemConvert: (id) => apiPost<CardData>(`/api/checklist-items/${id}/convert`, {}),
    labelCreate: (slug, name, color) => apiPost(`/api/projects/${encSlug(slug)}/labels`, { name, color }),
    labelUpdate: (id, patch) => apiPost(`/api/labels/${id}`, patch),
    labelDelete: (id) => apiDelete(`/api/labels/${id}`),
    attach: (cardId, file, onProgress) => {
      const form = new FormData();
      form.append("file", file, file.name);
      return apiUpload<{ attachment: Attachment }>(`/api/cards/${cardId}/attachments`, form, onProgress).then(
        (r) => r.attachment,
      );
    },
    attachmentDelete: (id) => apiDelete<CardData>(`/api/attachments/${id}`),
    markdownPreview: (body, inline) => apiPost<{ html: string }>("/api/markdown", { body, inline }).then((r) => r.html),
    boardShape: (slug) => apiGet<BoardShapeData>(`/api/projects/${encSlug(slug)}/workflow`),
    boardShapeSave: (slug, shape) => apiPost<BoardShapeData>(`/api/projects/${encSlug(slug)}/workflow`, shape),
    boardShapeReset: (slug) => apiDelete<BoardShapeData>(`/api/projects/${encSlug(slug)}/workflow`),
  };
}

// one WAV window → the speech server's words, through the web service (the server's URL and token never reach here)
export function busyyaksDictationApi(shortcut: KeyCombo | null): DictationApi {
  return {
    shortcut,
    transcribe: (wav, prompt) => {
      const form = new FormData();
      form.append("audio", wav, "dictation.wav");
      form.append("prompt", prompt);
      return apiPostForm<Transcript>("/api/dictation", form);
    },
  };
}

export function ProjectBoard({ slug }: { slug: string }) {
  const [params, setParams] = useSearchParams();
  const navigate = useNavigate();
  // the engine wants (path) => void; BrowserRouter's navigate returns nothing to await. Stable, so the engine's host memo holds.
  const go = useCallback((path: string) => void navigate(path), [navigate]);
  const [api] = useState(busyyaksKanbanApi);
  const [shortcut, setShortcut] = useState(() => readShortcut().combo);
  useEffect(() => {
    const on = () => setShortcut(readShortcut().combo);
    document.addEventListener(SHORTCUT_CHANGED, on);
    return () => document.removeEventListener(SHORTCUT_CHANGED, on);
  }, []);
  const dictation = useMemo(() => (dictationOn() ? busyyaksDictationApi(shortcut) : undefined), [shortcut]);
  const [yak] = useState(pickYak); // the vendored board's loading states (.spin) show this yak (spa.css)
  const panelParam = params.get("panel") as Panel;
  const view = {
    card: Number(params.get("card")) || null,
    panel: PANELS.includes(panelParam) ? panelParam : null,
    archived: params.get("archived") === "1",
    onHold: params.get("hold") === "1",
  };
  // ?epic=<sub-board slug> shows that sub-board in place of the project's board
  const choice = boardChoice(slug, params.get("epic"));
  const onView = (change: Partial<typeof view>) => {
    const p = new URLSearchParams(params);
    const set = (k: string, v: string | null) => (v == null ? p.delete(k) : p.set(k, v));
    if ("card" in change) set("card", change.card == null ? null : String(change.card));
    if ("panel" in change) set("panel", change.panel ?? null);
    if ("archived" in change) set("archived", change.archived ? "1" : null);
    if ("onHold" in change) set("hold", change.onHold ? "1" : null);
    setParams(p, { replace: !("card" in change) });
  };
  if ("error" in choice) return <p className="flash err">{choice.error}</p>;
  return (
    <div className="yak-board" data-yak={yak}>
      <WorkflowFile slug={slug} enc={encSlug} />
      <KanbanBoard
        api={api}
        me={userEmail()}
        slug={choice.slug}
        view={view}
        onView={onView}
        navigate={go}
        projectHref={projectPath(slug)}
        cardHref={cardPath}
        subBoardHref={(s) => `${projectPath(slug)}${subBoardQuery(s)}`}
        onChanged={() => invalidate("/api/boards")}
        dictation={dictation}
        cardTerminals={cardTerminals}
        prPreview={prPreview}
        summary="folded"
      />
    </div>
  );
}
