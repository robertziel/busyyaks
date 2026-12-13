// The card dialog's PR preview (card 735; the engine's <Board prPreview> slot): a PR assigned to the card, fullscreen —
// its description, its diff, comments on any line and on the whole. They are drafts in this browser (lib/prReview) until
// Send posts them as ONE card comment: one ping to the card's agent.
import {
  memo,
  useCallback,
  useEffect,
  useId,
  useMemo,
  useRef,
  useState,
  type KeyboardEvent,
  type MutableRefObject,
} from "react";
import { ApiError, apiGet, apiPost, invalidate } from "../api";
import {
  added,
  anchor,
  count,
  draftsAt,
  parsePatch,
  readReview,
  reviewComment,
  reviewKey,
  unfinished,
  unplaced,
  writeReview,
  type Draft,
  type Line,
  type PrData,
  type PrFile,
  type Review,
  type Side,
} from "../lib/prReview";
import {
  AgentFace,
  MarkdownEditor,
  matchesCombo,
  ProviderLogo,
  providerName,
  SendKeyToggle,
  useKanbanHost,
  type DictateHandle,
  type PrPreview as Slot,
} from "../vendor/agents_kanban";
import { prProvider } from "../lib/gitHosts";
import { useMedia } from "../lib/useMedia";
import { Html } from "./Html";
import { t } from "../i18n/project";

const message = (e: unknown) => (e instanceof ApiError ? e.message : String(e));
// the narrowest window the file list stands beside the diff in: below it the code takes the whole width (pr-preview.css)
const FILES_BESIDE = 1600;
const OVERALL = "overall"; // the box of the comment on the whole PR (a line comment's is its draft's id)
const storage = () => window.localStorage;
const same = (a: Draft, b: Draft) => a.id === b.id;

export const prPreview: Slot = ({ card, link, typeOf, onClose }) => (
  <PrPreview
    key={link.url}
    card={card.id}
    url={link.url}
    label={link.label}
    by={link.by ?? null}
    agent={card.assignee || null}
    typeOf={typeOf}
    onClose={onClose}
  />
);

type Who = { name: string | null; typeOf: (who: string) => string | null };
// a face and a name: who assigned the PR, whom Send pings (the face's disc = the agent's type)
function Person({ name, typeOf }: Who) {
  if (!name) return null;
  return (
    <span className="prv-who">
      <AgentFace name={name} type={typeOf(name)} size={18} />
      <span className="prv-who-name">{name}</span>
    </span>
  );
}

// The dictation of the preview's boxes: one microphone at a time (a box that starts stops the one recording), and while
// one listens Send, Escape and Close wait for its words.
type Voice = {
  boxes: Map<string, MutableRefObject<DictateHandle | null>>;
  listening: ReadonlySet<string>;
  stopAll: () => void; // every box that listens stops (its words land)
  changed: (box: string, on: boolean) => void;
};

function useVoice(): Voice {
  const [boxes] = useState(() => new Map<string, MutableRefObject<DictateHandle | null>>());
  const [listening, setListening] = useState<ReadonlySet<string>>(new Set());
  const changed = useCallback(
    (box: string, on: boolean) =>
      setListening((was) => {
        if (was.has(box) === on) return was;
        const now = new Set(was);
        if (on) now.add(box);
        else now.delete(box);
        return now;
      }),
    [],
  );
  return useMemo(
    () => ({ boxes, listening, changed, stopAll: () => listening.forEach((b) => boxes.get(b)?.current?.toggle()) }),
    [boxes, listening, changed],
  );
}

// one box's dictation: its handle while it is drawn, and stopping every other box when this one starts
function useBox(voice: Voice, id: string) {
  const handle = useRef<DictateHandle | null>(null);
  const { boxes, changed } = voice;
  useEffect(() => {
    boxes.set(id, handle);
    return () => {
      boxes.delete(id);
      changed(id, false);
    };
  }, [boxes, changed, id]);
  const now = useRef(voice.listening);
  useEffect(() => {
    now.current = voice.listening;
  }, [voice.listening]);
  const onDictating = useCallback(
    (on: boolean) => {
      if (on) for (const other of now.current) if (other !== id) boxes.get(other)?.current?.toggle();
      changed(id, on);
    },
    [boxes, changed, id],
  );
  return { handle, onDictating };
}

type Edits = {
  put: (d: Draft) => void;
  drop: (d: Draft) => void;
  voice: Voice;
  fresh: string | null; // the editor just opened takes the focus; one kept from before does not
  setFresh: (id: string | null) => void;
};

function usePr(card: number, url: string) {
  const [pr, setPr] = useState<PrData | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [tries, setTries] = useState(0);
  // a new read (another PR, a retry) starts without the last error: state adjusted while rendering
  const read = `${card}\n${url}\n${tries}`;
  const [shownRead, setShownRead] = useState(read);
  if (shownRead !== read) {
    setShownRead(read);
    setError(null);
  }
  useEffect(() => {
    const stop = new AbortController();
    apiGet<PrData>(`/api/cards/${card}/pr?url=${encodeURIComponent(url)}`, stop.signal).then(setPr, (e: unknown) => {
      if (!stop.signal.aborted) setError(message(e));
    });
    return () => stop.abort();
  }, [card, url, tries]);
  return { pr, error, retry: () => setTries((n) => n + 1) };
}

function useReview(card: number, url: string) {
  const key = reviewKey(card, url);
  const [review, setReview] = useState<Review>(() => readReview(storage, key));
  const [kept, setKept] = useState(true);
  const first = useRef(true);
  useEffect(() => {
    if (first.current) first.current = false;
    else setKept(writeReview(storage, key, review));
  }, [key, review]);
  return { review, setReview, kept };
}

type PreviewProps = {
  card: number;
  url: string;
  label: string;
  by: string | null; // who assigned the PR to the card
  agent: string | null; // the card's assignee: Send's one ping goes to its session
  typeOf: (who: string) => string | null;
  onClose: () => void;
};
function PrPreview({ card, url, label, by, agent, typeOf, onClose }: PreviewProps) {
  const box = useRef<HTMLDialogElement>(null);
  const heading = useRef<HTMLHeadingElement>(null);
  const titleId = useId();
  const { pr, error, retry } = usePr(card, url);
  const { review, setReview, kept } = useReview(card, url);
  useEffect(() => {
    if (box.current && !box.current.open) box.current.showModal();
    // the dialog opens on its title, not on its first button (GitHub drew a focus ring as if pressed)
    heading.current?.focus();
  }, []);
  const [fresh, setFresh] = useState<string | null>(null);
  const voice = useVoice();
  const { dictation } = useKanbanHost();
  const edits = useMemo<Edits>(
    () => ({
      put: (d) =>
        setReview((r) => ({
          ...r,
          drafts: r.drafts.some((x) => same(x, d)) ? r.drafts.map((x) => (same(x, d) ? d : x)) : [...r.drafts, d],
        })),
      drop: (d) => setReview((r) => ({ ...r, drafts: r.drafts.filter((x) => !same(x, d)) })),
      fresh,
      setFresh,
      voice,
    }),
    [setReview, fresh, voice],
  );
  const busy = voice.listening.size > 0;
  return (
    <dialog
      ref={box}
      className="prv"
      aria-labelledby={titleId}
      onClose={onClose}
      onCancel={(e) => {
        if (!busy) return;
        e.preventDefault(); // Escape stops the dictation first: the words spoken so far are not dropped
        voice.stopAll();
      }}
      onKeyDown={(e) => {
        // the dictation key with no box focused speaks into the comment on the whole PR (a focused box takes its own)
        if (!dictation?.shortcut || !matchesCombo(e, dictation.shortcut)) return;
        e.preventDefault();
        if (!e.repeat) voice.boxes.get(OVERALL)?.current?.hold(dictation.shortcut);
      }}
    >
      <header className="prv-head">
        <div className="prv-title">
          <h2 id={titleId} ref={heading} tabIndex={-1} title={pr?.title}>
            {pr ? pr.title : label}
          </h2>
        </div>
        <a
          className="prv-icon"
          href={url}
          target="_blank"
          rel="noopener"
          aria-label={t("prv.open", { host: providerName(prProvider(url)) })}
          title={t("prv.open", { host: providerName(prProvider(url)) })}
        >
          <ProviderLogo provider={prProvider(url)} />
        </a>
        <button
          type="button"
          className="prv-icon prv-close"
          disabled={busy}
          aria-label={t("prv.close")}
          title={busy ? t("prv.stopDictation") : t("prv.close")}
          onClick={() => box.current?.close()}
        >
          ×
        </button>
        {pr && <Facts pr={pr} by={{ name: by, typeOf }} />}
      </header>
      <div className="prv-body">
        {!pr && !error && <p className="prv-note">{t("prv.reading")}</p>}
        {!pr && error && (
          <div className="prv-note bad" role="alert">
            {error}{" "}
            <button type="button" className="btn small" onClick={retry}>
              {t("prv.retry")}
            </button>
          </div>
        )}
        {pr && <Diff pr={pr} review={review} edits={edits} />}
      </div>
      {pr && (
        <Send
          card={card}
          pr={pr}
          review={review}
          setReview={setReview}
          kept={kept}
          voice={voice}
          agent={{ name: agent, typeOf }}
        />
      )}
    </dialog>
  );
}

function Facts({ pr, by }: { pr: PrData; by: Who }) {
  return (
    <p className="prv-facts">
      {by.name && (
        <span className="prv-by" title={t("prv.assignedBy", { who: by.name })}>
          <Person {...by} />
        </span>
      )}
      <span>
        {pr.repo} #{pr.number}
      </span>
      <span className={`prv-state s-${pr.state}`}>{t(`prv.state.${pr.state}`)}</span>
      <code className="prv-branch" title={`${pr.branch} → ${pr.base}`}>
        {pr.branch} → {pr.base}
      </code>
      <code>{pr.head.slice(0, 7)}</code>
      <Delta add={pr.additions} del={pr.deletions} />
    </p>
  );
}

function Delta({ add, del }: { add: number | null; del: number | null }) {
  return (
    <span className="prv-delta">
      <span className="add">+{add ?? "—"}</span> <span className="del">−{del ?? "—"}</span>
    </span>
  );
}

function Diff({ pr, review, edits }: { pr: PrData; review: Review; edits: Edits }) {
  const main = useRef<HTMLDivElement>(null);
  const lost = unplaced(review, pr);
  const folded = useMedia(`(max-width: ${FILES_BESIDE - 1}px)`); // the file list above the diff, folded
  const go = (i: number) => {
    const file = main.current?.querySelector<HTMLElement>(`[data-file="${i}"]`);
    file?.scrollIntoView({ block: "start" });
    file?.focus({ preventScroll: true });
  };
  return (
    <>
      <nav className="prv-files" aria-label={t("prv.files", { n: pr.files_total })}>
        <details key={String(folded)} open={!folded}>
          <summary>{t("prv.files", { n: pr.files_total })}</summary>
          {pr.files.map((f, i) => (
            <button key={f.path} type="button" onClick={() => go(i)} title={f.path}>
              <span className="prv-path">{f.path}</span>
              <FileCount n={review.drafts.filter((d) => d.path === f.path).length} />
              <Delta add={f.additions} del={f.deletions} />
            </button>
          ))}
        </details>
      </nav>
      <div className="prv-main" ref={main}>
        {pr.files.length < pr.files_total && (
          <p className="prv-note warn">{t("prv.cut", { shown: pr.files.length, total: pr.files_total })}</p>
        )}
        {pr.body_html && (
          // folded: the code is what the preview opens on; the description is a click away
          <details className="prv-desc">
            <summary>{t("prv.description")}</summary>
            <Html html={pr.body_html} />
          </details>
        )}
        {lost.length > 0 && (
          <section className="prv-lost">
            <h3>{t("prv.lost", { n: lost.length })}</h3>
            {lost.map((d) => (
              <DraftBox key={d.id} draft={d} edits={edits} where />
            ))}
          </section>
        )}
        {pr.files.map((f, i) => (
          <FileDiff key={f.path} file={f} index={i} head={pr.head} review={review} edits={edits} />
        ))}
      </div>
    </>
  );
}

function FileCount({ n }: { n: number }) {
  return n > 0 ? <b className="prv-n">{n}</b> : null;
}

type FileProps = { file: PrFile; index: number; head: string; review: Review; edits: Edits };
function FileDiff({ file, index, head, review, edits }: FileProps) {
  const lines = useMemo(() => (file.patch === null ? null : parsePatch(file.patch)), [file.patch]);
  const start = useCallback(
    (side: Side, line: number, quote: string) => {
      const id = crypto.randomUUID();
      edits.setFresh(id);
      edits.put({ id, path: file.path, side, line, quote, body: "", head, text: "" });
    },
    [edits, file.path, head],
  );
  const first = lines?.findIndex((l) => anchor(l) !== null) ?? -1;
  const name = file.previous ? `${file.previous} → ${file.path}` : file.path;
  return (
    <section className="prv-file" data-file={index} tabIndex={-1} aria-label={file.path}>
      <h3>
        <span className="prv-path">{name}</span>
        <span className="prv-status">{file.status}</span>
        <Delta add={file.additions} del={file.deletions} />
      </h3>
      {lines === null && <p className="prv-note">{t("prv.noPatch")}</p>}
      {lines && (
        <div className="prv-lines" onKeyDown={arrows}>
          {lines.map((l, i) => {
            const at = anchor(l);
            return (
              <div key={i} className="prv-line">
                <Row line={l} first={i === first} start={start} />
                {at &&
                  draftsAt(review, head, file.path, at).map((d) => <DraftBox key={d.id} draft={d} edits={edits} />)}
              </div>
            );
          })}
        </div>
      )}
    </section>
  );
}

// one tab stop per file: ↑ / ↓ go from line to line
function arrows(e: KeyboardEvent<HTMLDivElement>) {
  const step = e.key === "ArrowDown" ? 1 : e.key === "ArrowUp" ? -1 : 0;
  const here = e.target as HTMLElement;
  if (!step || !here.classList.contains("prv-add")) return;
  const all = [...e.currentTarget.querySelectorAll<HTMLElement>(".prv-add")];
  e.preventDefault();
  all[all.indexOf(here) + step]?.focus();
}

type RowProps = { line: Line; first: boolean; start: (side: Side, line: number, quote: string) => void };
// memo: typing a comment re-renders the drafts, never the thousands of lines around them
const Row = memo(function Row({ line: l, first, start }: RowProps) {
  const at = anchor(l);
  return (
    <div className={`prv-row ${l.kind}`}>
      {at ? (
        <button
          type="button"
          className="prv-add"
          tabIndex={first ? 0 : -1}
          aria-label={t(at.side === "old" ? "prv.commentOld" : "prv.commentLine", { line: at.line })}
          onClick={() => start(at.side, at.line, l.text)}
        >
          <svg viewBox="0 0 16 16" aria-hidden="true">
            <path d="M2.5 2h11A1.5 1.5 0 0 1 15 3.5v7a1.5 1.5 0 0 1-1.5 1.5H7.4l-3.2 2.6a.5.5 0 0 1-.8-.4V12h-.9A1.5 1.5 0 0 1 1 10.5v-7A1.5 1.5 0 0 1 2.5 2Z" />
          </svg>
        </button>
      ) : (
        <span />
      )}
      {/* one number: the new file's, a removed line's in the old one (its row says which) — room for the code */}
      <span className="prv-num">{l.new ?? l.old}</span>
      <code>{l.text}</code>
    </div>
  );
});

// the text lives in the draft (kept in this browser as it is typed); onDone: the focus goes back to where it came from
function Editor({ draft, edits, onDone }: { draft: Draft; edits: Edits; onDone: (kept: boolean) => void }) {
  const { handle, onDictating } = useBox(edits.voice, draft.id);
  const listening = edits.voice.listening.has(draft.id);
  const text = draft.text ?? "";
  const [focus] = useState(edits.fresh === draft.id); // read once: the editor just opened takes the focus
  const { fresh, setFresh } = edits;
  useEffect(() => {
    if (fresh === draft.id) setFresh(null);
  }, [fresh, setFresh, draft.id]);
  const save = () => {
    if (!text.trim()) return;
    edits.put({ ...draft, body: text.trim(), text: null });
    onDone(true);
  };
  const cancel = () => {
    if (draft.body === "") edits.drop(draft);
    else edits.put({ ...draft, text: null });
    onDone(draft.body !== "");
  };
  return (
    <form
      className="prv-editor"
      onSubmit={(e) => {
        e.preventDefault();
        save();
      }}
    >
      <MarkdownEditor
        value={text}
        onChange={(v) => edits.put({ ...draft, text: v })}
        ariaLabel={t("prv.comment")}
        placeholder={t("prv.comment")}
        rows={3}
        autoFocus={focus}
        dictate
        dictateToggle={handle}
        onDictatingChange={onDictating}
        onSubmit={save}
        // Escape here: another box listening stops (the mic keeps the focus where it was, here); else an editor with nothing
        // new closes. It never closes the preview, nor drops what was typed
        onCancel={() => {
          if (edits.voice.listening.size > 0) edits.voice.stopAll();
          else if (text.trim() === draft.body) cancel();
        }}
      />
      <div className="prv-acts">
        <button
          className="btn small primary"
          disabled={!text.trim() || listening}
          title={listening ? t("prv.stopDictation") : undefined}
        >
          {t("prv.add")}
        </button>
        <button type="button" className="btn small" onClick={cancel}>
          {t("prv.cancel")}
        </button>
        <SendKeyToggle />
      </div>
    </form>
  );
}

function DraftBox({ draft, edits, where = false }: { draft: Draft; edits: Edits; where?: boolean }) {
  const box = useRef<HTMLDivElement>(null);
  const edit = useRef<HTMLButtonElement>(null);
  const back = useRef(false); // the editor closed on a kept comment: its Edit takes the focus once it is drawn
  useEffect(() => {
    if (draft.text !== null || !back.current) return;
    back.current = false;
    edit.current?.focus();
  }, [draft.text]);
  const toLine = () => box.current?.closest(".prv-line")?.querySelector<HTMLElement>(".prv-add")?.focus();
  const done = (kept: boolean) => {
    if (kept) back.current = true;
    else toLine();
  };
  return (
    <div className="prv-draft" ref={box}>
      {where && (
        <code className="prv-where">
          {draft.path}:{draft.line} · {draft.head.slice(0, 7)} · {draft.quote}
        </code>
      )}
      {draft.text !== null ? (
        <Editor draft={draft} edits={edits} onDone={done} />
      ) : (
        <>
          <p>{draft.body}</p>
          <div className="prv-acts">
            <button
              type="button"
              ref={edit}
              className="btn small"
              onClick={() => {
                edits.setFresh(draft.id);
                edits.put({ ...draft, text: draft.body });
              }}
            >
              {t("prv.edit")}
            </button>
            <button
              type="button"
              className="btn small"
              onClick={() => {
                toLine();
                edits.drop(draft);
              }}
            >
              {t("prv.delete")}
            </button>
          </div>
        </>
      )}
    </div>
  );
}

type SendProps = {
  card: number;
  pr: PrData;
  review: Review;
  setReview: (change: (r: Review) => Review) => void;
  kept: boolean;
  voice: Voice;
  agent: Who;
};
function Send({ card, pr, review, setReview, kept, voice, agent }: SendProps) {
  const { handle, onDictating } = useBox(voice, OVERALL);
  const listening = voice.listening.size > 0;
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [delivered, setDelivered] = useState<string | null>(null);
  const n = count(review);
  const open = unfinished(review);
  const send = async () => {
    const sent = added(review);
    setBusy(true);
    setError(null);
    setDelivered(null);
    try {
      const r = await apiPost<{ delivered: string }>(`/api/cards/${card}/comment`, { body: reviewComment(pr, review) });
      // only what was sent goes: a comment added or edited while it was posted stays a draft
      setReview((r) => ({
        drafts: r.drafts.filter((d) => !sent.includes(d)),
        summary: r.summary === review.summary ? "" : r.summary,
      }));
      setDelivered(r.delivered);
      invalidate("/api/boards");
    } catch (e) {
      setError(message(e)); // nothing posted: the drafts stay
    } finally {
      setBusy(false);
    }
  };
  return (
    <footer className="prv-send">
      <MarkdownEditor
        value={review.summary}
        onChange={(summary) => setReview((r) => ({ ...r, summary }))}
        ariaLabel={t("prv.overall")}
        placeholder={t("prv.overall")}
        rows={1}
        dictate
        dictateToggle={handle}
        onDictatingChange={onDictating}
      />
      <button
        type="button"
        className={n > 0 ? "btn primary" : "btn"}
        disabled={busy || n === 0 || open > 0 || listening}
        title={listening ? t("prv.stopDictation") : undefined}
        onClick={() => void send()}
      >
        {n === 0 ? t("prv.sendNone") : t("prv.send", { n })}
      </button>
      {agent.name && (
        <p className="prv-to">
          {t("prv.pings")} <Person {...agent} />
        </p>
      )}
      {open > 0 && <p>{t("prv.unfinished", { n: open })}</p>}
      {(error || delivered || !kept) && (
        <p className={error || !kept ? "bad" : ""} role="status">
          {error ?? (kept ? t("prv.sent", { delivered: delivered ?? "" }) : t("prv.notKept"))}
        </p>
      )}
    </footer>
  );
}
