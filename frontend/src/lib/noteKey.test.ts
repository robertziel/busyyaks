import { describe, expect, it } from "vitest";
import { noteKey } from "./noteKey";

const key = (over: Partial<Parameters<typeof noteKey>[0]> = {}) => ({
  key: "Enter",
  shiftKey: false,
  altKey: false,
  ctrlKey: false,
  metaKey: false,
  ...over,
});

describe("the project note's send key", () => {
  it("enter: Enter sends; Shift+Enter and Alt+Enter type a new line; Ctrl/⌘+Enter sends", () => {
    expect(noteKey(key(), "enter", false)).toBe("send");
    expect(noteKey(key({ shiftKey: true }), "enter", false)).toBe("none");
    expect(noteKey(key({ altKey: true }), "enter", false)).toBe("none");
    expect(noteKey(key({ ctrlKey: true }), "enter", false)).toBe("send");
    expect(noteKey(key({ metaKey: true }), "enter", false)).toBe("send");
  });
  it("mod: Enter types a new line; Ctrl/⌘+Enter sends", () => {
    expect(noteKey(key(), "mod", false)).toBe("none");
    expect(noteKey(key({ ctrlKey: true }), "mod", false)).toBe("send");
  });
  it("while the note is being posted the send key posts nothing and types nothing", () => {
    expect(noteKey(key(), "enter", true)).toBe("swallow");
    expect(noteKey(key({ shiftKey: true }), "enter", true)).toBe("none");
  });
  it("never while an input method composes", () => {
    expect(noteKey(key({ isComposing: true }), "enter", false)).toBe("none");
  });
});
