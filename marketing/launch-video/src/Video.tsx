import React from "react";
import { AbsoluteFill, Audio, staticFile, useCurrentFrame } from "remotion";
import { f } from "./anim";
import { Fridge, Investigation, Monday, OnePassword, Outro, Payoff } from "./scenes";
import { Captions, KeyHUD, MenuBar, TimeCard, Wallpaper } from "./ui";

/** Menu bar state for the current moment of the story. */
const menuBar = (frame: number) =>
  frame < f(15) ? { app: "Huddle", clock: "Mon 11:42" }
  : frame < f(30) ? { app: "Calendar", clock: "Tue 11:52" }
  : frame < f(41) ? { app: "Browser", clock: "Wed 12:03" }
  : frame < f(49) ? { app: "Browser", clock: "Wed 12:04" }
  : { app: "Huddle", clock: "Wed 12:31" };

export const StashLaunch: React.FC = () => {
  const frame = useCurrentFrame();
  return (
    <AbsoluteFill style={{ background: "black" }}>
      <Wallpaper />
      <Monday />
      <Investigation />
      <OnePassword />
      <Payoff />
      {frame >= f(3) && frame < f(55) && <MenuBar {...menuBar(frame)} />}
      <Captions />
      <KeyHUD />
      <TimeCard from={0} to={3.2} day="MONDAY" time="11:42 AM" />
      <TimeCard from={14} to={15.6} day="TUESDAY" time="11:52 AM" />
      <TimeCard from={29} to={30.6} day="WEDNESDAY" time="12:03 PM" />
      <TimeCard from={44} to={45.1} day="WEDNESDAY" time="12:04 PM" red />
      <Fridge />
      <Outro />
      <Audio src={staticFile("soundtrack.wav")} />
    </AbsoluteFill>
  );
};
