// Live updates by polling a revision: every `every` ms (tab visible, not paused) GET `revUrl` → {rev}; when it
// differs from the last one SHOWN, call onChange (the caller refetches). Pausing (a drag, unsaved typing) only
// delays: the next poll after it ends catches up. A failed poll is reported, never treated as "no change".
// A revision counts as shown only once onChange settled: one that rejects (the refetch failed) leaves the last shown
// revision, so the next poll refetches again, and its error is the live state's ("refresh failed: …") — never a page
// that silently keeps old data under a green live mark (the engine's useLiveRev has the same rule).
import { useEffect, useRef, useState } from "react";
import { apiGet } from "../api";
import { t } from "../i18n/project";

// A poll runs while the tab is visible; `whileHidden` polls a hidden tab too (the waiting widget: a card that starts
// waiting there marks the tab, card 611). A pause (a drag, unsaved typing) skips the poll either way.
export const shouldPoll = (hidden: boolean, whileHidden: boolean, paused: boolean): boolean =>
  (!hidden || whileHidden) && !paused;

export type LiveState = { at: number | null; error: string | null };

// A poll still out (its rev or its refresh) is never overlapped nor aborted by the next tick (card 694: on a slow link
// a rev answer took longer than the interval, so every tick aborted the one before and none ever landed); one that has
// not settled after STALL_POLLS intervals (a stalled connection) is superseded: aborted (its connection freed) and its
// late answer, if any, dropped. The no-overlap part is the engine's useLiveRev rule; dropping the late answer is ours.
export const STALL_POLLS = 5;

export class PollSlot {
  private cur: { id: number; since: number; ctl: AbortController } | null = null;
  private n = 0;

  // a new poll → its id + signal; null = the one out is not stalled yet (skip this tick)
  begin(now: number, every: number): { id: number; signal: AbortSignal } | null {
    if (this.cur && now - this.cur.since < every * STALL_POLLS) return null;
    this.cur?.ctl.abort();
    const ctl = new AbortController();
    this.cur = { id: ++this.n, since: now, ctl };
    return { id: this.n, signal: ctl.signal };
  }

  // is this poll still the one out (not superseded, not stopped)? Its answer counts only then
  current(id: number): boolean {
    return this.cur?.id === id;
  }

  end(id: number) {
    if (this.current(id)) this.cur = null;
  }

  stop() {
    this.cur?.ctl.abort();
    this.cur = null;
  }
}

// One poll's answer: `rev` after `shown` → the revision now shown + the poll's error (null = in sync).
export async function takeRev(
  shown: string | null,
  rev: string,
  onChange: () => void | Promise<unknown>,
): Promise<{ shown: string | null; error: string | null }> {
  if (shown === null || rev === shown) return { shown: rev, error: null };
  try {
    await onChange();
  } catch (e) {
    return { shown, error: t("common.refreshFailed", { error: e instanceof Error ? e.message : String(e) }) };
  }
  return { shown: rev, error: null };
}

// A live poll's onChange from a reload that resolves to its outcome (null = landed, else its error or message):
// rejects with that error, so takeRev asks the refresh again on the next poll.
export function refreshed(reload: () => Promise<Error | string | null>): () => Promise<void> {
  return async () => {
    const e = await reload();
    if (e) throw e instanceof Error ? e : new Error(e);
  };
}

// `onRev` gets every poll's whole body (a rev endpoint may carry small live fields beside the rev, e.g. the last scan).
export function useLiveRev<B extends { rev: string } = { rev: string }>(
  revUrl: string | null,
  onChange: () => void | Promise<unknown>,
  opts: { every?: number; paused?: () => boolean; onRev?: (body: B) => void; whileHidden?: boolean } = {},
): LiveState {
  const every = opts.every ?? 3000;
  const last = useRef<string | null>(null);
  const change = useRef(onChange);
  const paused = useRef(opts.paused);
  const onRev = useRef(opts.onRev);
  const whileHidden = opts.whileHidden ?? false;
  onRev.current = opts.onRev;
  change.current = onChange;
  paused.current = opts.paused;
  const [state, setState] = useState<LiveState>({ at: null, error: null });

  useEffect(() => {
    if (!revUrl) return;
    last.current = null;
    let stop = false;
    const slot = new PollSlot();
    const tick = async () => {
      if (stop || !shouldPoll(document.hidden, whileHidden, paused.current?.() ?? false)) return;
      const poll = slot.begin(Date.now(), every);
      if (!poll) return;
      const live = () => !stop && slot.current(poll.id);
      try {
        const body = await apiGet<B>(revUrl, poll.signal);
        if (!live()) return;
        const rev = body.rev;
        onRev.current?.(body);
        const out = await takeRev(last.current, rev, change.current);
        if (!live()) return;
        last.current = out.shown;
        if (out.error) setState((s) => ({ ...s, error: out.error }));
        else setState({ at: Date.now(), error: null });
      } catch (e) {
        if (live() && !(e instanceof DOMException && e.name === "AbortError"))
          setState((s) => ({ ...s, error: e instanceof Error ? e.message : String(e) }));
      } finally {
        slot.end(poll.id);
      }
    };
    void tick();
    const id = window.setInterval(() => void tick(), every);
    const vis = () => void tick();
    document.addEventListener("visibilitychange", vis);
    return () => {
      stop = true;
      slot.stop();
      window.clearInterval(id);
      document.removeEventListener("visibilitychange", vis);
    };
  }, [revUrl, every, whileHidden]);

  return state;
}
