// @vitest-environment happy-dom
// The PR preview's Send (card 735): one comment per Send whatever the number of drafts; what was sent leaves, what was
// written or edited while it was posted stays; a refused post keeps every draft and says why.
import { act, createElement } from "react";
import { createRoot, type Root } from "react-dom/client";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { reviewKey, type Draft, type PrData, type Review } from "../lib/prReview";
import type { CardFull, CardLink, KanbanHostValue } from "../vendor/agents_kanban";

const api = vi.hoisted(() => ({ apiGet: vi.fn(), apiPost: vi.fn(), invalidate: vi.fn() }));
// the microphone is the test's; the streaming, the editor and the preview are the real ones
const speechIn = vi.hoisted(() => ({ openMic: vi.fn() }));
vi.mock("../vendor/agents_kanban/lib/dictation", async (original) => ({
  ...(await original<typeof import("../vendor/agents_kanban/lib/dictation")>()),
  openMic: speechIn.openMic,
}));
vi.mock("../api", () => ({ ...api, ApiError: class ApiError extends Error {} }));
// the setup file loaded the engine before the mocks above: loaded again, so the preview's engine is the mocked one
vi.resetModules();
const { KanbanHostProvider, setLocale } = await import("../vendor/agents_kanban");
setLocale("en");
const { prPreview } = await import("./PrPreview");

const URL5 = "https://github.com/o/r/pull/5";
const HEAD = "a".repeat(40);
const pr: PrData = {
  url: URL5,
  repo: "o/r",
  number: 5,
  title: "T",
  body_html: null,
  state: "open",
  head: HEAD,
  base: "main",
  branch: "f",
  additions: 2,
  deletions: 0,
  files_total: 1,
  files: [
    { path: "a.rb", previous: null, status: "modified", additions: 2, deletions: 0, patch: "@@ -1 +1,2 @@\n+x\n+y" },
  ],
};
const draft = (id: string, line: number, body: string, text: string | null = null): Draft => ({
  id,
  path: "a.rb",
  side: "new",
  line,
  quote: "+x",
  body,
  head: HEAD,
  text,
});
const KEY = reviewKey(7, URL5);
const stored = (): Review | null => JSON.parse(localStorage.getItem(KEY) ?? "null") as Review | null;

// the speech server: Alt+M is the key; what it hears is the test's to say
const speech = {
  shortcut: { code: "KeyM", alt: true, ctrl: false, meta: false, shift: false },
  transcribe: vi.fn(),
};
let host: HTMLElement;
let root: Root;
const button = (text: string, within: Element = host): HTMLButtonElement => {
  const b = [...within.querySelectorAll("button")].find(
    (x) => x.textContent === text || x.getAttribute("aria-label") === text,
  );
  if (!b) throw new Error(`no button ${text}`);
  return b;
};
// an update and every promise it settles
const flush = (f: () => void) =>
  act(() => {
    f();
    return Promise.resolve();
  });
const click = (b: HTMLElement) => flush(() => b.click());
const write = (box: HTMLTextAreaElement, text: string) =>
  flush(() => {
    Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype, "value")!.set!.call(box, text);
    box.dispatchEvent(new Event("input", { bubbles: true }));
  });
// a post answered when the test says so
function pending() {
  let ok!: (v: unknown) => void;
  let no!: (e: Error) => void;
  api.apiPost.mockReturnValueOnce(
    new Promise((res, rej) => {
      ok = res;
      no = rej;
    }),
  );
  return { ok, no };
}
async function open(review: Review) {
  localStorage.setItem(KEY, JSON.stringify(review));
  api.apiGet.mockResolvedValue(pr);
  await flush(() =>
    root.render(
      createElement(
        KanbanHostProvider,
        { value: { api: {}, dictation: speech } as unknown as KanbanHostValue },
        prPreview({
          card: { id: 7, assignee: "worker-1" } as CardFull,
          link: { label: "#5 r", url: URL5, by: "lead-1" } as CardLink,
          typeOf: (who) => ({ "worker-1": "worker", "lead-1": "lead" })[who] ?? null,
          onClose: () => {},
        }),
      ),
    ),
  );
}

beforeEach(() => {
  (globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;
  vi.resetAllMocks();
  localStorage.clear();
  host = document.createElement("div");
  document.body.appendChild(host);
  root = createRoot(host);
});
afterEach(() => {
  act(() => root.unmount());
  host.remove();
});

describe("Send", () => {
  it("posts every draft and the overall comment as ONE card comment, once, and they leave", async () => {
    api.apiPost.mockResolvedValue({ delivered: "queued: s1" });
    await open({ drafts: [draft("1", 1, "first"), draft("2", 2, "second")], summary: "overall" });
    await click(button("Send 3 comments"));
    expect(api.apiPost).toHaveBeenCalledTimes(1);
    const [path, body] = api.apiPost.mock.calls[0] as [string, { body: string }];
    expect(path).toBe("/api/cards/7/comment");
    for (const said of ["first", "second", "overall", "PR review: 3 comments"]) expect(body.body).toContain(said);
    expect(host.querySelector('[role="status"]')?.textContent).toBe("Sent · queued: s1");
    expect(host.querySelectorAll(".prv-draft")).toHaveLength(0);
    expect(stored()).toBeNull();
    expect(button("Send").disabled).toBe(true);
  });

  it("shows who assigned the PR and whom Send pings, each with their agent type's face", async () => {
    await open({ drafts: [], summary: "" });
    const by = host.querySelector(".prv-by .ak-face")!;
    expect(by.getAttribute("data-type")).toBe("lead");
    expect(host.querySelector(".prv-by .prv-who-name")?.textContent).toBe("lead-1");
    const to = host.querySelector(".prv-to")!;
    expect(to.textContent).toMatch(/^pings /);
    expect(to.querySelector(".prv-who-name")?.textContent).toBe("worker-1");
    expect(to.querySelector(".ak-face")?.getAttribute("data-type")).toBe("worker");
    expect(button("Send").className).toBe("btn"); // nothing to send: not the primary action
  });

  it("cannot post twice while one is on its way", async () => {
    const post = pending();
    await open({ drafts: [draft("1", 1, "first")], summary: "" });
    await click(button("Send 1 comment"));
    expect(button("Send 1 comment").disabled).toBe(true);
    await click(button("Send 1 comment"));
    expect(api.apiPost).toHaveBeenCalledTimes(1);
    await flush(() => post.ok({ delivered: "queued: s1" }));
  });

  it("a refused post keeps every draft and the overall comment, and says why", async () => {
    const post = pending();
    const review = { drafts: [draft("1", 1, "first")], summary: "overall" };
    await open(review);
    await click(button("Send 2 comments"));
    await flush(() => post.no(new Error("launcher down")));
    expect(host.querySelector('[role="status"]')?.textContent).toContain("launcher down");
    expect(stored()).toEqual(review);
    expect(button("Send 2 comments").disabled).toBe(false);
  });

  it("a comment added, and one edited, while it is posted stay as drafts", async () => {
    const post = pending();
    await open({ drafts: [draft("1", 1, "first"), draft("2", 2, "second")], summary: "" });
    await click(button("Send 2 comments"));
    const [, two] = [...host.querySelectorAll(".prv-draft")];
    await click(button("Edit", two));
    await write(two!.querySelector("textarea")!, "second, edited");
    await click(button("Add comment", two));
    await click(host.querySelectorAll<HTMLButtonElement>(".prv-add")[0]!);
    await write(host.querySelector<HTMLTextAreaElement>(".prv-editor textarea")!, "third");
    await click(button("Add comment"));
    await flush(() => post.ok({ delivered: "queued: s1" }));
    expect(stored()?.drafts.map((d) => d.body)).toEqual(["second, edited", "third"]);
  });

  const adds = () => host.querySelectorAll<HTMLButtonElement>(".prv-add");
  const boxes = () => [...host.querySelectorAll<HTMLTextAreaElement>(".prv-editor textarea")];

  it("waits for a comment that is being written: it is named, and never left out", async () => {
    await open({ drafts: [draft("1", 1, "first")], summary: "" });
    await click(adds()[1]!);
    await write(boxes()[0]!, "half");
    expect(button("Send 1 comment").disabled).toBe(true);
    expect(host.textContent).toContain("1 comment not added yet");
    await click(button("Add comment"));
    expect(button("Send 2 comments").disabled).toBe(false);
  });

  it("text being written survives an editor on another line, Escape and the preview closing", async () => {
    await open({ drafts: [], summary: "" });
    await click(adds()[0]!);
    await write(boxes()[0]!, "half");
    await flush(() => boxes()[0]!.dispatchEvent(new KeyboardEvent("keydown", { key: "Escape", bubbles: true })));
    await click(adds()[1]!);
    expect(boxes().map((b) => b.value)).toEqual(["half", ""]);
    act(() => root.unmount());
    root = createRoot(host);
    await open(stored()!);
    expect(boxes().map((b) => b.value)).toEqual(["half"]);
  });

  it("the focus goes to the new editor, back to the line on Cancel, to the comment once added", async () => {
    await open({ drafts: [], summary: "" });
    await click(adds()[1]!);
    expect(document.activeElement).toBe(boxes()[0]);
    await click(button("Cancel"));
    expect(document.activeElement).toBe(adds()[1]);
    await click(adds()[1]!);
    await write(boxes()[0]!, "done");
    await click(button("Add comment"));
    expect(document.activeElement).toBe(button("Edit"));
  });

  it("the lines are one tab stop per file, the arrows go between them", async () => {
    await open({ drafts: [], summary: "" });
    expect([...adds()].map((b) => b.tabIndex)).toEqual([0, -1]);
    adds()[0]!.focus();
    await flush(() => adds()[0]!.dispatchEvent(new KeyboardEvent("keydown", { key: "ArrowDown", bubbles: true })));
    expect(document.activeElement).toBe(adds()[1]);
  });
});

describe("dictation", () => {
  const mics = () => [...host.querySelectorAll<HTMLButtonElement>(".t-mic")];
  // a microphone the test holds: samples and a level of silence
  const mic = {
    sampleRate: 16000,
    samples: () => [new Float32Array(16000).fill(0.2)],
    level: () => 0,
    release: () => {},
  };
  // the server's answer: the text and its words, one every 0.3 s
  const hears = (text: string) =>
    speech.transcribe.mockResolvedValue({
      text,
      words: text.split(" ").map((w, i) => ({ word: ` ${w}`, start: i * 0.3, end: i * 0.3 + 0.2 })),
    });
  beforeEach(() => {
    speechIn.openMic.mockResolvedValue(mic);
  });

  it("every comment box has the mic: a line's and the whole PR's", async () => {
    await open({ drafts: [draft("1", 1, "first", "first")], summary: "" });
    expect(mics()).toHaveLength(2);
  });

  it("what is heard lands in the box; Send and Close wait until it stops", async () => {
    hears("hello there");
    await open({ drafts: [draft("1", 1, "first")], summary: "" });
    await click(mics()[0]!);
    expect(button("Send 1 comment").disabled).toBe(true);
    expect(button("Close").disabled).toBe(true);
    await click(mics()[0]!);
    expect(stored()?.summary).toBe("hello there");
    expect(button("Send 2 comments").disabled).toBe(false);
    expect(button("Close").disabled).toBe(false);
  });

  it("one microphone at a time: a box that starts stops the other", async () => {
    hears("one");
    await open({ drafts: [draft("1", 1, "first", "first")], summary: "" });
    await click(mics()[0]!);
    expect(mics().map((m) => m.dataset.phase)).toEqual(["rec", "idle"]);
    await click(mics()[1]!);
    expect(mics()[0]!.dataset.phase).not.toBe("rec");
    expect(mics()[1]!.dataset.phase).toBe("rec");
  });

  it("Escape while it listens stops the dictation, the preview stays", async () => {
    hears("kept");
    await open({ drafts: [], summary: "" });
    await click(mics()[0]!);
    const cancel = new Event("cancel", { cancelable: true });
    await flush(() => host.querySelector("dialog")!.dispatchEvent(cancel));
    expect(cancel.defaultPrevented).toBe(true);
    expect(stored()?.summary).toBe("kept");
  });

  // QA r9: the mic keeps the focus where it was, so Escape reaches the box being typed in, not the one listening
  it("Escape in a half-written line box stops the other box's dictation, and keeps both texts", async () => {
    hears("overall words");
    await open({ drafts: [draft("1", 1, "", "half")], summary: "" });
    const line = host.querySelector<HTMLTextAreaElement>(".prv-editor textarea")!;
    line.focus();
    await click(mics()[1]!);
    expect(mics()[1]!.dataset.phase).toBe("rec");
    const esc = new KeyboardEvent("keydown", { key: "Escape", bubbles: true, cancelable: true });
    await flush(() => line.dispatchEvent(esc));
    expect(mics()[1]!.dataset.phase).not.toBe("rec");
    expect(stored()?.summary).toBe("overall words");
    expect(stored()?.drafts[0]!.text).toBe("half");
  });

  it("the dictation key with no box focused speaks into the comment on the whole PR", async () => {
    hears("by key");
    await open({ drafts: [draft("1", 1, "first", "first")], summary: "" });
    const key = (type: string) => new KeyboardEvent(type, { code: "KeyM", key: "m", altKey: true, bubbles: true });
    await flush(() => host.querySelector(".prv-head")!.dispatchEvent(key("keydown")));
    expect(mics().at(-1)!.dataset.phase).toBe("rec");
    await flush(() => window.dispatchEvent(key("keyup")));
    expect(stored()?.summary).toBe("by key");
  });
});
