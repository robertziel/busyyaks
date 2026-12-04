import { describe, expect, it } from "vitest";
import { emptyDraft, linksRefusal, preview, shellQuote, type TerminalSettingsData } from "./terminalLinks";

const ok = {
  terminal_url: "https://term.example.org/#s={session}&sock={socket}",
  ssh_attach: "ssh -t box tmux a -t {session}",
};

describe("terminal links (card 777)", () => {
  it("starts empty when none is saved and from the saved doc otherwise", () => {
    expect(emptyDraft(undefined)).toEqual({ terminal_url: "", ssh_attach: "" });
    const data = { revision: { id: 1, author: "op", at: 1 }, doc: ok } as TerminalSettingsData;
    expect(emptyDraft(data)).toEqual(ok);
  });

  it("names why Save is off, in order", () => {
    expect(linksRefusal({ ...ok, terminal_url: " " }, null, false)).toMatch(/Terminal/);
    expect(linksRefusal({ ...ok, terminal_url: "javascript:x{session}" }, null, false)).toMatch(/http/);
    expect(linksRefusal({ ...ok, terminal_url: "https://t/" }, null, false)).toMatch(/\{session\}/);
    expect(linksRefusal({ ...ok, ssh_attach: "" }, null, false)).toMatch(/iTerm/);
    expect(linksRefusal({ ...ok, ssh_attach: "ssh box" }, null, false)).toMatch(/\{session\}/);
    expect(linksRefusal(ok, ok, false)).toMatch(/nothing changed/i);
    expect(linksRefusal(ok, null, true)).toMatch(/saving/i);
    expect(linksRefusal(ok, null, false)).toBeNull();
  });

  it("previews what a row shows, substituted as the server does", () => {
    expect(preview(ok, "a b", "s2")).toEqual({
      url: "https://term.example.org/#s=a%20b&sock=s2",
      attach: "ssh -t box tmux a -t a\\ b",
    });
    expect(shellQuote("a; rm")).toBe(String.raw`a\;\ rm`);
    expect(shellQuote("")).toBe("''");
  });
});
