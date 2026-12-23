// The mono face, asked for when the app starts. It is a web font wherever the system has none of the stack's first
// (public/static/app.css: --mono — Linux, Android), and a browser fetches a web font when text in it is first
// painted. On a page with no sha and no command on it the face was not there: the agents panel — laid out off
// screen — and the next page with a commit were drawn in the fallback, and again when the face arrived, every
// command a fifth wider (an attach chip 224px → 270px: its line wrapped, the rows under it moved). Asked for at
// start, it is there before either is shown. Where the system's own mono is drawn the face is fetched and never
// used: 18 KB, once (it is cached).
type Faces = { load: (font: string) => Promise<unknown> };

export function loadMonoFace(stack: string, fonts: Faces = document.fonts): void {
  const families = stack.trim();
  // no stack: app.css did not arrive — there is nothing to ask for, and the console says why
  const asked = families
    ? fonts.load(`1em ${families}`)
    : Promise.reject(new Error("--mono is not set (public/static/app.css)"));
  asked.catch((e: unknown) => console.warn("mono face not loaded:", e));
}
