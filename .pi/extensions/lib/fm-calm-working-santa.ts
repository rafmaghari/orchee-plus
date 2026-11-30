// Pi-only Santa sprite. The boat sprite supplies the track and wave phase;
// this adapter replaces the hull with a team and the water bars with clouds.
import {
  paintCalmWorkingFrame,
  type CalmWorkingAnimation,
  type CalmWorkingRun,
} from "./fm-calm-working-ship.ts";
import {
  CALM_WORKING_SHIP_HULL,
  CALM_WORKING_SHIP_WAVE_BARS,
  createCalmWorkingShipSprite,
  type CalmWorkingShipRun,
} from "./fm-calm-working-ship-sprite.ts";

const RIGHT_TEAM = [
  { color: "sleigh", text: "◢" },
  { color: "snow", text: "●" },
  { color: "sleigh", text: "▙╮" },
  { color: "mist", text: "╌╌" },
  { color: "reindeer", text: "▰╱╤" },
] as const;
const LEFT_TEAM = [
  { color: "reindeer", text: "╤╲▰" },
  { color: "mist", text: "╌╌" },
  { color: "sleigh", text: "╭▟" },
  { color: "snow", text: "●" },
  { color: "sleigh", text: "◣" },
] as const;
const TEAM_WIDTH = RIGHT_TEAM.reduce((width, { text }) => width + text.length, 0);
const MOON_MARGIN = 2; // A column for the moon plus clearance from the antlers.
const MIN_FULL_WIDTH = TEAM_WIDTH + MOON_MARGIN;
const MOON = { color: "moon", text: "☾" } as const;
const STAR = { color: "mist", text: "·" } as const;
const SPACE = { color: "plain", text: " " } as const;
const CLOUDS = ["⣀", "⣤", "⣶", "⣾"].map((text, level): CalmWorkingRun => ({
  color: level === 0 ? "mist" : "snow",
  text,
}));
const LOW_CLOUD = CLOUDS[0];
const CLOUD_BY_BAR = new Map<string, CalmWorkingRun>(
  CALM_WORKING_SHIP_WAVE_BARS.map((bar, level) => [bar, CLOUDS[level]]),
);

function cloudRow(row: readonly CalmWorkingShipRun[]): CalmWorkingRun[] {
  return row.flatMap(({ text }) => Array.from(text, (bar) => CLOUD_BY_BAR.get(bar) ?? LOW_CLOUD));
}

export function createCalmWorkingSantaAnimation(): CalmWorkingAnimation {
  const swell = createCalmWorkingShipSprite();
  return {
    tick: swell.tick,
    restoreLastRendered: swell.restoreLastRendered,
    reset: swell.reset,
    render(width) {
      if (width <= 0) return [];
      if (width < MIN_FULL_WIDTH) {
        const clouds = cloudRow(swell.frame(width).at(-1) ?? []);
        const sleigh: CalmWorkingRun[] = width === 1
          ? [{ color: "sleigh", text: "▰" }]
          : [{ color: "sleigh", text: "◢" }, { color: "snow", text: "●" }];
        if (width >= 3) sleigh.push({ color: "sleigh", text: "╮" });
        clouds.splice(Math.floor((width - sleigh.length) / 2), sleigh.length, ...sleigh);
        if (width >= 5) clouds[width - 1] = MOON;
        return paintCalmWorkingFrame([clouds]);
      }

      // Trade the five-cell hull for the wider team and leave the moon unobstructed.
      // The effective width keeps the shared reverse/clamp logic valid at both edges.
      const trackWidth = width - MIN_FULL_WIDTH + CALM_WORKING_SHIP_HULL.length;
      const clouds = cloudRow(swell.frame(trackWidth).at(-1) ?? []);
      const edgeCloud = clouds.at(-1) ?? LOW_CLOUD;
      const column = swell.position();
      const headingRight = swell.direction() > 0;
      const team = headingRight ? RIGHT_TEAM : LEFT_TEAM;
      const sky: CalmWorkingRun[] = Array(width).fill(SPACE);
      for (const third of width >= 40 ? [1, 2] : width >= 24 ? [1] : []) {
        const starColumn = Math.floor(width * third / 3);
        if (starColumn < column - 1 || starColumn > column + TEAM_WIDTH) sky[starColumn] = STAR;
      }
      sky[width - 1] = MOON;
      sky.splice(column, TEAM_WIDTH, ...team);

      // The curved runner lifts by one Braille dot at the crest of a slow bob,
      // without moving the scene into a third terminal row.
      const crest = Math.floor(column / 3) % 2 === 1;
      const runner = { color: "sleigh", text: crest ? "⠑⠤⠤⠊" : "⠢⣀⣀⠔" } as const;
      const forelegs = { color: "reindeer", text: headingRight ? "⠌" : "⠡" } as const;
      const underTeam = headingRight
        ? [runner, LOW_CLOUD, LOW_CLOUD, forelegs, LOW_CLOUD, LOW_CLOUD]
        : [LOW_CLOUD, LOW_CLOUD, forelegs, LOW_CLOUD, LOW_CLOUD, runner];
      clouds.splice(column, CALM_WORKING_SHIP_HULL.length, ...underTeam);
      clouds.push(edgeCloud, edgeCloud);
      return paintCalmWorkingFrame([sky, clouds]);
    },
  };
}
