/* eslint-disable */
/**
 * This file was automatically generated.
 * DO NOT MODIFY IT BY HAND. Regenerate with
 * `qontinui-runner/src-tauri/scripts/generate_types.sh`.
 */

/**
 * Why an intake door (skill import, org sync pull) refused a skill
 * definition. Typed rather than left to serde: without the variant, serde
 * would answer an `unknown variant` that names no reason and no replacement.
 *
 * Serializes as `{"code": "PLAYBOOK_TEMPLATE_RETIRED", "skill": "<slug>"}`.
 */
export type SkillIntakeRefusal = {
  code: "PLAYBOOK_TEMPLATE_RETIRED";
  /**
   * The refused definition's slug, else its name, else `unknown`.
   */
  skill: string;
  [k: string]: unknown;
};

export interface SkillImportResult {
  errors: string[];
  imported: number;
  overwritten: number;
  /**
   * Skills refused before import, each with its typed reason (a template of
   * the retired `playbook` kind). The rest of the request still imports.
   */
  refused: SkillIntakeRefusal[];
  skipped: number;
  warnings?: string[];
}
