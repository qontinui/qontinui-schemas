/* eslint-disable */
/**
 * This file was automatically generated.
 * DO NOT MODIFY IT BY HAND. Regenerate with
 * `qontinui-runner/src-tauri/scripts/generate_types.sh`.
 */

import type { SkillAllowedPhase } from "./SkillAllowedPhase";
import type { SkillApprovalStatus } from "./SkillApprovalStatus";
import type { SkillAuthor } from "./SkillAuthor";
import type { SkillCategory } from "./SkillCategory";
import type { SkillDefinition } from "./SkillDefinition";
import type { SkillExportContentType } from "./SkillExportContentType";
import type { SkillExportManifest } from "./SkillExportManifest";
import type { SkillParameter } from "./SkillParameter";
import type { SkillParameterDependency } from "./SkillParameterDependency";
import type { SkillParameterOption } from "./SkillParameterOption";
import type { SkillParameterType } from "./SkillParameterType";
import type { SkillRef } from "./SkillRef";
import type { SkillSource } from "./SkillSource";
import type { SkillTemplate } from "./SkillTemplate";

export interface SkillExport {
  manifest: SkillExportManifest;
  skills: SkillDefinition[];
  /**
   * Stored skills the export left out because their stored template does
   * not parse: exporting the served fallback would hand an empty skill on
   * as if it were the stored one.
   */
  withheld?: WithheldSkill[];
}
/**
 * A stored skill an outbound door (export, sync push) left out, with why.
 *
 * Serializes as `{"skill_id": "...", "code": "STORED_SKILL_TEMPLATE_UNPARSEABLE",
 * "error": "<the parse error>", "stored_template": "<the stored column>"}`.
 */
export interface WithheldSkill {
  code: string;
  error: string;
  skill_id: string;
  /**
   * The stored `template` column, verbatim. No other door returns it: a
   * read serves the empty `single_step` fallback and a rewrite is refused,
   * so an export is how the stored text (a retired `playbook` body, say) is
   * recovered before the skill is deleted.
   */
  stored_template: string;
  [k: string]: unknown;
}
