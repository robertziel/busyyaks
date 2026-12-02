// The demo's seeds start their workers through the operator's Launch; the product's worker type is started only by the
// lead's kanban_spawn (launchable: false). withWorkers opens the bar to it for the seed's launches and closes it again,
// so the captured Launch bar is the product's. `web` = the caller's signed-in JSON request (method, path, body).
"use strict";

async function setWorkers(web, launchable) {
  const { doc, revision } = await web("GET", "/api/settings/agents");
  const worker = doc.agent_types.find((t) => t.key === "worker");
  if (!worker) throw new Error("seed: Settings → Agents & launchers has no worker type");
  if (launchable) delete worker.launchable;
  else worker.launchable = false;
  await web("POST", "/api/settings/agents", { base: revision.id, doc });
}

module.exports = async function withWorkers(web, run) {
  await setWorkers(web, true);
  try {
    return await run();
  } finally {
    await setWorkers(web, false);
  }
};
