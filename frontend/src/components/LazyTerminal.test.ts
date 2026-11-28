// @vitest-environment happy-dom
// LazyTerminal (card 694): the terminal's chunk failing to load shows "terminal did not load — …" (the browser's error
// in the hover) and a Reload page button that reloads the page (a failed import is kept by the browser for the page's
// life); an error inside the loaded terminal is said in its own words, never blamed on the connection.
import { act, createElement } from "react";
import { createRoot } from "react-dom/client";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

async function mount() {
  // vi.resetModules gives this import a fresh i18n module: its locale is set again, as the page's boot does
  (await import("../vendor/agents_kanban/lib/i18n")).setLocale("en");
  const { LiveTerminal } = await import("./LazyTerminal");
  const host = document.createElement("div");
  document.body.appendChild(host);
  const root = createRoot(host);
  act(() => root.render(createElement(LiveTerminal, { session: "s", socket: "default" })));
  for (let i = 0; i < 20 && !host.querySelector('[role="alert"]'); i++)
    await act(async () => {
      await new Promise((r) => setTimeout(r, 5));
    });
  return {
    alert: host.querySelector('[role="alert"]'),
    done: () => {
      act(() => root.unmount());
      host.remove();
    },
  };
}

describe("LazyTerminal", () => {
  beforeEach(() => {
    (globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;
    vi.resetModules();
    vi.spyOn(console, "error").mockImplementation(() => {}); // React logs the caught error
  });
  afterEach(() => {
    vi.doUnmock("./LiveTerminal");
    vi.restoreAllMocks();
  });

  it("a chunk that does not load is said in place, with Reload page", async () => {
    vi.doMock("./LiveTerminal", () => {
      throw new Error("Failed to fetch dynamically imported module: /app/assets/LiveTerminal-x.js");
    });
    const reload = vi.fn();
    vi.spyOn(window, "location", "get").mockReturnValue({ ...window.location, reload });
    const { alert, done } = await mount();
    expect(alert?.textContent).toContain("terminal did not load — the connection dropped or busyyaks was updated");
    expect(alert?.querySelector("span")?.getAttribute("title")).toBeTruthy(); // the browser's own error, on hover
    const button = alert?.querySelector("button");
    expect(button?.textContent).toBe("Reload page");
    act(() => button?.click());
    expect(reload).toHaveBeenCalledTimes(1);
    done();
  });

  it("an error inside the loaded terminal is said in its own words, not as a connection problem", async () => {
    vi.doMock("./LiveTerminal", () => ({
      LiveTerminal: () => {
        throw new Error("the --mono token is not defined");
      },
    }));
    const { alert, done } = await mount();
    expect(alert?.textContent).toContain("terminal failed: the --mono token is not defined");
    expect(alert?.textContent).not.toContain("connection dropped");
    done();
  });
});
