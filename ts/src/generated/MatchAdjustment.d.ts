/* eslint-disable */
/**
 * This file was automatically generated.
 * DO NOT MODIFY IT BY HAND. Regenerate with
 * `qontinui-runner/src-tauri/scripts/generate_types.sh`.
 */

import type { CoordinateSystem } from "./CoordinateSystem";
import type { Coordinates } from "./Coordinates";

/**
 * Match adjustment — modify the matched region before acting.
 */
export interface MatchAdjustment {
  absoluteH?: number | null;
  absoluteW?: number | null;
  addH?: number | null;
  addW?: number | null;
  addX?: number | null;
  addY?: number | null;
  /**
   * A distance added to the target position. It cannot have a `system` or a
   * `monitorIndex`: the Python config models refuse one.
   */
  targetOffset?: Coordinates | null;
  targetPosition?: string | null;
}
