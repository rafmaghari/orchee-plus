// Pi Calm working widget, ANSI palette, and boat adapter.
//
// The harness-neutral boat sprite is a symlink into the Claude Code Calm mod.
// The Pi-only lighthouse and Santa styles share its swell and widget lifecycle.
// `.pi/extensions/fm-calm.ts` owns when the presentation is installed and removed,
// and docs/calm.md owns the user-facing contract.
//
// Continuity: one extension-owned animation instance survives hide/show within the same
// Pi process and Calm extension lifetime. Disposing the widget freezes column,
// direction, water phase, and tick cadence without advancing them for hidden wall
// time. The next working period resumes from that exact logical state. A fresh session
// or new extension lifetime calls reset() and starts at the normal initial position.
// State is never a module-level or process-global singleton.
//
// Verified against Pi 0.81.1 declarations and the Pi 0.82.0 CLI, which expose
// ExtensionUIContext.setWidget() with a component factory, per-widget dispose(), and
// TUI.requestRender(). Pi renders a widget through Component.render(width), so this
// module recomputes its track from that width on every frame instead of caching a
// terminal size that a resize would invalidate. A resize while the boat is hidden is
// applied on the first resumed frame through the same clamp path.
import type { Component, TUI } from "@earendil-works/pi-tui";
import {
  CALM_WORKING_SHIP_TICK_MS,
  CALM_WORKING_SHIP_TICKS_PER_MOVE,
  createCalmWorkingShipSprite,
  type CalmWorkingShipColor,
  type CalmWorkingShipRun,
  type CalmWorkingShipSprite,
} from "./fm-calm-working-ship-sprite.ts";

export { CALM_WORKING_SHIP_TICK_MS, CALM_WORKING_SHIP_TICKS_PER_MOVE };

type CalmWorkingColor = CalmWorkingShipColor | "light" | "tower" | "sleigh" | "reindeer" | "snow" | "mist" | "moon";
// Standard ANSI foreground codes only: no theme lookup or 256/RGB colors.
const ANSI_YELLOW = "\u001b[33m";
const ANSI_WHITE = "\u001b[37m";
const ANSI_FOREGROUND: Record<Exclude<CalmWorkingColor, "plain">, string> = {
  water: "\u001b[34m",
  boat: ANSI_YELLOW,
  light: ANSI_YELLOW,
  tower: ANSI_WHITE,
  sleigh: "\u001b[31m",
  reindeer: ANSI_YELLOW, // ANSI dark yellow is the terminal palette's brown/ochre.
  snow: ANSI_WHITE,
  mist: "\u001b[90m",
  moon: "\u001b[93m",
};
// Restores the default foreground so color never bleeds into padding or later frames.
const RESET = "\u001b[39m";

// The working-row widget slot is deliberately shared with the standalone Pi Calm
// extension, which installs its boat under the same "calm-working-ship" key. Pi
// replaces widgets under one key, so a session that loads both Calms renders a
// single animation. Rename the slot in both implementations together, or dual-install
// sessions duplicate the working row.
export const CALM_WORKING_SHIP_WIDGET_KEY = "calm-working-ship";

export type CalmWorkingAnimation = Pick<CalmWorkingShipSprite, "tick" | "restoreLastRendered" | "reset"> & {
  /** Render one frame within the available terminal width. */
  render(width: number): string[];
};

type CalmWorkingShipAnimation = Omit<CalmWorkingShipSprite, "frame"> & CalmWorkingAnimation;
export type CalmWorkingRun = Omit<CalmWorkingShipRun, "color"> & { readonly color: CalmWorkingColor };

/** Paint standard ANSI colors with a foreground reset after each colored run. */
export function paintCalmWorkingFrame(rows: readonly (readonly CalmWorkingRun[])[]): string[] {
  return rows.map((row) => row.map(({ color, text }) =>
    !text || color === "plain" ? text : `${ANSI_FOREGROUND[color]}${text}${RESET}`,
  ).join(""));
}

export function createCalmWorkingShipAnimation(): CalmWorkingShipAnimation {
  const sprite = createCalmWorkingShipSprite();
  return {
    position: sprite.position,
    direction: sprite.direction,
    waterPhase: sprite.waterPhase,
    restoreLastRendered: sprite.restoreLastRendered,
    reset: sprite.reset,
    clampToWidth: sprite.clampToWidth,
    tick: sprite.tick,
    render(width: number): string[] {
      return paintCalmWorkingFrame(sprite.frame(width));
    },
  };
}

/**
 * Build the temporary Calm working widget bound to one caller-owned animation.
 * Pi disposes the previous component before installing a replacement under the same
 * key and when it clears extension widgets, so the single scheduler driving both
 * cadences cannot outlive the widget or duplicate. Disposing freezes the shared
 * animation in place; the next widget bound to the same animation resumes without
 * applying hidden wall time.
 */
export function createCalmWorkingWidget(
  tui: TUI,
  animation: CalmWorkingAnimation,
): Component & { dispose(): void } {
  let disposed = false;
  const timer = setInterval(() => {
    if (disposed) return;
    animation.tick();
    tui.requestRender();
  }, CALM_WORKING_SHIP_TICK_MS);
  // The animation must never keep Pi's process alive on its own.
  timer.unref?.();

  return {
    render: (width) => (disposed ? [] : animation.render(width)),
    // Every frame is rebuilt from fixed standard ANSI codes, so there is no cache.
    invalidate: () => {},
    dispose: () => {
      if (disposed) return;
      disposed = true;
      clearInterval(timer);
      animation.restoreLastRendered();
    },
  };
}
