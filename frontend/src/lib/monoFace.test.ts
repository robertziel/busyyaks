import { readFileSync } from "node:fs";
import { describe, expect, it, vi } from "vitest";
import { loadMonoFace } from "./monoFace";

const read = (path: string) => readFileSync(new URL(path, import.meta.url), "utf8");

describe("loadMonoFace", () => {
  it("asks for the faces of the mono stack, as the stylesheet names it", () => {
    const load = vi.fn(() => Promise.resolve([]));
    loadMonoFace(' ui-monospace, "Fragment Mono", monospace ', { load });
    expect(load).toHaveBeenCalledExactlyOnceWith('1em ui-monospace, "Fragment Mono", monospace');
  });

  it("reports a face that did not arrive instead of an unhandled rejection", async () => {
    const warn = vi.spyOn(console, "warn").mockImplementation(() => {});
    loadMonoFace("monospace", { load: () => Promise.reject(new Error("404")) });
    await vi.waitFor(() => expect(warn).toHaveBeenCalledWith("mono face not loaded:", expect.any(Error)));
    warn.mockRestore();
  });

  it("with no stack — the stylesheet did not arrive — asks for nothing and says which value is missing", async () => {
    const warn = vi.spyOn(console, "warn").mockImplementation(() => {});
    const load = vi.fn(() => Promise.resolve([]));
    loadMonoFace("  ", { load });
    await vi.waitFor(() => expect(warn).toHaveBeenCalledOnce());
    expect(String(warn.mock.calls[0]![1])).toMatch(/--mono is not set/);
    expect(load).not.toHaveBeenCalled();
    warn.mockRestore();
  });
});

describe("the mono face when the app starts", () => {
  it("is asked for before anything is drawn, by the stack the page's stylesheet sets", () => {
    const main = read("../main.tsx");
    const call = 'loadMonoFace(getComputedStyle(document.documentElement).getPropertyValue("--mono"));';
    expect(main).toContain(call);
    expect(main.indexOf(call)).toBeLessThan(main.indexOf("createRoot(root)"));
  });

  it("the stack holds a face the app ships: that one is what there is to fetch", () => {
    const css = read("../../../public/static/app.css");
    const stack = /--mono: ([^;]+);/.exec(css)![1]!;
    const shipped = [...css.matchAll(/@font-face \{\s*font-family: "([^"]+)";/g)].map((m) => m[1]);
    const families = stack.split(",").map((f) => f.trim().replace(/"/g, ""));
    expect(families.filter((f) => shipped.includes(f))).toEqual(["Fragment Mono"]);
  });
});
