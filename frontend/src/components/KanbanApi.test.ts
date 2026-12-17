// @vitest-environment happy-dom
// The host's adapter of the engine's KanbanApi: what each call puts on the wire. The Approve button's
// `when_green` must reach POST /api/cards/:id/approve (an adapter that dropped it left the operator with the 422 for a
// running CI), and the move / comment bodies carry it too.
import { afterEach, describe, expect, it, vi } from "vitest";
import { busyyaksKanbanApi } from "./Board";

function sent() {
  document.head.innerHTML = '<meta name="csrf-token" content="tok">';
  const fetchMock = vi.fn(() => Promise.resolve(new Response(JSON.stringify({}), { status: 200 })));
  vi.stubGlobal("fetch", fetchMock);
  const body = () => {
    const calls = fetchMock.mock.calls as unknown as [string, RequestInit][];
    const [url, init] = calls[calls.length - 1]!;
    return { url, body: JSON.parse(init.body as string) as unknown };
  };
  return body;
}

describe("busyyaksKanbanApi", () => {
  afterEach(() => vi.unstubAllGlobals());

  it("approve sends when_green only when set, and force only when set", async () => {
    const last = sent();
    await busyyaksKanbanApi().approve(12, true, false, true);
    expect(last()).toEqual({ url: "/api/cards/12/approve", body: { approved: true, when_green: true } });
    await busyyaksKanbanApi().approve(12, true);
    expect(last().body).toEqual({ approved: true });
    await busyyaksKanbanApi().approve(12, true, true);
    expect(last().body).toEqual({ approved: true, force: true });
    await busyyaksKanbanApi().approve(12, false);
    expect(last().body).toEqual({ approved: false });
  });

  it("move and comment carry when_green through", async () => {
    const last = sent();
    await busyyaksKanbanApi().move(12, { transition: "Approve", column: "merged", when_green: true });
    expect(last()).toEqual({
      url: "/api/cards/12/move",
      body: { transition: "Approve", column: "merged", when_green: true },
    });
    await busyyaksKanbanApi().comment(12, "go", { transition: "Approve", column: "merged", when_green: true });
    expect(last().body).toEqual({ body: "go", transition: "Approve", column: "merged", when_green: true });
  });
});
