// Acknowledge (card #907): the operator marks a card waiting in a gate as seen — POST /api/cards/:id/acknowledge. The
// card keeps its column and stops counting as waiting for them until something new happens. Pure: the button and its
// tests use it.
import { ApiError, apiPost } from "../api";
import type { WaitingCard } from "./waiting";

// the call; → null on success, else the server's own refusal (shown in place, never swallowed)
export async function sendAcknowledge(
  id: number,
  post: (path: string, body: unknown) => Promise<unknown> = apiPost,
): Promise<string | null> {
  try {
    await post(`/api/cards/${id}/acknowledge`, { acknowledged: true });
    return null;
  } catch (e) {
    return e instanceof ApiError ? e.message : String(e);
  }
}

// a "to review" row offers the button when the server says so (card #907: AcknowledgeOffer — a card in a waiting column,
// no question, not escalated by the progress / worker watch: only then does a press take it out of Needs you)
export const canAcknowledge = (c: Pick<WaitingCard, "acknowledgeable">): boolean => c.acknowledgeable === true;
