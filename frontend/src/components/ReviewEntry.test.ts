// card #907: the Agents row's PR entry — the Acknowledge button sits on its own line after `.ag-rev`, so the card title is not
// squeezed and the PR link stays `.ag-rev`'s last child (agents.css styles `.ag-rev a:last-child`).
import { createElement } from "react";
import { renderToStaticMarkup } from "react-dom/server";
import { MemoryRouter } from "react-router-dom";
import { describe, expect, it } from "vitest";
import type { AgentReview } from "../types";
import { ReviewEntry } from "./Agents";

const review: AgentReview = {
  id: 7,
  slug: "x/y",
  title: "Paginate the product listing",
  path: "/p?card=7",
  pr_url: "https://h/pr/7",
  acknowledgeable: true,
};
const html = (r: AgentReview = review) =>
  renderToStaticMarkup(createElement(MemoryRouter, null, createElement(ReviewEntry, { r })));
// `.ag-rev`'s markup: from its open tag to the button's wrapper that follows it
const revSpan = () => /<span class="ag-rev">(.*?)<\/span><span class="ack ag-ack">/s.exec(html())?.[1];

describe("ReviewEntry", () => {
  it("renders the Acknowledge button after .ag-rev, on its own line", () => {
    expect(revSpan()).toBeDefined();
    expect(revSpan()).not.toContain("ack-btn");
    expect(html()).toMatch(/<\/span><span class="ack ag-ack"><button[^>]*class="btn small ack-btn"/);
  });
  it("makes the PR link the last child of .ag-rev", () => {
    expect(revSpan()).toMatch(/<a href="https:\/\/h\/pr\/7"[^>]*>[^<]*<\/a>$/);
  });
  // card #907: an escalated card (progress / worker watch) stays in Needs you whatever is pressed: no button, row as before
  it("offers no button when the server says the card is not acknowledgeable", () => {
    const h = html({ ...review, acknowledgeable: false });
    expect(h).not.toContain("ack");
    expect(h).toContain('<span class="ag-rev">');
  });
});
