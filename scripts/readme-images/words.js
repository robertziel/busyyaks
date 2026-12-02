// Every word a page shows, for the private-term check (check_terms, stage.sh): the rendered text, the open dialogs' (top
// layer), and what form fields show — their values and placeholders (innerText has neither). Run in the page by capture.js
// and film.js.
"use strict";

module.exports = () =>
  [
    document.body.innerText,
    ...[...document.querySelectorAll("dialog[open]")].map((d) => d.innerText),
    ...[...document.querySelectorAll("input, textarea, select")].flatMap((f) => [f.value, f.placeholder ?? ""]),
  ].join("\n");
