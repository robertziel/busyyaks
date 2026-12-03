// The PR preview's review (card 735): a patch cut into lines, the drafts kept in this browser until they are sent, and
// the ONE card comment they become — one comment, so the card's agent gets one ping for the whole review.
export type PrFile = {
  path: string;
  previous: string | null;
  status: string;
  additions: number | null;
  deletions: number | null;
  patch: string | null; // null = GitHub sends none (binary, too large)
};
export type PrData = {
  url: string;
  repo: string;
  number: number;
  title: string;
  body_html: string | null;
  state: "open" | "draft" | "merged" | "closed"; // Busyyaks::PrDiff.state
  head: string;
  base: string;
  branch: string;
  additions: number | null;
  deletions: number | null;
  files_total: number;
  files: PrFile[];
};

export type Side = "old" | "new";
export type Line = {
  kind: "hunk" | "ctx" | "add" | "del" | "note";
  old: number | null;
  new: number | null;
  text: string; // as in the patch, its marker included
};

export function parsePatch(patch: string): Line[] {
  let o = 0;
  let n = 0;
  // a closing newline is no line of its own (a blank context line is " ")
  return patch
    .replace(/\n$/, "")
    .split("\n")
    .map((text): Line => {
      const at = /^@@ -(\d+)(?:,\d+)? \+(\d+)(?:,\d+)? @@/.exec(text);
      if (at) {
        o = Number(at[1]);
        n = Number(at[2]);
        return { kind: "hunk", old: null, new: null, text };
      }
      if (text.startsWith("+")) return { kind: "add", old: null, new: n++, text };
      if (text.startsWith("-")) return { kind: "del", old: o++, new: null, text };
      if (text.startsWith("\\")) return { kind: "note", old: null, new: null, text };
      return { kind: "ctx", old: o++, new: n++, text };
    });
}

// the side and number a line is commented by: a deleted line by its old number, any other by its new one
export function anchor(l: Line): { side: Side; line: number } | null {
  if (l.kind === "del" && l.old !== null) return { side: "old", line: l.old };
  if ((l.kind === "add" || l.kind === "ctx") && l.new !== null) return { side: "new", line: l.new };
  return null;
}

// body: the comment as added ("" = not added yet); text: what its open editor holds (null = no editor open), kept with it
// so nothing that closes the editor or the preview drops it. head: the commit the line was read on — a push while drafts wait never moves them to other code
export type Draft = {
  id: string;
  path: string;
  side: Side;
  line: number;
  quote: string;
  body: string;
  head: string;
  text: string | null;
};
export type Review = { drafts: Draft[]; summary: string };
export const EMPTY: Review = { drafts: [], summary: "" };
// what Send posts: the comments that were added
export const added = (r: Review): Draft[] => r.drafts.filter((d) => d.body !== "");
// editors holding text that was not added: Send waits for them
export const unfinished = (r: Review): number =>
  r.drafts.filter((d) => d.text !== null && d.text.trim() !== "" && d.text.trim() !== d.body).length;
export const count = (r: Review): number => added(r).length + (r.summary.trim() ? 1 : 0);
// the drafts shown under a line; a draft written on another head has no line here (it is listed apart)
export const draftsAt = (r: Review, head: string, path: string, at: { side: Side; line: number }): Draft[] =>
  r.drafts.filter((d) => d.head === head && d.path === path && d.side === at.side && d.line === at.line);

// the drafts with no line in what is shown: an earlier head's, or a file's the PR no longer changes
export function unplaced(r: Review, pr: PrData): Draft[] {
  const lines = new Set<string>();
  for (const f of pr.files)
    for (const l of parsePatch(f.patch ?? "")) {
      const a = anchor(l);
      if (a) lines.add(`${f.path}\n${a.side}\n${a.line}`);
    }
  return r.drafts.filter((d) => d.head !== pr.head || !lines.has(`${d.path}\n${d.side}\n${d.line}`));
}

const longest = (s: string, run: RegExp): number => Math.max(0, ...(s.match(run) ?? []).map((x) => x.length));
// a fence longer than any run of its own character in what it holds: the code can never close it. Tildes: the board's
// renderer joins a backtick fence to a later run of backticks (the engine's slack fences)
export const fence = (code: string): string => "~".repeat(Math.max(3, 1 + longest(code, /~+/g)));

// A file name, the PR author's to choose, inside one inline code span: every line break and control character is shown
// as its code (a blank line would end the span and the rest would be the operator's own words), and the span's marker
// is a run of backticks the name does not have.
export function inlineCode(s: string): string {
  const name = s.replace(/[\p{Cc}\p{Cf}\p{Zl}\p{Zp}]/gu, (c) => `\\u{${c.codePointAt(0)!.toString(16)}}`);
  if (!name.includes("`")) return `\`${name}\``;
  const runs = new Set((name.match(/`+/g) ?? []).map((x) => x.length));
  let n = 1;
  while (runs.has(n)) n++;
  const mark = "`".repeat(n);
  return `${mark} ${name} ${mark}`;
}

// What the agent reads (markdown). In English whatever the operator's language: it is the board's text, not the UI's.
export function reviewComment(pr: { url: string; head: string }, r: Review): string {
  const n = count(r);
  const out = [`**PR review: ${n} ${n === 1 ? "comment" : "comments"}** on ${pr.url} at \`${pr.head.slice(0, 7)}\``];
  if (r.summary.trim()) out.push(r.summary.trim());
  for (const [i, d] of added(r).entries()) {
    const where = [d.side === "old" ? "removed line" : "", d.head === pr.head ? "" : `at \`${d.head.slice(0, 7)}\``];
    const said = where.filter(Boolean).join(", ");
    const f = fence(d.quote);
    out.push(
      `**${i + 1}.** ${inlineCode(`${d.path}:${d.line}`)}${said ? ` (${said})` : ""}\n\n${f}diff\n${d.quote}\n${f}\n\n${d.body.trim()}`,
    );
  }
  return out.join("\n\n");
}

// The drafts, per card and PR, in this browser. Storage missing or refused → they live as long as the page.
type Store = Pick<Storage, "getItem" | "setItem" | "removeItem">;
export const reviewKey = (card: number, url: string): string => `pr-review:${card}:${url}`;

const isDraft = (d: unknown): d is Draft => {
  if (typeof d !== "object" || d === null) return false;
  const v = d as Record<string, unknown>;
  return (
    ["id", "path", "quote", "body", "head"].every((k) => typeof v[k] === "string") &&
    (v.text === null || typeof v.text === "string") &&
    (v.side === "old" || v.side === "new") &&
    typeof v.line === "number"
  );
};

export function parseReview(raw: string | null): Review {
  if (!raw) return EMPTY;
  try {
    const v = JSON.parse(raw) as { drafts?: unknown; summary?: unknown } | null;
    if (!v || !Array.isArray(v.drafts) || !v.drafts.every(isDraft) || typeof v.summary !== "string") return EMPTY;
    // an editor left empty is nothing to come back to
    const kept = v.drafts.filter((d) => d.body !== "" || d.text?.trim());
    return { drafts: kept, summary: v.summary };
  } catch {
    return EMPTY; // not a review this page wrote
  }
}

export function readReview(store: () => Store, key: string): Review {
  try {
    return parseReview(store().getItem(key));
  } catch {
    return EMPTY;
  }
}

// → whether it is kept: false = this browser keeps nothing (said in the preview, never silent)
export function writeReview(store: () => Store, key: string, r: Review): boolean {
  try {
    if (r.drafts.length === 0 && r.summary === "") store().removeItem(key);
    else store().setItem(key, JSON.stringify(r));
    return true;
  } catch {
    return false;
  }
}
