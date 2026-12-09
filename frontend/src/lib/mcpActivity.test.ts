// Settings → MCP activity: the URL ↔ filters, the row display, the error share, the feed merge.
import { describe, expect, it } from "vitest";
import {
  appendOlder,
  cardHref,
  errorCount,
  errorShare,
  errorTail,
  feedKey,
  filtered,
  filtersQuery,
  mergeFeed,
  ms,
  NO_FILTERS,
  num,
  parseFilters,
  sortTools,
  subject,
  summaryKey,
  type Call,
  type Feed,
  type Summary,
  type ToolRow,
} from "./mcpActivity";

const call = (id: number, over: Partial<Call> = {}): Call => ({
  id,
  at: 1_800_000_000,
  scope: "operator",
  actor: null,
  method: "tools/call",
  tool: "whats_new",
  card_id: null,
  project: null,
  outcome: "ok",
  error: null,
  duration_ms: 12,
  ...over,
});
const feed = (ids: number[], next: number | null = null): Feed => ({
  calls: ids.map((i) => call(i)),
  next_before: next,
});
const ids = (f: Feed) => f.calls.map((c) => c.id);

describe("filters ↔ the URL", () => {
  it("an empty query is the default filters", () => {
    expect(parseFilters(new URLSearchParams(""))).toEqual(NO_FILTERS);
    expect(filtered(NO_FILTERS)).toBe(false);
  });
  it("round-trips every filter and the window", () => {
    const f = { scope: "board", outcome: "refused", tool: "kanban_move", card: "823", hours: 168 } as const;
    expect(filtersQuery(f).toString()).toBe("scope=board&outcome=refused&tool=kanban_move&card=823&hours=168");
    expect(parseFilters(filtersQuery(f))).toEqual(f);
    expect(filtered(f)).toBe(true);
  });
  it("leaves the default window out of the URL", () => {
    expect(filtersQuery({ ...NO_FILTERS, tool: "ping" }).toString()).toBe("tool=ping");
  });
  it("drops values the page does not offer (a hand-typed URL)", () => {
    const f = parseFilters(new URLSearchParams("scope=root&outcome=maybe&card=0&hours=5&tool=" + "x".repeat(300)));
    expect(f).toEqual({ ...NO_FILTERS, tool: "x".repeat(100) });
    expect(parseFilters(new URLSearchParams("card=12a")).card).toBe("");
    expect(parseFilters(new URLSearchParams("card=07")).card).toBe("");
  });
});

describe("API keys", () => {
  it("the summary asks for the window", () => expect(summaryKey(24)).toBe("/api/mcp_calls/summary?hours=24"));
  it("the feed carries the filters, the window and a page", () => {
    expect(feedKey(NO_FILTERS)).toBe("/api/mcp_calls?hours=24&limit=50");
    expect(feedKey({ scope: "board", outcome: "", tool: "a b", card: "7", hours: 1 }, 40)).toBe(
      "/api/mcp_calls?scope=board&tool=a+b&card=7&hours=1&limit=50&before=40",
    );
  });
});

describe("figures", () => {
  const s = { by_outcome: { ok: 90, tool_error: 3, refused: 4, rpc_error: 2, started: 1 } } as Summary;
  it("errors are tool_error + rpc_error; refused is its own", () => expect(errorCount(s)).toBe(5));
  it("the share is of the window's calls, one decimal, in the UI locale", () => {
    expect(errorShare(5, 100, "en")).toBe("5%");
    expect(errorShare(1, 3, "en")).toBe("33.3%");
    expect(errorShare(0, 40, "en")).toBe("0%");
    expect(errorShare(1, 3, "pl")).toBe("33,3%");
    expect(errorShare(1, 3, "de")).toBe("33,3\u00a0%");
  });
  it("a share of no calls is unknown, not 0", () => expect(errorShare(0, 0, "en")).toBeNull());
  it("counts are in the UI locale", () => {
    expect(num(12345, "en")).toBe("12,345");
    expect(num(12345, "de")).toBe("12.345");
  });
  it("an unknown duration is a dash, a real 0 is 0", () => {
    expect(ms(null, "en")).toBe("—");
    expect(ms(undefined, "en")).toBe("—");
    expect(ms(0, "en")).toBe("0");
    expect(ms(1500, "en")).toBe("1,500");
  });
  it("an error kind shows its last segment", () => {
    expect(errorTail("Busyyaks::McpServer::ScopeRefused")).toBe("ScopeRefused");
    expect(errorTail("KeyError")).toBe("KeyError");
    expect(errorTail("method_not_found")).toBe("method_not_found");
  });
});

describe("a row", () => {
  it("is about its tool, else its method", () => {
    expect(subject(call(1))).toBe("whats_new");
    expect(subject(call(1, { tool: null, method: "ping" }))).toBe("ping");
  });
  it("links its card on the project's board only when both are known", () => {
    expect(cardHref({ card_id: 823, project: "acme/busyyaks" })).toBe("/projects/acme/busyyaks?tab=board&card=823");
    expect(cardHref({ card_id: 823, project: null })).toBeNull();
    expect(cardHref({ card_id: null, project: "p" })).toBeNull();
    expect(cardHref({ card_id: 1, project: "a b" })).toBe("/projects/a%20b?tab=board&card=1");
  });
});

describe("the per-tool order", () => {
  const rows: ToolRow[] = [
    { tool: "b", calls: 5, errors: 0, p50_ms: 1, p95_ms: 9 },
    { tool: "a", calls: 5, errors: 2, p50_ms: 1, p95_ms: null },
    { tool: "c", calls: 9, errors: 1, p50_ms: 2, p95_ms: 3 },
  ];
  it("sorts by the key, most first, ties by name", () => {
    expect(sortTools(rows, "calls").map((r) => r.tool)).toEqual(["c", "a", "b"]);
    expect(sortTools(rows, "errors").map((r) => r.tool)).toEqual(["a", "c", "b"]);
  });
  it("puts a tool with no timed call last by p95", () => {
    expect(sortTools(rows, "p95_ms").map((r) => r.tool)).toEqual(["b", "c", "a"]);
  });
  it("does not reorder its input", () => {
    sortTools(rows, "calls");
    expect(rows.map((r) => r.tool)).toEqual(["b", "a", "c"]);
  });
});

describe("the feed", () => {
  it("a first read is the feed", () => expect(ids(mergeFeed(null, feed([3, 2, 1])))).toEqual([3, 2, 1]));
  it("a refresh adds the new rows on top and keeps the older pages already read", () => {
    const shown: Feed = { calls: feed([5, 4, 3]).calls.concat(feed([2, 1]).calls), next_before: null };
    const merged = mergeFeed(shown, feed([7, 6, 5, 4], 4));
    expect(ids(merged)).toEqual([7, 6, 5, 4, 3, 2, 1]);
    expect(merged.next_before).toBeNull(); // the end the reader already reached
  });
  it("keeps the cursor of what is shown", () => {
    expect(mergeFeed(feed([5, 4], 4), feed([6, 5], 5)).next_before).toBe(4);
  });
  it("a refresh that does not reach the newest shown row replaces the list: no gap", () => {
    const merged = mergeFeed(feed([5, 4, 3], 3), feed([99, 98], 98));
    expect(ids(merged)).toEqual([99, 98]);
    expect(merged.next_before).toBe(98);
  });
  it("an emptied feed is replaced by the empty answer", () => {
    expect(ids(mergeFeed(feed([2, 1]), feed([])))).toEqual([]);
  });
  it("older rows are appended once", () => {
    const merged = appendOlder(feed([5, 4], 4), feed([4, 3, 2], 2));
    expect(ids(merged)).toEqual([5, 4, 3, 2]);
    expect(merged.next_before).toBe(2);
  });
});
