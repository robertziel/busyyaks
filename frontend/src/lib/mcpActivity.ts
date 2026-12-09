// Settings → MCP activity (card 823): the MCP call log (GET /api/mcp_calls) and its window in figures (GET
// /api/mcp_calls/summary) as what the page shows. Pure: the filters ↔ the URL query, a row → its display, the error
// share, the feed merge. Nothing is guessed: a value the server did not send is null and shows as "—", never 0.

export const OUTCOMES = ["ok", "tool_error", "refused", "rpc_error", "started"] as const;
export const SCOPES = ["operator", "board", "report"] as const;
export type Outcome = (typeof OUTCOMES)[number];
export type Scope = (typeof SCOPES)[number];

// the window switch: 1 h · 24 h · 7 d (the server takes 1..720 hours)
export const WINDOWS = [1, 24, 168] as const;
export const DEFAULT_HOURS = 24;
export const REFRESH_MS = 15_000;
// the feed's page size: the API's default, asked for explicitly so the page and the server never drift apart silently
export const PAGE = 50;

export type Call = {
  id: number;
  at: number;
  scope: Scope;
  actor: string | null;
  method: string;
  tool: string | null;
  card_id: number | null;
  project: string | null;
  outcome: Outcome;
  error: string | null;
  duration_ms: number | null;
};
export type Feed = { calls: Call[]; next_before: number | null };

export type ToolRow = { tool: string; calls: number; errors: number; p50_ms: number | null; p95_ms: number | null };
export type Summary = {
  hours: number;
  since: number;
  retention_days: number;
  total: number;
  by_outcome: Record<Outcome, number>;
  by_scope: Record<Scope, number>;
  p50_ms: number | null;
  p95_ms: number | null;
  slowest_ms: number | null;
  tools: ToolRow[];
};

export type Filters = { scope: Scope | ""; outcome: Outcome | ""; tool: string; card: string; hours: number };
export const NO_FILTERS: Filters = { scope: "", outcome: "", tool: "", card: "", hours: DEFAULT_HOURS };

const oneOf = <T extends string>(list: readonly T[], v: string | null): T | "" => list.find((x) => x === v) ?? "";
// a <select>'s value as a filter: one of the page's own, else none
export const asScope = (v: string): Scope | "" => oneOf(SCOPES, v);
export const asOutcome = (v: string): Outcome | "" => oneOf(OUTCOMES, v);

// the page's filters from its URL query; a value that is not one of the page's own is dropped (the URL is typed by hand)
export function parseFilters(search: URLSearchParams): Filters {
  const card = search.get("card") ?? "";
  const hours = Number(search.get("hours"));
  return {
    scope: oneOf(SCOPES, search.get("scope")),
    outcome: oneOf(OUTCOMES, search.get("outcome")),
    tool: (search.get("tool") ?? "").slice(0, 100),
    card: /^[1-9]\d{0,9}$/.test(card) ? card : "",
    hours: WINDOWS.some((w) => w === hours) ? hours : DEFAULT_HOURS,
  };
}

// the URL query of the filters: only what differs from the default, so an unfiltered page has a clean URL
export function filtersQuery(f: Filters): URLSearchParams {
  const q = new URLSearchParams();
  if (f.scope) q.set("scope", f.scope);
  if (f.outcome) q.set("outcome", f.outcome);
  if (f.tool) q.set("tool", f.tool);
  if (f.card) q.set("card", f.card);
  if (f.hours !== DEFAULT_HOURS) q.set("hours", String(f.hours));
  return q;
}

export const filtered = (f: Filters) => !!(f.scope || f.outcome || f.tool || f.card);

export const summaryKey = (hours: number) => `/api/mcp_calls/summary?hours=${hours}`;

// the feed's API key: the filters and the window (the feed and the figures are of the same hours), a page, optionally
// the rows below an id
export function feedKey(f: Filters, before?: number): string {
  const q = new URLSearchParams();
  if (f.scope) q.set("scope", f.scope);
  if (f.outcome) q.set("outcome", f.outcome);
  if (f.tool) q.set("tool", f.tool);
  if (f.card) q.set("card", f.card);
  q.set("hours", String(f.hours));
  q.set("limit", String(PAGE));
  if (before !== undefined) q.set("before", String(before));
  return `/api/mcp_calls?${q.toString()}`;
}

// errors = a tool that failed + a request the server could not answer as a call (refused is its own figure)
export const errorCount = (s: Summary): number => s.by_outcome.tool_error + s.by_outcome.rpc_error;

// A number in the UI locale (3 400 · 3,400 · 3.400)
export const num = (n: number, loc: string): string => new Intl.NumberFormat(loc).format(n);

// the share of the window's calls in the UI locale ("3.4%", "3,4 %"); null when there are none (a share of nothing is
// unknown, not 0)
export function errorShare(errors: number, total: number, loc: string): string | null {
  if (total <= 0) return null;
  return new Intl.NumberFormat(loc, { style: "percent", maximumFractionDigits: 1 }).format(errors / total);
}

// a duration in ms in the UI locale; unknown (null) is a dash, a real 0 is 0
export const ms = (v: number | null | undefined, loc: string): string => (v == null ? "—" : num(v, loc));

// an error kind is a class name (Busyyaks::McpServer::ScopeRefused) or a fixed word: the table shows its last segment,
// the full name stays in the cell's title
export const errorTail = (e: string): string => e.split("::").at(-1) ?? e;

// what a row is about: the tool of a tools/call, else the method
export const subject = (c: Call): string => c.tool ?? c.method;

// where a card's number leads: its board, the card dialog open — only when the log holds the project too
export function cardHref(c: Pick<Call, "card_id" | "project">): string | null {
  if (c.card_id == null || !c.project) return null;
  const slug = c.project.split("/").map(encodeURIComponent).join("/");
  return `/projects/${slug}?tab=board&card=${c.card_id}`;
}

export type SortKey = "calls" | "errors" | "p95_ms";
// most first; a tool with no p95 (no timed call) last; ties by tool name, so the order is stable
export function sortTools(tools: ToolRow[], key: SortKey): ToolRow[] {
  const v = (r: ToolRow) => r[key] ?? -1;
  return [...tools].sort((a, b) => v(b) - v(a) || a.tool.localeCompare(b.tool));
}

// A refresh brings the newest page. Rows already shown stay (older pages the reader asked for included); a refresh
// whose page does not reach back to the newest row on screen would leave a gap, so it replaces the list.
export function mergeFeed(current: Feed | null, fresh: Feed): Feed {
  if (!current || current.calls.length === 0) return fresh;
  const newest = current.calls[0]!.id;
  const oldestFresh = fresh.calls.at(-1)?.id;
  if (oldestFresh === undefined || oldestFresh > newest) return fresh;
  const seen = new Set(fresh.calls.map((c) => c.id));
  const calls = [...fresh.calls, ...current.calls.filter((c) => !seen.has(c.id))];
  return { calls, next_before: current.next_before };
}

// older rows appended below the shown ones
export function appendOlder(current: Feed, older: Feed): Feed {
  const seen = new Set(current.calls.map((c) => c.id));
  return { calls: [...current.calls, ...older.calls.filter((c) => !seen.has(c.id))], next_before: older.next_before };
}
