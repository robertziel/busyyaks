// @vitest-environment happy-dom
// The group table's counts and their phone units.
import { createElement } from "react";
import { renderToStaticMarkup } from "react-dom/server";
import { MemoryRouter } from "react-router-dom";
import { describe, expect, it } from "vitest";
import { NO_FILTERS, type Group, type Summary } from "../../lib/agentUsage";
import { Groups } from "./Groups";

const row = {
  key: "s1",
  label: "by_x",
  share: 1,
  input: 1,
  output: 2,
  cache_read: 3,
  cache_write: 4,
  messages: 1,
  tool_calls: 2,
  sessions: 1,
  active_minutes: 1,
  unread: 0,
};

function table(group: Group) {
  const s = {
    group_by: group,
    metric: "output",
    groups: [row],
    more: 0,
  } as unknown as Summary;
  const host = document.createElement("div");
  const el = createElement(Groups, {
    s,
    f: { ...NO_FILTERS, group },
    onFilter: () => undefined,
  });
  host.innerHTML = renderToStaticMarkup(createElement(MemoryRouter, null, el));
  const unit = (area: string) => host.querySelector(`tbody [data-area="${area}"]`)?.getAttribute("data-unit");
  return { heads: host.querySelectorAll("thead th").length, unit };
}

describe("the group table", () => {
  it("says one of a thing in the singular", () => {
    const { unit } = table("type");
    expect([unit("sessions"), unit("messages"), unit("tool_calls")]).toEqual(["session", "msg", "calls"]);
  });
  it("keeps a session's id apart from its name, which alone is cut", () => {
    const s = { group_by: "session", metric: "output", more: 0, groups: [{ ...row, name: "by_x", tag: "abcd1234" }] };
    const el = createElement(Groups, {
      s: s as unknown as Summary,
      f: { ...NO_FILTERS, group: "session" },
      onFilter: () => undefined,
    });
    const html = renderToStaticMarkup(createElement(MemoryRouter, null, el));
    expect(html).toContain('<span class="us-clip">by_x</span><span class="us-tag">abcd1234</span>');
  });
  it("has no Sessions column when a group is a session", () => {
    const { heads, unit } = table("session");
    expect([heads, unit("sessions")]).toEqual([table("type").heads - 1, undefined]);
  });
});
