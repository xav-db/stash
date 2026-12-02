import React from "react";
import { Composition, Still } from "remotion";
import { Cover } from "./cover";
import timeline from "./timeline.json";
import { COVER_SECONDS, STORY_START, StashLaunch } from "./Video";

export const Root: React.FC = () => (
  <>
    <Composition
      id="StashLaunch"
      component={StashLaunch}
      durationInFrames={Math.round((COVER_SECONDS + timeline.durationSeconds - STORY_START) * timeline.fps)}
      fps={timeline.fps}
      width={1920}
      height={1200}
    />
    <Still id="Cover" component={Cover} width={1920} height={1200} />
  </>
);
