// @vitest-environment happy-dom
// While a file is being fetched the Export button stays focusable (the menu has just given it the focus back) and
// opens nothing.
import { act, createElement } from "react";
import { createRoot } from "react-dom/client";
import { afterEach, describe, expect, it, vi } from "vitest";
import { NO_FILTERS } from "../../lib/agentUsage";
import { ExportMenu } from "./ExportMenu";

afterEach(() => vi.unstubAllGlobals());

describe("ExportMenu", () => {
  it("keeps the focus on its button while busy, which is aria-disabled and ignores clicks", () => {
    (globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;
    vi.stubGlobal("fetch", () => new Promise(() => undefined));
    const host = document.createElement("div");
    document.body.appendChild(host);
    const root = createRoot(host);
    act(() => root.render(createElement(ExportMenu, { f: NO_FILTERS })));
    const button = host.querySelector<HTMLButtonElement>(".us-export > button")!;
    act(() => button.click());
    act(() => host.querySelector<HTMLButtonElement>(".us-export-panel button")!.click());
    expect([button.getAttribute("aria-disabled"), button.disabled]).toEqual(["true", false]);
    expect(document.activeElement).toBe(button);
    act(() => button.click());
    expect(host.querySelector(".us-export-panel")).toBeNull();
    act(() => root.unmount());
    host.remove();
  });
});

describe("an export answer without a file name", () => {
  it("is an error, not a file saved under a name of the page's own", async () => {
    (globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;
    vi.stubGlobal("fetch", () => Promise.resolve(new Response("a,b")));
    const saved = vi.spyOn(HTMLAnchorElement.prototype, "click").mockImplementation(() => undefined);
    const host = document.createElement("div");
    document.body.appendChild(host);
    const root = createRoot(host);
    act(() => root.render(createElement(ExportMenu, { f: NO_FILTERS })));
    act(() => host.querySelector<HTMLButtonElement>(".us-export > button")!.click());
    await act(async () => {
      host.querySelector<HTMLButtonElement>(".us-export-panel button")!.click();
      await new Promise((done) => setTimeout(done));
    });
    expect(host.querySelector('[role="alert"]')!.textContent).toContain("named no file");
    expect(saved).not.toHaveBeenCalled();
    saved.mockRestore();
    act(() => root.unmount());
    host.remove();
  });
});

describe("a refused export", () => {
  it("is a line of its own after the buttons, not inside the menu's box", async () => {
    (globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;
    vi.stubGlobal("fetch", () => Promise.reject(new Error("too many rows")));
    const host = document.createElement("div");
    document.body.appendChild(host);
    const root = createRoot(host);
    act(() => root.render(createElement(ExportMenu, { f: NO_FILTERS })));
    act(() => host.querySelector<HTMLButtonElement>(".us-export > button")!.click());
    await act(async () => {
      host.querySelector<HTMLButtonElement>(".us-export-panel button")!.click();
      await Promise.resolve();
    });
    const alert = host.querySelector('[role="alert"]')!;
    expect(alert.textContent).toContain("too many rows");
    expect(alert.parentElement).toBe(host);
    act(() => root.unmount());
    host.remove();
  });
});
