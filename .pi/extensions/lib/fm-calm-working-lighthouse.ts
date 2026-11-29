// Pi-only lighthouse sprite over the same low swell as the Calm boat.
import {
  CALM_WORKING_SHIP_TICKS_PER_MOVE,
  paintCalmWorkingFrame,
  type CalmWorkingAnimation,
} from "./fm-calm-working-ship.ts";
import {
  CALM_WORKING_SHIP_WAVE_BARS,
  createCalmWorkingShipSprite,
} from "./fm-calm-working-ship-sprite.ts";

const LANTERN = "●";
const BASE = "▟█▙";
const LOW_WATER = CALM_WORKING_SHIP_WAVE_BARS[0];
// Foreshorten the beam as it sweeps toward the viewer, then extend it on the
// other side. The far edge is thinner so the eye returns to the fixed lantern.
const LEFT_BEAM = ["", "╶", "╶─", "╶──", "·╌──"];
const RIGHT_BEAM = ["", "╴", "─╴", "──╴", "──╌·"];
const MAX_REACH = LEFT_BEAM.length - 1;
const SWEEP_STEPS = MAX_REACH * 4;
// One beam step per boat-movement interval, down to the same shared water tick.
const SWEEP_TICKS = SWEEP_STEPS * CALM_WORKING_SHIP_TICKS_PER_MOVE;

export function createCalmWorkingLighthouseAnimation(): CalmWorkingAnimation {
  const swell = createCalmWorkingShipSprite();
  let ticks = 0;
  let renderedTicks = 0;
  return {
    tick() {
      swell.tick();
      ticks = (ticks + 1) % SWEEP_TICKS;
    },
    restoreLastRendered() {
      swell.restoreLastRendered();
      ticks = renderedTicks;
    },
    reset() {
      swell.reset();
      ticks = renderedTicks = 0;
    },
    render(width) {
      if (width <= 0) return [];
      const waterRow = swell.frame(width).at(-1) ?? [];
      // Where the hull or narrow sail would have been, continue the low trough.
      // The shared sprite owns swell geometry, cadence, and resize clamping.
      const water = waterRow.map(({ color, text }) =>
        color === "boat" ? LOW_WATER.repeat(text.length) : text,
      ).join("");
      renderedTicks = ticks;

      if (width < BASE.length + 2) {
        const center = Math.floor((width - 1) / 2);
        return paintCalmWorkingFrame([[
          { color: "water", text: water.slice(0, center) },
          { color: "light", text: LANTERN },
          { color: "water", text: water.slice(center + 1) },
        ]]);
      }

      const towerStart = Math.floor((width - BASE.length) / 2);
      const beamStep = Math.floor(ticks / CALM_WORKING_SHIP_TICKS_PER_MOVE);
      const sweep = Math.abs((beamStep + MAX_REACH) % SWEEP_STEPS - 2 * MAX_REACH) - MAX_REACH;
      const reach = Math.min(Math.abs(sweep), towerStart);
      const left = sweep < 0 ? LEFT_BEAM[reach] : "";
      const right = sweep > 0 ? RIGHT_BEAM[reach] : "";

      return paintCalmWorkingFrame([
        [
          { color: "plain", text: " ".repeat(towerStart - left.length) },
          { color: "light", text: left },
          { color: "tower", text: "╭" },
          { color: "light", text: LANTERN },
          { color: "tower", text: "╮" },
          { color: "light", text: right },
        ],
        [
          { color: "water", text: water.slice(0, towerStart) },
          { color: "tower", text: BASE },
          { color: "water", text: water.slice(towerStart + BASE.length) },
        ],
      ]);
    },
  };
}
