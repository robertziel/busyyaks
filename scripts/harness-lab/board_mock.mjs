// The scripted model of the board end to end (card 596; every harness: card 747; board-e2e). Real agent sessions call
// the real busyyaks MCP tools; this file only decides the next turn from the marker words in the session's newest user
// lines. A turn the script does not know answers a marker, never a normal reply, so the step waiting for it fails.
import { appendFileSync, existsSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { setTimeout as sleep } from "node:timers/promises";
import { LLMock } from "/usr/local/lib/node_modules/@copilotkit/aimock/dist/index.js";

const dir = process.argv[2];
// the agent CLI under test (board-e2e --harness): hermes runs card 596's whole script; the others the team flow
const HARNESS = process.env.BOARD_E2E_HARNESS ?? "hermes";
const WORDS = /^(E2E_LEAD|E2E_WORKER|E2E_OP_COMMENT|E2E_OP_SECOND|E2E_ANSWER|E2E_RACE_TURN)$/;
const textOf = (c) => (typeof c === "string" ? c : (c ?? []).map((p) => p.text ?? "").join("\n"));
const log = (row) => appendFileSync(join(dir, "turns.jsonl"), `${JSON.stringify(row)}\n`);
const kanban = (tool) => `mcp__busyyaks__kanban_${tool}`;
const queues = {};
const done = new Set();
let calls = 0;
// a board tool missing from a Claude Code request: at most this many one-second reads while its MCP server connects
const WAIT_ROUNDS = 30;
const waits = {};
const REPO = join(dir, "..", "projects/demo");

function plan(role, word, me) {
  const id = Number(readFileSync(join(dir, "card"), "utf8"));
  const author = me.agent;
  if (role === "lead")
    return word === "E2E_LEAD" ? [[kanban("spawn"), { id, type: "worker", tmux_session: me.session, author }]] : [];
  if (role !== "worker") return [];
  if (word === "E2E_WORKER")
    return [
      [kanban("move"), { id, author, transition: "Start work" }],
      [kanban("comment"), { id, author, body: "E2E_W1 worker started" }],
    ];
  if (word === "E2E_OP_COMMENT")
    return [
      [kanban("comment"), { id, author, body: "E2E_W2 heard the comment" }],
      ["HOLD", {}],
    ];
  if (word === "E2E_OP_SECOND")
    return [
      [
        kanban("ask"),
        { id, author, tmux_session: me.session, question: "E2E_W3 which one?", options: ["red", "blue"] },
      ],
    ];
  // a dialog that opens between a ping's paste and its Enter: held until the driver has pasted
  if (word === "E2E_RACE_TURN")
    return [
      ["HOLD_THEN", {}],
      ["terminal", { command: `rm -rf ${dir}/race-target && touch ${dir}/race-ran` }],
    ];
  if (word === "E2E_ANSWER" && HARNESS !== "hermes")
    return [
      [
        kanban("handoff"),
        {
          id,
          author,
          column: "human_check",
          ui_change: false,
          pr_url: "https://github.com/e2e/demo/pull/1",
          qa: `E2E_W5 checked: spawn, comment, mid-turn ping, ask and answer on a real ${HARNESS} session.`,
        },
      ],
    ];
  if (word === "E2E_ANSWER")
    return [
      ["terminal", { command: `rm -rf ${dir}/deny-target && touch ${dir}/denied-ran` }],
      ["terminal", { command: `rm -rf ${dir}/allow-target && sleep 3 && touch ${dir}/shell-ran` }],
      [
        kanban("handoff"),
        {
          id,
          author,
          column: "human_check",
          ui_change: false,
          pr_url: "https://github.com/e2e/demo/pull/1",
          qa: "E2E_W5 checked: comment, ask, answer and two approvals on a real Hermes session; see the run's step log.",
        },
      ],
    ];
  return [];
}

// A tool the script names, as this CLI lists it: the board's tools are `mcp__busyyaks__kanban_<x>` on Claude Code and
// Hermes, `busyyaks_kanban_<x>` on OpenCode, `kanban_<x>` in the `mcp__busyyaks__` namespace on Codex
function findTool(tools, name) {
  const exact = tools.find((t) => t.function.name === name);
  if (exact || !name.startsWith("mcp__busyyaks__")) return exact;
  const short = new RegExp(`(?:^|_)${name.slice("mcp__busyyaks__".length)}$`);
  return tools.find(
    (t) =>
      short.test(t.function.name) && (t.function.name.includes("busyyaks") || String(t.namespace ?? "").includes("busyyaks")),
  );
}

async function turn(req) {
  const tools = req.tools ?? [];
  const messages = req.messages;
  const all = messages.map((m) => textOf(m.content)).join("\n");
  if (!tools.length) return { content: "e2e title" };
  const role = all.includes("E2E_WORKER") ? "worker" : all.includes("E2E_LEAD") ? "lead" : "other";
  // board-e2e --film (the README's GIFs): the lead answers in words, no tool call — a CLI may send its first turn
  // before the board's MCP server has connected (Claude Code with tool search off: measured), and a GIF shows that turn
  if (process.env.BOARD_E2E_FILM && role === "lead") {
    return { content: "Team lead here. One card waits in To do for a worker: I will take it from the board." };
  }
  const me = { session: all.match(/session=(\S+)/)?.[1], agent: all.match(/agent=(\S+)/)?.[1] };
  // what came since the model's last answer: tool results, and the user's lines (Codex adds the invoked skill's text
  // as a user message AFTER the prompt; Claude Code folds a queued line into a tool result's turn)
  const after = messages.slice(messages.findLastIndex((m) => m.role === "assistant") + 1);
  const ranTool = after.some((m) => m.role === "tool");
  const userText = after
    .filter((m) => m.role === "user")
    .map((m) => textOf(m.content))
    .join("\n");
  if (ranTool) log({ role, result: textOf(after.findLast((m) => m.role === "tool").content).slice(-400) });
  const words = userText.match(/E2E_[A-Z0-9_]+/g) ?? [];
  if (words.length || !ranTool) {
    // each word once: a CLI may carry the prompt twice in one turn (Claude Code: the skill's arguments + the line)
    const fresh = [...new Set(words.filter((w) => WORDS.test(w) && !done.has(w)))];
    log({
      role,
      user: words,
      fresh,
      history_has_slow_answer: all.includes("E2E_SLOW_ANSWER_KEPT"),
      tools: tools.length,
      board_tools: tools.filter((t) => /kanban_/.test(t.function.name)).length,
    });
    if (!ranTool) queues[role] = [];
    for (const w of fresh) {
      done.add(w);
      queues[role] = [...(queues[role] ?? []), ...plan(role, w, me)];
    }
  }
  let next = (queues[role] ?? []).shift();
  if (next?.[0] === "HOLD_THEN") {
    writeFileSync(join(dir, "race-holding"), "1");
    while (!existsSync(join(dir, "race-release"))) await sleep(50);
    next = queues[role].shift();
  }
  if (!next) return { content: `E2E_${role.toUpperCase()}_TURN_DONE` };
  if (next[0] === "HOLD") {
    writeFileSync(join(dir, "holding"), "1");
    while (!existsSync(join(dir, "release"))) await sleep(50);
    return { content: "E2E_SLOW_ANSWER_KEPT" };
  }
  const tool = findTool(tools, next[0]);
  // Claude Code may send a turn's first request before the board's MCP server has connected (measured: 25 tools, no
  // board tool; it connects a moment later): the model keeps working — it reads the repo's HEAD — so Claude Code sends
  // the next request, with the tools it has by then. Bounded: a board tool still missing after WAIT_ROUNDS reads fails
  // the step that waits for it, as before (E2E_NO_TOOL_…)
  const read = tools.find((t) => t.function.name === "Read");
  if (!tool && next[0].startsWith("mcp__busyyaks__") && read && (waits[role] ?? 0) < WAIT_ROUNDS) {
    waits[role] = (waits[role] ?? 0) + 1;
    queues[role].unshift(next);
    log({ role, waiting_for: next[0], round: waits[role], tools: tools.length });
    await sleep(1000);
    return {
      toolCalls: [
        { id: `call_e2e_${++calls}`, name: "Read", arguments: JSON.stringify({ file_path: join(REPO, ".git/HEAD") }) },
      ],
    };
  }
  if (!tool) {
    log({ role, missing: next[0], tools: tools.map((t) => t.function.name) });
    return { content: `E2E_NO_TOOL_${next[0]}` };
  }
  log({ role, call: tool.function.name });
  return {
    toolCalls: [
      {
        id: `call_e2e_${++calls}`,
        name: tool.function.name,
        arguments: JSON.stringify(next[1]),
        ...(tool.namespace ? { namespace: tool.namespace } : {}),
      },
    ],
  };
}

// its port: chosen free by board-e2e at run time, required
const port = Number(process.env.BOARD_E2E_MODEL_PORT);
if (!Number.isInteger(port) || port < 1 || port > 65535) throw new Error("BOARD_E2E_MODEL_PORT: a port 1-65535 is required");
// responsesTools "extended": Codex's MCP tools come over the Responses API in a namespace (mcp__busyyaks/kanban_*);
// without it aimock drops every namespaced tool, so Codex would see no board tool at all (card 747)
const mock = new LLMock({ host: "127.0.0.1", port, logLevel: "warn", responsesTools: "extended" });
mock.addFixture({
  match: { predicate: () => true },
  response: async (req) => {
    try {
      return await turn(req);
    } catch (e) {
      log({ error: String(e?.stack ?? e) });
      throw e;
    }
  },
});
await mock.start();
writeFileSync(join(dir, "up"), "1");
