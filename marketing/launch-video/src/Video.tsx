import React from "react";
import { AbsoluteFill, Audio, interpolate, Sequence, staticFile, useCurrentFrame } from "remotion";
import { f } from "./anim";
import { Cover } from "./cover";
import { AnyField, Clipboard, Outro, Secure, Shortcuts, SignIn } from "./demo";
import { Captions, KeyHUD, MenuBar, Wallpaper } from "./ui";

/** Menu bar state for the current section. */
const menuBar = (frame: number) =>
  frame < f(22) ? { app: "Huddle", clock: "Tue 10:24" }
  : frame < f(28.4) ? { app: "Browser", clock: "Tue 10:26" }
  : { app: "Code", clock: "Tue 10:27" };

/** The product shot holds for this long, so the first frame (the thumbnail on X and elsewhere)
 * is the product, then it dissolves straight into the demo. */
export const COVER_SECONDS = 1.2;
/** The story second the cover hands over to: just before the desktop scene fades in. Timings in
 * the story (and the soundtrack) are written from the story's own zero. */
export const STORY_START = 3.4;

const clamp = { extrapolateLeft: "clamp", extrapolateRight: "clamp" } as const;

export const StashLaunch: React.FC = () => {
  const frame = useCurrentFrame();
  const coverOpacity = interpolate(frame, [f(COVER_SECONDS - 0.3), f(COVER_SECONDS + 0.3)], [1, 0], clamp);
  return (
    <AbsoluteFill style={{ background: "black" }}>
      <Sequence from={f(COVER_SECONDS) - f(STORY_START)}>
        <Story />
      </Sequence>
      {/* Aligned with the story; fades in under the cover so it doesn't start abruptly. */}
      <Audio
        src={staticFile("soundtrack.wav")}
        trimBefore={f(STORY_START - COVER_SECONDS)}
        volume={(audioFrame) => interpolate(audioFrame, [0, f(0.4)], [0, 1], clamp)}
      />
      {coverOpacity > 0 && (
        <AbsoluteFill style={{ opacity: coverOpacity }}>
          <Cover />
        </AbsoluteFill>
      )}
    </AbsoluteFill>
  );
};

/** The demo itself; every timing inside is seconds from the start of the story. */
const Story: React.FC = () => {
  const frame = useCurrentFrame();
  return (
    <AbsoluteFill style={{ background: "black" }}>
      <Wallpaper />
      <Clipboard />
      <SignIn />
      <AnyField />
      {frame >= f(3.6) && frame < f(34) && <MenuBar {...menuBar(frame)} />}
      <Secure />
      <Shortcuts />
      <Captions />
      <KeyHUD />
      <Outro />
    </AbsoluteFill>
  );
};
