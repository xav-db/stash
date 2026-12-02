import React from "react";
import { AbsoluteFill, Audio, staticFile, useCurrentFrame } from "remotion";
import { f } from "./anim";
import { AnyField, Clipboard, Intro, Outro, Secure, Shortcuts, SignIn } from "./demo";
import { Captions, KeyHUD, MenuBar, Wallpaper } from "./ui";

/** Menu bar state for the current section. */
const menuBar = (frame: number) =>
  frame < f(22) ? { app: "Huddle", clock: "Tue 10:24" }
  : frame < f(28.4) ? { app: "Browser", clock: "Tue 10:26" }
  : { app: "Code", clock: "Tue 10:27" };

export const StashLaunch: React.FC = () => {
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
      <Intro />
      <Outro />
      <Audio src={staticFile("soundtrack.wav")} />
    </AbsoluteFill>
  );
};
