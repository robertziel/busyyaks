// @vitest-environment happy-dom
// LongError: an error that fits its two lines is the box with no button; one that does not gets "Show all" (the whole
// text is in the DOM either way), which opens it and reads "Show less".
import { act, createElement } from "react";
import { createRoot, type Root } from "react-dom/client";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { LongError } from "./LongError";

let root: Root;
let host: HTMLElement;
let heights: { scroll: number; client: number };
const mount = (text: string) =>
  act(() => root.render(createElement(LongError, { text, all: "Show all", less: "Show less" })));

beforeEach(() => {
  (globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;
  heights = { scroll: 36, client: 36 };
  // no layout engine here: the paragraph's heights are what the test says they are
  vi.spyOn(HTMLElement.prototype, "scrollHeight", "get").mockImplementation(() => heights.scroll);
  vi.spyOn(HTMLElement.prototype, "clientHeight", "get").mockImplementation(() => heights.client);
  host = document.createElement("div");
  document.body.appendChild(host);
  root = createRoot(host);
});
afterEach(() => {
  act(() => root.unmount());
  host.remove();
  vi.restoreAllMocks();
});

describe("LongError", () => {
  it("a text that fits has no button", () => {
    mount("scan failed: one repo");
    expect(host.querySelector("p.err")?.textContent).toBe("scan failed: one repo");
    expect(host.querySelector("button")).toBeNull();
  });
  it("a text that does not fit keeps every word and opens on Show all, closes on Show less", () => {
    heights = { scroll: 207, client: 36 };
    const text = "scan failed: " + "a/very/long/path; ".repeat(40);
    mount(text);
    expect(host.querySelector("p.err")?.textContent).toBe(text);
    const button = host.querySelector("button")!;
    expect(button.textContent).toBe("Show all");
    expect(button.getAttribute("aria-expanded")).toBe("false");
    expect(host.querySelector(".long-err.open")).toBeNull();
    act(() => button.click());
    expect(host.querySelector(".long-err.open")).not.toBeNull();
    expect(host.querySelector("button")?.textContent).toBe("Show less");
    expect(host.querySelector("button")?.getAttribute("aria-expanded")).toBe("true");
    // open, the paragraph is its full height: the button stays (it is how to close)
    heights = { scroll: 207, client: 207 };
    act(() => host.querySelector("button")!.click());
    expect(host.querySelector(".long-err.open")).toBeNull();
  });
});
