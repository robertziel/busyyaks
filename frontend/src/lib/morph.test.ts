// @vitest-environment happy-dom
// lib/morph (card #776): Customize's on / off runs inside a view transition when the browser has them and motion is
// welcome; under prefers-reduced-motion, or without view transitions, the change is made at once — never left out.
import { afterEach, describe, expect, it, vi } from "vitest";
import { morph, morphing } from "./morph";

const motion = (reduce: boolean) =>
  vi
    .spyOn(window, "matchMedia")
    .mockImplementation((q: string) => ({ matches: reduce && q.includes("reduce"), media: q }) as MediaQueryList);

afterEach(() => {
  delete (document as { startViewTransition?: unknown }).startViewTransition;
  vi.restoreAllMocks();
});

describe("morph", () => {
  it("runs the change inside a view transition", () => {
    motion(false);
    const steps: string[] = [];
    (document as { startViewTransition?: unknown }).startViewTransition = (update: () => void) => {
      steps.push("snapshot");
      update();
      steps.push("animate");
      return { updateCallbackDone: Promise.resolve() };
    };
    morph(() => steps.push("change"));
    expect(steps).toEqual(["snapshot", "change", "animate"]);
  });

  it("makes the change at once under prefers-reduced-motion", () => {
    motion(true);
    const start = vi.fn();
    (document as { startViewTransition?: unknown }).startViewTransition = start;
    const change = vi.fn();
    morph(change);
    expect(change).toHaveBeenCalledOnce();
    expect(start).not.toHaveBeenCalled();
  });

  it("makes the change at once in a browser without view transitions", () => {
    motion(false);
    const change = vi.fn();
    morph(change);
    expect(change).toHaveBeenCalledOnce();
  });

  it("is morphing until the browser has run the change, a frame later (a second click meanwhile is ignored)", async () => {
    motion(false);
    let run: () => void = () => undefined;
    (document as { startViewTransition?: unknown }).startViewTransition = (update: () => void) => {
      const updateCallbackDone = new Promise<void>((done) => {
        run = () => {
          update();
          done();
        };
      });
      return { updateCallbackDone };
    };
    const change = vi.fn();
    morph(change);
    expect(change).not.toHaveBeenCalled();
    expect(morphing()).toBe(true);
    run();
    await Promise.resolve();
    await Promise.resolve();
    expect(change).toHaveBeenCalledOnce();
    expect(morphing()).toBe(false);
  });
});
