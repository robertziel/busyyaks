import { setLocale } from "./vendor/agents_kanban";

// the page sets the operator's language at boot (lib/lang.ts); the tests read English
setLocale("en");
