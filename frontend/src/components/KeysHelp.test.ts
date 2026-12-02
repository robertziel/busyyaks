// @vitest-environment happy-dom
// The keyboard cheatsheet is a modal (card #752, audit m7 / M4): Tab cycles inside it, Esc is its own (taken before the
// page's: it closes the cheatsheet only), and closing gives the focus back to what had it.
import { act, createElement } from "react";
import { createRoot, type Root } from "react-dom/client";
import { MemoryRouter } from "react-router-dom";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { readKeymap, runAction } from "../lib/keymap";
import { KeysHelp } from "./KeysHelp";

let root: Root;
let host: HTMLElement;
let opener: HTMLButtonElement;
beforeEach(() => {
  (globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;
  vi.stubGlobal("navigator", { ...navigator, platform: "Linux" });
  host = document.createElement("div");
  document.body.appendChild(host);
  opener = document.createElement("button");
  document.body.appendChild(opener);
  root = createRoot(host);
  act(() => root.render(createElement(MemoryRouter, null, createElement(KeysHelp, { keymap: readKeymap(false) }))));
});
afterEach(() => {
  act(() => root.unmount());
  host.remove();
  opener.remove();
  vi.unstubAllGlobals();
});

const press = (k: string, shiftKey = false) => {
  const e = new KeyboardEvent("keydown", { key: k, shiftKey, bubbles: true, cancelable: true });
  act(() => {
    (document.activeElement ?? document.body).dispatchEvent(e);
  });
  return e;
};

describe("KeysHelp", () => {
  it("keeps Tab inside, takes its Esc before the page and gives the focus back", () => {
    opener.focus();
    act(() => {
      runAction("keys");
    });
    const panel = document.querySelector<HTMLElement>(".keys-panel")!;
    expect(document.activeElement).toBe(panel);
    const stops = [...panel.querySelectorAll<HTMLElement>("a[href], button")];
    expect(stops.length).toBeGreaterThanOrEqual(2);
    press("Tab", true); // from the panel itself, backwards: the last stop
    expect(document.activeElement).toBe(stops.at(-1));
    expect(press("Tab").defaultPrevented).toBe(true); // past the last: the first
    expect(document.activeElement).toBe(stops[0]);
    // the page's own Esc listener (Customize mode's) never gets it
    const page: string[] = [];
    const onPage = (e: KeyboardEvent) => page.push(e.key);
    document.addEventListener("keydown", onPage);
    expect(press("Escape").defaultPrevented).toBe(true);
    document.removeEventListener("keydown", onPage);
    expect(page).toEqual([]);
    expect(document.querySelector(".keys-panel")).toBeNull();
    expect(document.activeElement).toBe(opener);
  });
});
