import { readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";
import {
  anchor,
  count,
  draftsAt,
  EMPTY,
  fence,
  inlineCode,
  parsePatch,
  parseReview,
  readReview,
  reviewComment,
  unfinished,
  unplaced,
  writeReview,
  type Draft,
  type PrData,
} from "./prReview";

const HEAD = "a".repeat(40);
const draft = (o: Partial<Draft> = {}): Draft => ({
  id: "1",
  path: "a.rb",
  side: "new",
  line: 11,
  quote: "+new",
  body: "why?",
  head: HEAD,
  text: null,
  ...o,
});
const PATCH = "@@ -10,2 +10,3 @@ def x\n same\n-old\n+new\n+--- x\n\\ No newline at end of file\n@@ -50 +51 @@\n end";

describe("parsePatch", () => {
  it("numbers each line on its own side, hunk by hunk", () => {
    expect(parsePatch(PATCH).map((l) => [l.kind, l.old, l.new])).toEqual([
      ["hunk", null, null],
      ["ctx", 10, 10],
      ["del", 11, null],
      ["add", null, 11],
      ["add", null, 12],
      ["note", null, null],
      ["hunk", null, null],
      ["ctx", 50, 51],
    ]);
  });
  it("a closing newline is not a line", () => {
    expect(parsePatch(`${PATCH}\n`)).toEqual(parsePatch(PATCH));
  });
  it("a deleted line is commented by its old number, any other by its new one, a hunk head by none", () => {
    expect(parsePatch(PATCH).map(anchor)).toEqual([
      null,
      { side: "new", line: 10 },
      { side: "old", line: 11 },
      { side: "new", line: 11 },
      { side: "new", line: 12 },
      null,
      null,
      { side: "new", line: 51 },
    ]);
  });
});

describe("the drafts", () => {
  const pr = { head: HEAD, files: [{ path: "a.rb", patch: PATCH }] } as unknown as PrData;
  it("shows a draft under its line only on the head it was written on", () => {
    const r = { drafts: [draft(), draft({ id: "2", head: "b".repeat(40) })], summary: "" };
    expect(draftsAt(r, HEAD, "a.rb", { side: "new", line: 11 }).map((d) => d.id)).toEqual(["1"]);
    expect(draftsAt(r, HEAD, "a.rb", { side: "old", line: 11 })).toEqual([]);
  });
  it("lists every draft that has no line here: another head's, a gone file's, a gone line's", () => {
    const r = {
      drafts: [
        draft(),
        draft({ id: "2", head: "b".repeat(40) }),
        draft({ id: "3", path: "gone.rb" }),
        draft({ id: "4", line: 99 }),
      ],
      summary: "",
    };
    expect(unplaced(r, pr).map((d) => d.id)).toEqual(["2", "3", "4"]);
  });
  it("counts the line comments and the overall one", () => {
    expect(count(EMPTY)).toBe(0);
    expect(count({ drafts: [draft()], summary: " " })).toBe(1);
    expect(count({ drafts: [draft()], summary: "ok" })).toBe(2);
  });
});

describe("the one comment they become", () => {
  it("names the PR and the head, quotes each line, says a removed line and another head", () => {
    const r = {
      drafts: [draft({ body: " why? " }), draft({ side: "old", quote: "-old", body: "keep", head: "b".repeat(40) })],
      summary: "Two things.\n",
    };
    expect(reviewComment({ url: "https://github.com/o/r/pull/5", head: HEAD }, r)).toBe(
      [
        "**PR review: 3 comments** on https://github.com/o/r/pull/5 at `aaaaaaa`",
        "Two things.",
        "**1.** `a.rb:11`\n\n~~~diff\n+new\n~~~\n\nwhy?",
        "**2.** `a.rb:11` (removed line, at `bbbbbbb`)\n\n~~~diff\n-old\n~~~\n\nkeep",
      ].join("\n\n"),
    );
  });
  // the same file is rendered by the board's renderer (test/integration/pr_preview_api_test.rb): both sides of the escape
  it("writes hostile file names as lib/fixtures/pr_review_comment.md has them, to the byte", () => {
    const names = ["a\n\n# Injected\n\nb", "x`y", "x``y`z", "i![p](https://evil.example/p.png)"];
    const r = {
      drafts: names.map((path, i) => draft({ path, line: i + 1, quote: "+~~~ ``` code", body: `comment ${i + 1}` })),
      summary: "",
    };
    const pr = { url: "https://github.com/o/r/pull/5", head: HEAD };
    const file = new URL("./fixtures/pr_review_comment.md", import.meta.url);
    expect(`${reviewComment(pr, r)}\n`).toBe(readFileSync(file, "utf8"));
  });
  it("a line of tildes cannot close its quote, a name of backticks its code span", () => {
    expect(fence("+x")).toBe("~~~");
    expect(fence("+~~~~")).toBe("~~~~~");
    expect(inlineCode("a`b:1")).toBe("`` a`b:1 ``");
    expect(inlineCode("a``b`c")).toBe("``` a``b`c ```");
  });
  it("a file name never leaves its code span: line breaks and control characters are shown as their codes", () => {
    const name = "a\n\n# Injected\r\u0085\u2028\u2029\u001b\u202eb";
    const said = reviewComment({ url: "u", head: HEAD }, { drafts: [draft({ path: name })], summary: "" });
    expect(said).toContain("`a\\u{a}\\u{a}# Injected\\u{d}\\u{85}\\u{2028}\\u{2029}\\u{1b}\\u{202e}b:11`");
    expect(said.split("\n").some((l) => l.startsWith("#"))).toBe(false);
  });
});

describe("a comment being written", () => {
  const half = draft({ id: "2", body: "", text: "half" });
  it("is not counted and not posted until it is added; Send waits for it", () => {
    const r = { drafts: [draft(), half, draft({ id: "3", text: "why? more" })], summary: "" };
    expect([count(r), unfinished(r)]).toEqual([2, 2]);
    expect(reviewComment({ url: "u", head: HEAD }, r)).not.toContain("half");
  });
  it("an editor that is empty, or holds what was added, holds nothing back", () => {
    const r = { drafts: [draft({ text: "why?" }), draft({ id: "2", body: "", text: " " })], summary: "" };
    expect([count(r), unfinished(r)]).toEqual([1, 0]);
  });
  it("is kept with its text; an editor left empty is not", () => {
    const r = { drafts: [half, draft({ id: "3", body: "", text: "" })], summary: "" };
    expect(parseReview(JSON.stringify(r)).drafts).toEqual([half]);
  });
});

describe("storage", () => {
  const mem = () => {
    const m = new Map<string, string>();
    return {
      getItem: (k: string) => m.get(k) ?? null,
      setItem: (k: string, v: string) => void m.set(k, v),
      removeItem: (k: string) => void m.delete(k),
      m,
    };
  };
  it("keeps the review and drops an empty one", () => {
    const s = mem();
    const r = { drafts: [draft()], summary: "x" };
    expect(writeReview(() => s, "k", r)).toBe(true);
    expect(readReview(() => s, "k")).toEqual(r);
    writeReview(() => s, "k", EMPTY);
    expect(s.m.size).toBe(0);
  });
  it("what this page did not write is no review", () => {
    for (const raw of [null, "", "{", "null", "[]", '{"drafts":[{}],"summary":""}', '{"drafts":[],"summary":1}'])
      expect(parseReview(raw)).toEqual(EMPTY);
  });
  it("a refused storage says it keeps nothing", () => {
    const refused = () => {
      throw new Error("denied");
    };
    expect(readReview(refused, "k")).toEqual(EMPTY);
    expect(writeReview(refused, "k", EMPTY)).toBe(false);
  });
});
