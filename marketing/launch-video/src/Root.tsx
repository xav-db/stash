import React from "react";
import { Composition } from "remotion";
import timeline from "./timeline.json";
import { StashLaunch } from "./Video";

export const Root: React.FC = () => (
  <Composition
    id="StashLaunch"
    component={StashLaunch}
    durationInFrames={timeline.durationSeconds * timeline.fps}
    fps={timeline.fps}
    width={1920}
    height={1200}
  />
);
