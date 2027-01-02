/* eslint-disable */
/**
 * This file was automatically generated.
 * DO NOT MODIFY IT BY HAND. Regenerate with
 * `qontinui-runner/src-tauri/scripts/generate_types.sh`.
 */

import type { SkillRef } from "./SkillRef";

export type SkillTemplate =
  | {
      kind: "single_step";
      step: {
        [k: string]: unknown;
      };
    }
  | {
      kind: "multi_step";
      steps: {
        [k: string]: unknown;
      }[];
    }
  | {
      kind: "composition";
      skill_refs: SkillRef[];
    };
