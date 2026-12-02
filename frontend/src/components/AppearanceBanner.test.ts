// @vitest-environment happy-dom
// The banner for a saved Appearance no skin can show (card #752): each of skin.js's problems in the page's words — the
// shown skin's and any other skin's stale entry — with a link to Appearance; nothing when the appearance is whole;
// live — a save that fixes it clears it, one that breaks it shows it.
import { act, createElement } from "react";
import { createRoot, type Root } from "react-dom/client";
import { MemoryRouter } from "react-router-dom";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import type { Problem } from "../lib/appearance";
import { AppearanceBanner } from "./AppearanceBanner";

let root: Root;
let host: HTMLElement;
let problems: Problem[];
const mount = () => act(() => root.render(createElement(MemoryRouter, null, createElement(AppearanceBanner))));
const skinEvent = (next: Problem[]) =>
  act(() => {
    document.dispatchEvent(new CustomEvent("busyyaks:skin", { detail: { problems: next } }));
  });

beforeEach(() => {
  (globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;
  problems = [];
  vi.stubGlobal("busyyaksSkin", { problems: () => problems, label: (c: string) => c });
  host = document.createElement("div");
  document.body.appendChild(host);
  root = createRoot(host);
});
afterEach(() => {
  act(() => root.unmount());
  host.remove();
  vi.unstubAllGlobals();
});

describe("AppearanceBanner", () => {
  it("says what is gone in words and links to Appearance", () => {
    problems = [{ kind: "skin", skin: "dusk" }];
    mount();
    const alert = host.querySelector('[role="alert"]');
    expect(alert?.textContent).toContain("Skin “dusk” is gone — showing Dark.");
    expect(host.querySelector("a")?.getAttribute("href")).toBe("/settings/appearance");
  });

  it("is nothing when the appearance is whole", () => {
    mount();
    expect(host.innerHTML).toBe("");
  });

  it("says every stale entry, a skin not shown too, and follows each applied appearance", () => {
    mount();
    skinEvent([
      { kind: "wallpaperSkin", skin: "ocean", file: "2-dusk.png" },
      { kind: "wallpaper", skin: "night", file: "gone.png" },
      { kind: "font", name: "comic" },
    ]);
    expect(host.querySelector('[role="alert"] span')?.textContent).toBe(
      "A wallpaper (2-dusk.png) is saved for skin “ocean”, which is gone. Wallpaper gone.png of “night” is gone. " +
        "Font “comic” is unknown — showing the skin's.",
    );
    skinEvent([]);
    expect(host.innerHTML).toBe("");
  });
});
