// Acknowledge (card #907): the call's outcome, which rows offer the button, and the button's markup.
import { createElement } from "react";
import { renderToStaticMarkup } from "react-dom/server";
import { describe, expect, it, vi } from "vitest";
import { ApiError } from "../api";
import { AcknowledgeButton } from "../components/AcknowledgeButton";
import { canAcknowledge, sendAcknowledge } from "./acknowledge";
import { byKind, type Waiting, type WaitingCard } from "./waiting";

const card = (id: number, extra: Partial<WaitingCard> = {}): WaitingCard => ({
  id,
  title: `card ${id}`,
  column: "check_col",
  column_label: "Human Check",
  kind: "review",
  since: null,
  needs_operator: false,
  blocked: false,
  question_first_line: null,
  owner_session: null,
  approved: null,
  approved_by: null,
  carried_on: null,
  acknowledgeable: true,
  ...extra,
});
const gate = { waiting_columns: ["check_col"] };

describe("sendAcknowledge", () => {
  it("posts acknowledged: true to the card's route and answers null", async () => {
    const post = vi.fn(() => Promise.resolve({}));
    expect(await sendAcknowledge(7, post)).toBeNull();
    expect(post).toHaveBeenCalledWith("/api/cards/7/acknowledge", { acknowledged: true });
  });
  it("answers the server's own refusal, never swallowing it", async () => {
    const post = () => Promise.reject(new ApiError(422, "card #7 has an open question: answer it"));
    expect(await sendAcknowledge(7, post)).toBe("card #7 has an open question: answer it");
    expect(await sendAcknowledge(7, () => Promise.reject(new Error("offline")))).toBe("Error: offline");
  });
});

describe("canAcknowledge / the rows that offer it", () => {
  it("reads the server's one rule: a plain gate card is offered it, an escalated one or a question is not", () => {
    expect(canAcknowledge(card(1))).toBe(true);
    expect(canAcknowledge(card(2, { progress_stale: "no progress for 90 min", acknowledgeable: false }))).toBe(false);
    expect(canAcknowledge(card(3, { kind: "ask", needs_operator: true, acknowledgeable: false }))).toBe(false);
  });
  it("only the to-review rows carry it: not an ask row, not an approved one", () => {
    const w: Waiting = {
      waiting_columns: ["check_col"],
      total: 3,
      launch_failures: [],
      lead_ends: [],
      projects: [
        {
          slug: "g/r",
          icon: null,
          count: 3,
          ...gate,
          cards: [
            card(1),
            card(2, { column: "doing", acknowledgeable: false }),
            card(3, { kind: "ask", needs_operator: true, acknowledgeable: false }),
          ],
        },
      ],
      approved: [{ slug: "g/r", icon: null, count: 1, cards: [card(4, { kind: "approved" })] }],
    };
    const g = byKind(w);
    expect(g.review.rows.map((r) => [r.card.id, r.acknowledgeable])).toEqual([
      [1, true],
      [2, false],
    ]);
    expect(g.ask.rows.map((r) => r.acknowledgeable)).toEqual([false]);
    expect(g.approved.rows.map((r) => r.acknowledgeable)).toEqual([false]);
  });
});

describe("AcknowledgeButton", () => {
  it("is a real button naming its card, with a title saying what it does", () => {
    const html = renderToStaticMarkup(createElement(AcknowledgeButton, { id: 5, className: "ww-ack" }));
    expect(html).toContain('<button type="button" class="btn small ack-btn"');
    expect(html).toContain('aria-label="Acknowledge card #5"');
    expect(html).toContain("Stop counting this wait as waiting for you");
    expect(html).toContain(">Acknowledge</button>");
    expect(html).toContain('class="ack ww-ack"');
    expect(html).not.toContain("disabled");
  });
});
