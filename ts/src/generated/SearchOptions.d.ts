/* eslint-disable */
/**
 * This file was automatically generated.
 * DO NOT MODIFY IT BY HAND. Regenerate with
 * `qontinui-runner/src-tauri/scripts/generate_types.sh`.
 */

import type { CoordinateSystem } from "./CoordinateSystem";
import type { Coordinates } from "./Coordinates";
import type { MatchAdjustment } from "./MatchAdjustment";
import type { MatchMethod } from "./MatchMethod";
import type { PatternOptions } from "./PatternOptions";
import type { PollingConfig } from "./PollingConfig";
import type { Region } from "./Region";
import type { SearchStrategy } from "./SearchStrategy";

/**
 * Search options for target finding.
 */
export interface SearchOptions {
  /**
   * Changes the region and target of every match of an image or text.
   */
  adjustment?: MatchAdjustment | null;
  captureImage?: boolean | null;
  /**
   * The best matches to return at most; 0 is no limit. 0 or more.
   */
  maxMatches?: number | null;
  /**
   * The best matches to click or highlight at most; 0 or less is no limit. Without
   * it only the best one is.
   */
  maxMatchesToActOn?: number | null;
  /**
   * An image or text target that is waited for is not found with fewer matches. 0 or
   * more, and not above a `maxMatches` other than 0.
   */
  minMatches?: number | null;
  pattern?: PatternOptions | null;
  polling?: PollingConfig | null;
  /**
   * Where to search, relative to the monitor that the target is searched on, else
   * in screen coordinates. A region cannot have a `system` or a `monitorIndex`:
   * the Python config models refuse one.
   */
  searchRegions?: Region[] | null;
  searchStrategy?: SearchStrategy | null;
  similarity?: number | null;
  timeout?: number | null;
  /**
   * Take the regions an image is searched in as its matches, without a search.
   */
  useDefinedRegion?: boolean | null;
}
