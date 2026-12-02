// @vitest-environment happy-dom
// The palette's commands (card #752): running one closes the palette and gives the focus back to what opened it — never
// to the page's <body> (audit m8).
import { act, createElement } from "react";
import { createRoot, type Root } from "react-dom/client";
import { MemoryRouter } from "react-router-dom";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { ACTION_EVENT } from "../lib/keymap";
import { FlashProvider } from "./Flash";
import { Search } from "./Search";

let root: Root;
let host: HTMLElement;
beforeEach(() => {
  (globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;
  vi.stubGlobal("busyyaksSkin", { choices: [], get: () => "dark", label: (c: string) => c });
  host = document.createElement("div");
  document.body.appendChild(host);
  root = createRoot(host);
  act(() => root.render(createElement(MemoryRouter, null, createElement(FlashProvider, null, createElement(Search)))));
});
afterEach(() => {
  act(() => root.unmount());
  host.remove();
  vi.unstubAllGlobals();
});

const key = (k: string) =>
  act(() => {
    document.querySelector(".sp-input")!.dispatchEvent(new KeyboardEvent("keydown", { key: k, bubbles: true }));
  });

describe("Search: a command", () => {
  it("runs, closes the palette and puts the focus back on the opener", () => {
    const ran: unknown[] = [];
    const on = (e: Event) => ran.push((e as CustomEvent).detail);
    document.addEventListener(ACTION_EVENT, on);
    const trigger = host.querySelector<HTMLButtonElement>(".search-trigger")!;
    trigger.focus();
    act(() => trigger.click());
    expect(document.querySelector(".spotlight")).not.toBeNull();
    key("End"); // the last row: the last command (Customize this page)
    key("Enter");
    document.removeEventListener(ACTION_EVENT, on);
    expect(ran).toEqual(["customize"]);
    expect(document.querySelector(".spotlight")).toBeNull();
    expect(document.activeElement).toBe(trigger);
  });
});
