// @vitest-environment happy-dom
// An activity row's cells: the column under the model, the project cell the project and the card — only the card when
// the page is filtered to one project.
import { createElement } from "react";
import { renderToStaticMarkup } from "react-dom/server";
import { MemoryRouter } from "react-router-dom";
import { describe, expect, it } from "vitest";
import type { Entry } from "../../lib/agentUsage";
import { FeedTable } from "./Feed";

const entry: Entry = {
  first_at: 1,
  last_at: 2,
  session: "by_x",
  session_id: "s1",
  agent_id: "",
  type: "worker",
  project: "o/r",
  card: 7,
  card_title: "Fix it",
  column: "Human review",
  model: "m-big",
  input: 1,
  output: 2,
  cache_read: 3,
  cache_write: 4,
  messages: 5,
  tool_calls: 6,
  unread: 0,
};

function cells(oneProject: boolean) {
  const table = createElement(FeedTable, { entries: [entry], nowMs: 10_000, oneProject });
  const host = document.createElement("div");
  host.innerHTML = renderToStaticMarkup(createElement(MemoryRouter, null, table));
  const text = (area: string) =>
    [...host.querySelectorAll(`tbody [data-area="${area}"] > span`)].map((e) => e.textContent);
  return { project: text("project"), model: text("model") };
}

describe("an activity row", () => {
  it("shortens a subagent of unknown role in the chip and keeps the whole words as its title", () => {
    const table = createElement(FeedTable, {
      entries: [{ ...entry, type: "subagent" }],
      nowMs: 10_000,
      oneProject: false,
    });
    const html = renderToStaticMarkup(createElement(MemoryRouter, null, table));
    expect(html).toContain('<span class="us-chip" title="subagent (role unknown)">subagent</span>');
  });
  it("puts the column under the model, not beside the project", () => {
    expect(cells(false)).toEqual({ project: ["o/r", "#7 Fix it"], model: ["m-big", "Human review"] });
  });
  it("holds only the card when one project is filtered", () => {
    expect(cells(true)).toEqual({ project: ["#7 Fix it"], model: ["m-big", "Human review"] });
  });
});
