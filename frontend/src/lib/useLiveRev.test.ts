// @vitest-environment happy-dom
// useLiveRev wired to PollSlot (card 694): on a link slower than the poll interval a poll is never aborted nor
// overlapped by the next tick, its rev lands and a changed rev refreshes; a poll stalled past STALL_POLLS intervals is
// superseded and its late answer never refreshes anything.
import { act, createElement } from "react";
import { createRoot, type Root } from "react-dom/client";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { STALL_POLLS, useLiveRev } from "./live";

const EVERY = 4000;

type Call = { at: number; signal: AbortSignal | undefined; answer: (rev: string) => void };

describe("useLiveRev on a slow link", () => {
  let calls: Call[];
  let root: Root;
  let host: HTMLElement;
  const onChange = vi.fn(() => Promise.resolve());

  beforeEach(() => {
    vi.useFakeTimers();
    (globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;
    calls = [];
    onChange.mockClear();
    // a fetch whose answer the test releases; it ignores the abort signal, like a late answer racing the abort
    vi.stubGlobal(
      "fetch",
      vi.fn(
        (_u: string, init?: RequestInit) =>
          new Promise<Response>((resolve) => {
            calls.push({
              at: Date.now(),
              signal: init?.signal ?? undefined,
              answer: (rev) => resolve(new Response(JSON.stringify({ rev }), { status: 200 })),
            });
          }),
      ),
    );
    host = document.createElement("div");
    document.body.appendChild(host);
    root = createRoot(host);
    const Probe = () => {
      useLiveRev("/api/x/rev", onChange, { every: EVERY });
      return null;
    };
    act(() => root.render(createElement(Probe)));
  });

  afterEach(() => {
    act(() => root.unmount());
    host.remove();
    vi.unstubAllGlobals();
    vi.useRealTimers();
  });

  const at = async (ms: number) => {
    await act(async () => {
      await vi.advanceTimersByTimeAsync(ms);
    });
  };
  const call = (i: number): Call => {
    const c = calls[i];
    if (!c) throw new Error(`no poll ${i} went out (${calls.length} did)`);
    return c;
  };
  const answer = async (i: number, rev: string) => {
    await act(async () => {
      call(i).answer(rev);
      await vi.advanceTimersByTimeAsync(0);
    });
  };

  it("a poll slower than the interval is neither aborted nor overlapped, and a changed rev refreshes", async () => {
    expect(calls).toHaveLength(1);
    await at(EVERY * 2); // two ticks pass while the first poll is out
    expect(calls).toHaveLength(1);
    expect(call(0).signal?.aborted).toBe(false);
    await answer(0, "a"); // the baseline
    expect(onChange).not.toHaveBeenCalled();
    await at(EVERY);
    expect(calls).toHaveLength(2);
    await at(EVERY); // still out: no third poll
    expect(calls).toHaveLength(2);
    await answer(1, "b");
    expect(onChange).toHaveBeenCalledTimes(1);
  });

  it("a poll stalled for STALL_POLLS intervals is aborted, and its late answer refreshes nothing", async () => {
    await answer(0, "a");
    await at(EVERY);
    expect(calls).toHaveLength(2);
    await at(EVERY * STALL_POLLS);
    expect(calls.length).toBeGreaterThanOrEqual(3);
    expect(call(1).signal?.aborted).toBe(true);
    await answer(1, "stale"); // the superseded poll answers late
    expect(onChange).not.toHaveBeenCalled();
    await answer(2, "a"); // the poll that replaced it: no change
    expect(onChange).not.toHaveBeenCalled();
  });
});
