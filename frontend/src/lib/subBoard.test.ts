import { describe, expect, it } from "vitest";
import { boardChoice, cardPath, subBoardQuery } from "./subBoard";

describe("boardChoice", () => {
  it("is the project's own board without an epic", () => {
    expect(boardChoice("acme/widgets", null)).toEqual({ slug: "acme/widgets" });
  });

  it("takes the sub-board slug of this project, nested or not", () => {
    expect(boardChoice("acme/widgets", "acme/widgets~12")).toEqual({ slug: "acme/widgets~12" });
    expect(boardChoice("acme/widgets", "acme/widgets~12~34")).toEqual({ slug: "acme/widgets~12~34" });
  });

  it("refuses a slug that is not a sub-board of this project, loading nothing", () => {
    for (const epic of [
      "other~12",
      "acme/widgets",
      "acme/widgets~",
      "acme/widgets~0",
      "acme/widgets~8x",
      "acme/widgets~1~",
    ]) {
      expect(boardChoice("acme/widgets", epic), epic).toEqual({
        error: `epic=${epic} is no sub-board of acme/widgets`,
      });
    }
  });
});

describe("subBoardQuery", () => {
  it("keeps the whole slug in epic, encoded", () => {
    expect(subBoardQuery("acme/widgets~12")).toBe("?tab=board&epic=acme%2Fwidgets~12");
  });
});

describe("cardPath", () => {
  it("opens a project's card on its board and a sub-board's card on the sub-board view", () => {
    expect(cardPath("acme/widgets", 7)).toBe("/projects/acme/widgets?tab=board&card=7");
    expect(cardPath("acme/widgets~12", 7)).toBe("/projects/acme/widgets?tab=board&epic=acme%2Fwidgets~12&card=7");
    expect(cardPath("acme/widgets~12~34", 7)).toBe("/projects/acme/widgets?tab=board&epic=acme%2Fwidgets~12~34&card=7");
  });
});
