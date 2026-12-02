# Stash launch video

A ~60 s 1920×1200 launch video built with [Remotion](https://www.remotion.dev): the "Heist" story, told
through Stash's clipboard history, pins and 1Password, ending on the logo card.

```sh
npm install
npm run studio     # live preview / scrubbing
npm run render     # → out/stash-launch.mp4 (also regenerates the soundtrack)
```

- `src/timeline.json` drives everything: scene timings, keystrokes (shown on screen and clicked in the
  audio), captions and stingers.
- `scripts/soundtrack.mjs` synthesizes `public/soundtrack.wav` from the timeline. Swap in your own track by
  replacing that file (and dropping the `soundtrack` step from `npm run render`).
- `--gl=angle` is required so the glass panels' backdrop blur renders.
