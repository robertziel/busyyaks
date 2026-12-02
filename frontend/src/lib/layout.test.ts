// The page layouts' pure functions (card #752): reading the head's <meta name="layout">, the strict match of a page's
// widgets, and each edit Customize mode makes — move, drop onto, hide / add back, width.
import { describe, expect, it } from "vitest";
import {
  dropOnto,
  hiddenSlots,
  moveSlot,
  pageSlots,
  parseLayout,
  placeOf,
  sameSlots,
  setHidden,
  setSize,
  shownSlots,
  TODAY_WIDGETS,
  type Slot,
} from "./layout";

const slot = (id: string, size: Slot["size"] = "full", hidden = false): Slot => ({ id, size, hidden });
const abcd = [slot("a"), slot("b", "half"), slot("c", "half", true), slot("d")];
const ids = (slots: Slot[]) => slots.map((s) => s.id).join("");

describe("parseLayout", () => {
  it("reads {revision, doc, default}", () => {
    const doc = { today: [slot("stats"), slot("week", "half", true)] };
    expect(parseLayout(JSON.stringify({ revision: 4, doc, default: doc }))).toEqual({ revision: 4, doc, default: doc });
  });
  it("throws on anything else: a broken page, never an empty layout", () => {
    for (const bad of [
      "null",
      "{}",
      '{"revision":"4","doc":{},"default":{}}',
      '{"revision":1,"doc":{"today":[{"id":"a","size":"third","hidden":false}]},"default":{}}',
      '{"revision":1,"doc":{"today":[{"id":"a","size":"full"}]},"default":{}}',
      '{"revision":1,"doc":{"today":"stats"},"default":{}}',
      '{"revision":1,"doc":{}}',
    ])
      expect(() => parseLayout(bad), bad).toThrow(/bad layout/);
    expect(() => parseLayout("{")).toThrow();
  });
});

describe("pageSlots", () => {
  const today = TODAY_WIDGETS.map((id) => slot(id));
  it("gives the page's widgets as the layout orders them", () => {
    const doc = { today: [...today].reverse() };
    expect(pageSlots(doc, "today", TODAY_WIDGETS)).toBe(doc.today);
  });
  it("throws naming a widget the layout lacks, one this page does not render, a page not there", () => {
    expect(() => pageSlots({ today: today.slice(1) }, "today", TODAY_WIDGETS)).toThrow(/missing: stats/);
    expect(() => pageSlots({ today: [...today, slot("weather")] }, "today", TODAY_WIDGETS)).toThrow(
      /not a widget \(or twice\): weather/,
    );
    expect(() => pageSlots({ today: [...today, slot("stats")] }, "today", TODAY_WIDGETS)).toThrow(/twice\): stats/);
    expect(() => pageSlots({ today }, "projects", ["list"])).toThrow(/no page projects \(it has: today\)/);
  });
});

describe("the edits", () => {
  it("moveSlot steps among the SHOWN widgets, over a hidden one, and stops at the edges", () => {
    expect(ids(moveSlot(abcd, "a", 1))).toBe("bacd");
    expect(ids(moveSlot(abcd, "b", 1))).toBe("acdb"); // over the hidden c
    expect(ids(moveSlot(abcd, "d", -1))).toBe("adbc");
    expect(moveSlot(abcd, "a", -1)).toBe(abcd);
    expect(moveSlot(abcd, "d", 1)).toBe(abcd);
    expect(moveSlot([slot("a"), slot("b", "full", true)], "a", 1)).toEqual([slot("a"), slot("b", "full", true)]);
    expect(() => moveSlot(abcd, "x", 1)).toThrow(/no widget x in a, b, c, d/);
  });
  it("dropOnto takes the target's place: after it from before, before it from after", () => {
    expect(ids(dropOnto(abcd, "a", "d"))).toBe("bcda");
    expect(ids(dropOnto(abcd, "d", "a"))).toBe("dabc");
    expect(ids(dropOnto(abcd, "b", "a"))).toBe("bacd");
    expect(dropOnto(abcd, "b", "b")).toBe(abcd);
    expect(() => dropOnto(abcd, "a", "x")).toThrow(/no widget x/);
  });
  it("setHidden / setSize change one widget and keep its place; the input is not touched", () => {
    const hidden = setHidden(abcd, "a", true);
    expect(hidden.map((s) => s.hidden)).toEqual([true, false, true, false]);
    expect(ids(shownSlots(hidden))).toBe("bd");
    expect(ids(hiddenSlots(hidden))).toBe("ac");
    expect(ids(setHidden(hidden, "c", false))).toBe("abcd");
    expect(shownSlots(setHidden(hidden, "c", false)).map((s) => s.id)).toEqual(["b", "c", "d"]);
    expect(setSize(abcd, "a", "half")[0]).toEqual(slot("a", "half"));
    expect(abcd[0]).toEqual(slot("a"));
    expect(() => setSize(abcd, "x", "half")).toThrow(/no widget x/);
  });
  it("sameSlots compares order, size and hidden; placeOf counts the shown ones", () => {
    expect(
      sameSlots(
        abcd,
        abcd.map((s) => ({ ...s })),
      ),
    ).toBe(true);
    expect(sameSlots(abcd, moveSlot(abcd, "a", 1))).toBe(false);
    expect(sameSlots(abcd, setSize(abcd, "d", "half"))).toBe(false);
    expect(sameSlots(abcd, setHidden(abcd, "d", true))).toBe(false);
    expect(sameSlots(abcd, abcd.slice(1))).toBe(false);
    expect(placeOf(abcd, "d")).toEqual({ n: 3, total: 3 });
    expect(placeOf(abcd, "a")).toEqual({ n: 1, total: 3 });
  });
  it("reset is the default: saved, it is the same list again", () => {
    const def = TODAY_WIDGETS.map((id) => slot(id));
    const changed = setHidden(moveSlot(def, "stats", 1), "week", true);
    expect(sameSlots(changed, def)).toBe(false);
    expect(sameSlots(def, pageSlots({ today: def }, "today", TODAY_WIDGETS))).toBe(true);
  });
});
