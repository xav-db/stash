# Stash launch video

A ~50 s 1920×1200 product demo that opens on a product shot (the thumbnail) built with [Remotion](https://www.remotion.dev): clipboard history, search,
pins, 1Password (password, one-time code, any field), secure-by-default, shortcuts, and the logo card.

```sh
npm install
npm run studio     # live preview / scrubbing
npm run render     # → out/stash-launch.mp4 (also regenerates the soundtrack)
npx remotion still src/index.ts Cover out/cover.png   # the cover on its own
```

- `src/timeline.json` drives the keystrokes (shown on screen and clicked in the audio), captions and sound
  cues; scene timings live in `src/demo.tsx`.
- `scripts/soundtrack.mjs` synthesizes `public/soundtrack.wav` from the timeline. Swap in your own track by
  replacing that file (and dropping the `soundtrack` step from `npm run render`).
- Glass is drawn without `backdrop-filter`: headless Chrome drops the blur on random frames, which flickers.
