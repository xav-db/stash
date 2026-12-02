// Renders review stills at the given seconds: node scripts/stills.mjs 7 19.5 33 ...
import { bundle } from "@remotion/bundler";
import { renderStill, selectComposition } from "@remotion/renderer";
import { mkdirSync } from "node:fs";

const times = process.argv.slice(2).map(Number);
mkdirSync("out/stills", { recursive: true });
const serveUrl = await bundle({ entryPoint: new URL("../src/index.ts", import.meta.url).pathname });
const chromiumOptions = { gl: process.env.GL ?? "angle" };
const composition = await selectComposition({ serveUrl, id: "StashLaunch", chromiumOptions });
for (const t of times) {
  const output = `out/stills/t${String(t).padStart(5, "0")}.jpg`;
  await renderStill({ composition, serveUrl, output, frame: Math.round(t * composition.fps), imageFormat: "jpeg", scale: 0.5, chromiumOptions });
  console.log(output);
}
