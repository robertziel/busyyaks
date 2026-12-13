// Sub-boards: the project page's board tab shows a sub-board when the URL carries `?epic=<its slug>`, the whole
// slug `<project>~<card id>[~<card id>…]` (one form, nested or not). The separator is the engine's one allowed character
// (AgentsKanban::HostConfig::SUB_BOARD_SEPARATORS; config/kanban.yml sub_boards.separator).
export const SUB_SEPARATOR = "~";

// The page of a card: its project's board with the card open — a sub-board's card on that sub-board's view.
export function cardPath(slug: string, id: number): string {
  const root = slug.split(SUB_SEPARATOR, 1)[0] ?? slug;
  const project = "/projects/" + root.split("/").map(encodeURIComponent).join("/");
  return `${project}?tab=board${root === slug ? "" : `&epic=${encodeURIComponent(slug)}`}&card=${id}`;
}

export type BoardChoice = { slug: string } | { error: string };

// The board slug the tab loads: the project's own, or the sub-board `epic` names — which must belong to this project (a
// sub-board of another one is refused, never shown under this project's page).
export function boardChoice(project: string, epic: string | null): BoardChoice {
  if (epic === null) return { slug: project };
  const rest = epic.startsWith(project + SUB_SEPARATOR) ? epic.slice(project.length + 1) : "";
  if (rest !== "" && rest.split(SUB_SEPARATOR).every((id) => /^[1-9][0-9]*$/.test(id))) return { slug: epic };
  return { error: `epic=${epic} is no sub-board of ${project}` };
}

// The project page's URL of a sub-board: its slug whole in `epic`.
export const subBoardQuery = (slug: string): string => `?tab=board&epic=${encodeURIComponent(slug)}`;
