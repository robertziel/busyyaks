// The project note box's key (card 710): what a keydown in it does under the viewer's send key (the engine's
// lib/sendKey.ts) — "send" submits the note, "none" lets the key type (Enter = a new line). A note already being posted
// is never sent twice.
import { isSendKey, type SendKey } from "../vendor/agents_kanban";

type KeyLike = Parameters<typeof isSendKey>[0];

export function noteKey(e: KeyLike, mode: SendKey, busy: boolean): "send" | "swallow" | "none" {
  if (!isSendKey(e, mode)) return "none";
  return busy ? "swallow" : "send"; // swallow: the send key while posting adds no new line and posts nothing
}
