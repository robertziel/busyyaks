// The header's settings cog: closed = only the cog; open = account, the settings links, the skin choice (every skin file)
// (current one checked), Sign out.
import { createElement } from "react";
import { renderToStaticMarkup } from "react-dom/server";
import { MemoryRouter } from "react-router-dom";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { SettingsView } from "./Settings";

const render = (p: Partial<Parameters<typeof SettingsView>[0]> = {}) =>
  renderToStaticMarkup(
    createElement(
      MemoryRouter,
      null,
      createElement(SettingsView, {
        open: false,
        onToggle: () => {},
        email: "op@example.test",
        signOut: "/logout",
        csrf: "tok<1>",
        ...p,
      }),
    ),
  );

describe("SettingsView", () => {
  beforeEach(() => {
    vi.stubGlobal("window", {
      busyyaksSkin: {
        choices: ["light", "dark", "auto", "dusk"],
        label: (c: string) => (c === "dusk" ? "Dusk <1>" : c.charAt(0).toUpperCase() + c.slice(1)),
        get: () => "dark",
        set: () => {},
      },
      busyyaksLang: {
        locales: ["en"],
        get: () => "en",
        error: null,
        storage: true,
        auto: true,
        browser: "en",
        set: () => {},
      },
    });
  });
  afterEach(() => vi.unstubAllGlobals());

  it("closed: the cog, labelled, collapsed; the menu hidden", () => {
    const html = render();
    expect(html).toMatch(/<button[^>]*aria-label="Settings"[^>]*aria-expanded="false"/);
    expect(html).toMatch(/class="settings-menu"[^>]*hidden=""/);
  });

  it("open: account, the skins, an added one's label escaped, with the current one checked, Sign out posting the CSRF token", () => {
    const html = render({ open: true });
    expect(html).toMatch(/aria-expanded="true"/);
    expect(html).not.toMatch(/hidden=""/);
    expect(html).toContain('<div class="settings-who">op@example.test</div>');
    expect(html).toMatch(/<a class="settings-link" href="\/settings"[^>]*>Agents &amp; launchers<\/a>/);
    expect(html).toMatch(/<a class="settings-link" href="\/settings\/daily-report"[^>]*>Daily report<\/a>/);
    expect(html).toMatch(/<a class="settings-link" href="\/settings\/runtime"[^>]*>Runtime<\/a>/);
    expect(html).toMatch(/<a class="settings-link" href="\/settings\/git-hosts"[^>]*>Git hosts<\/a>/);
    expect(html).toMatch(/<a class="settings-link" href="\/settings\/shortcuts"[^>]*>Shortcuts<\/a>/);
    expect(html).toMatch(/<a class="settings-link" href="\/hello"[^>]*>Setup<\/a>/);
    const skins = html.slice(html.indexOf("skin-switch"), html.indexOf("lang-switch"));
    expect(skins.match(/role="radio"/g)).toHaveLength(4);
    // the language row (card 683): every locale by its own name, the current one checked
    expect(html).toMatch(/<span class="settings-label">Language<\/span><div class="seg lang-switch"/);
    expect(html.slice(html.indexOf("lang-switch")).match(/role="radio"/g)).toHaveLength(8); // Auto (the browser's, named) + the 7 languages
    expect(html).toContain(">Auto (English)</button>");
    expect(html).toMatch(/aria-checked="false">Dusk &lt;1&gt;</);
    expect(html).toMatch(/aria-checked="true" class="on">Dark</);
    expect(html).toMatch(/aria-checked="false">Light</);
    expect(html).toContain('<form action="/logout" method="post">'); // React 19 writes a string action first
    expect(html).toContain('value="tok&lt;1&gt;"');
    expect(html).toContain(">Sign out</button>");
  });

  it("no session to end (provider none): no Sign out form", () => {
    const html = render({ open: true, signOut: null, csrf: "" });
    expect(html).not.toContain("<form");
    expect(html).not.toContain("Sign out");
  });

  it("an update notice: a dot on the cog, the label says it, the Updates link carries it (card 536)", () => {
    const none = render({ open: true });
    expect(none).not.toContain("settings-dot");
    expect(none).toMatch(/<a class="settings-link" href="\/settings\/updates"[^>]*>Updates<\/a>/);
    const html = render({ open: true, update: "v1.2.0 available" });
    expect(html).toContain('<i class="settings-dot" aria-hidden="true"></i>');
    expect(html).toMatch(/aria-label="Settings · v1.2.0 available"/);
    expect(html).toContain('Updates<span class="tag settings-update">v1.2.0 available</span>');
  });
});
