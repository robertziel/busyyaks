// The Agents sidebar's compact row: what each of its lines says. The name owns line 1 (beside it only its age); line 2
// is one short state word + the card tags + the figures (launcher off the norm, running subagents), all drawn whole,
// and one detail that may be cut; a third line exists only for a row that waits for you and owns other cards. The
// launcher is named only where it differs from what most sessions run. Pure: the view and its tests use it.
import type { AgentGroup, AgentSession, AgentState } from "../types";
import { t } from "../i18n/shell";

export const stateLabel = (s: AgentState): string => t(`agentRow.state.${s}`);

type Card = AgentSession["cards"][number];

// what a card's row adds: it waits for CI, for the world, or is approved and carried on by its agent — none for you.
// `word` = the compact row's tag, drawn whole; `text` = the uncut lines' tail (a function: the words are the current
// locale's, never read at import)
const flags = (): { on: (c: Card) => boolean; word: string; text: string }[] => [
  { on: (c) => !!c.gate_hold, word: t("agentRow.flag.ciWord"), text: t("agentRow.flag.ciText") },
  { on: (c) => !!c.blocked_external, word: t("agentRow.flag.extWord"), text: t("agentRow.flag.extText") },
  { on: (c) => c.approved_carried_on, word: t("agentRow.flag.approved"), text: t("agentRow.flag.approved") },
  { on: (c) => c.acknowledged, word: t("agentRow.flag.acknowledged"), text: t("agentRow.flag.acknowledged") },
];

const tail = (c: Card) =>
  flags()
    .filter((f) => f.on(c))
    .map((f) => ` · ${f.text}`)
    .join("");

// the cards not already on the why line (its questions and reviews)
const otherCards = (s: AgentSession): Card[] => {
  const shown = new Set([...s.asks, ...s.reviews].map((c) => c.id));
  return s.cards.filter((c) => !shown.has(c.id));
};

// The cards it owns that are not done, by their column's label, then how many are — or that it owns none. `tails`
// false = without what each card waits for (the compact row draws that as whole tags: cardFlags)
export function cardLine(s: AgentSession, tails = true): string {
  if (!s.cards_known) return t("agentRow.notRegistered");
  const parts = otherCards(s).map((c) => `#${c.id} ${c.column_label}${tails ? tail(c) : ""}`);
  if (s.cards_finished > 0) parts.push(t("agentRow.done", { n: s.cards_finished }));
  return parts.length ? parts.join(" · ") : s.asks.length + s.reviews.length ? "" : t("agentRow.noCards");
}

// the compact row's card tags, each once, drawn whole at the end of line 2 (the cut detail never hides them):
// `title` = the cards each one is about
export function cardFlags(s: AgentSession): { word: string; title: string }[] {
  if (!s.cards_known) return [];
  const others = otherCards(s);
  return flags().flatMap((f) => {
    const ids = others.filter(f.on).map((c) => `#${c.id}`);
    return ids.length ? [{ word: f.word, title: `${ids.join(", ")} ${f.text}` }] : [];
  });
}

// the one line of a blocked / review session: what it waits for
export function why(s: AgentSession): string {
  const d = s.dialogs[0];
  if (d) return d.question || d.command || t("agentRow.dialog");
  if (s.waiting_for[0]) return s.waiting_for[0];
  const a = s.asks[0];
  if (a) return t("agentRow.ask", { id: a.id, text: a.question || a.title });
  const r = s.reviews[0];
  if (r) return t("agentRow.inReview", { id: r.id, title: r.title });
  return s.state_by ?? t("agentRow.waiting");
}

// the pane's title, else the last two dirs of its cwd — null when it has neither
export const paneTitle = (s: AgentSession): string | null =>
  s.title ?? (s.cwd ? s.cwd.split("/").slice(-2).join("/") : null);

const label = (s: AgentSession) => s.engines.join("·");

// The launcher most sessions run: the one label MORE than half of them carry — null when none does (then every row
// names its own: with no majority nothing is "the norm")
export function engineNorm(groups: AgentGroup[]): string | null {
  const all = groups.flatMap((g) => g.sessions);
  const count = new Map<string, number>();
  for (const s of all) count.set(label(s), (count.get(label(s)) ?? 0) + 1);
  for (const [l, n] of count) if (n * 2 > all.length) return l;
  return null;
}

// the launcher tag a row shows: only one that is not the norm (the norm is in the tooltip and the open row)
export const engineTag = (s: AgentSession, norm: string | null): string | null => (label(s) === norm ? null : label(s));

export type RowTag = { word: string; tone: AgentState };

// The state as ONE short word, drawn whole: a working session's is its phase (thinking · tool · writing · subagents;
// no evidence on screen = "working"); an idle session has none — its dot says it
export function stateTag(s: AgentSession): RowTag | null {
  if (s.state === "idle") return null;
  if (s.state === "working") return { word: s.phase ?? stateLabel("working"), tone: "working" };
  return { word: stateLabel(s.state), tone: s.state };
}

export type RowLines = {
  detail: string; // line 2, after the state word: cut with an ellipsis when it does not fit
  waits: boolean; // the detail is what it waits for (drawn in the state's colour)
  more: string; // line 3 — "" = no third line
};

// Line 2's detail and the optional line 3 — the cards without their tails (cardFlags draws those whole). A row that
// waits for you: what it waits for, then its other cards below.
// Any other row is two lines: its cards — or, owning none, the pane's title (a session with no
// card is named by what it does); "not registered: cards unknown" is always said
export function rowLines(s: AgentSession): RowLines {
  const cards = cardLine(s, false);
  const none = cards === t("agentRow.noCards");
  if (s.state === "blocked" || s.state === "review") return { detail: why(s), waits: true, more: none ? "" : cards };
  const about = none ? (paneTitle(s) ?? cards) : cards;
  return { detail: about, waits: false, more: "" };
}

// The open row's card links: each card it owns that is not done and not already linked above it as a
// question or a review, with its column and what it waits for (`where`); `note` = how many are done, or that it owns
// none / is not registered — null when there is nothing to say
export function cardLinks(s: AgentSession): { cards: { card: Card; where: string }[]; note: string | null } {
  if (!s.cards_known) return { cards: [], note: t("agentRow.notRegistered") };
  const cards = otherCards(s).map((card) => ({ card, where: `${card.column_label}${tail(card)}` }));
  if (s.cards_finished > 0) return { cards, note: t("agentRow.done", { n: s.cards_finished }) };
  const none = cards.length === 0 && s.asks.length + s.reviews.length === 0;
  return { cards, note: none ? t("agentRow.noCards") : null };
}

// the figure at the end of line 2: its running subagents — null = none
export const subagentFigure = (s: AgentSession): { text: string; title: string } | null =>
  s.subagents > 0
    ? { text: t("agentRow.sub", { n: s.subagents }), title: t("agentRow.subRunning", { n: s.subagents }) }
    : null;

// the row's tooltip: everything the compact row may cut or leave out
export function rowTitle(s: AgentSession): string {
  const state = `${stateLabel(s.state)}${s.unread ? ` · ${t("agents.unread")}` : ""}${s.state_by ? ` — ${s.state_by}` : ""}`;
  const cards = cardLine(s);
  return [s.name, state, label(s), subagentFigure(s)?.title, paneTitle(s), cards].filter(Boolean).join("\n");
}
