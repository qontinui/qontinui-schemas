/* eslint-disable */
/**
 * This file was automatically generated.
 * DO NOT MODIFY IT BY HAND. Regenerate with
 * `qontinui-runner/src-tauri/scripts/generate_types.sh`.
 */

import type { AssertionMiss } from "./AssertionMiss";
import type { AssertionResult } from "./AssertionResult";
import type { AssertionSeverityCounts } from "./AssertionSeverityCounts";
import type { BridgeFingerprint } from "./BridgeFingerprint";
import type { CandidateMiss } from "./CandidateMiss";
import type { FieldDiff } from "./FieldDiff";
import type { MatchOutcome } from "./MatchOutcome";
import type { MatchedElement } from "./MatchedElement";
import type { MissReason } from "./MissReason";
import type { RecommendedState } from "./RecommendedState";
import type { SpecAssertionVerdict } from "./SpecAssertionVerdict";
import type { SpecCheckConfidence } from "./SpecCheckConfidence";
import type { SpecCheckSummary } from "./SpecCheckSummary";
import type { StateMatchResult } from "./StateMatchResult";
import type { UnknownCode } from "./UnknownCode";

/**
 * Result of evaluating one or more page specs against a bridge snapshot.
 *
 * `result_schema_version` is the FIRST field per §5.15 — read-time
 * forward migration uses it to route legacy JSONB through
 * `result_migration`. Pre-versioned rows (written before v1 shipped)
 * deserialize as `0`.
 */
export interface SpecCheckResult {
  /**
   * App / route / bridge-version fingerprint at snapshot time. §5.8 G3.
   */
  bridgeFingerprint: BridgeFingerprint;
  /**
   * Red/Yellow/Green classification of the overall match rate.
   * Derived from `summary.overall_match_rate` and the app's configured
   * thresholds at evaluation time (see `thresholds_used`).
   */
  classification: "red" | "yellow" | "green";
  /**
   * ISO-8601 UTC. When the spec was hashed and the snapshot indexed.
   */
  evaluatedAt: string;
  /**
   * Page being evaluated.
   */
  pageId: string;
  /**
   * v1 = 1; v2 = 2 adds the `unknown` assertion verdict
   * ([`SpecAssertionVerdict::Unknown`]). Missing on the wire
   * (pre-versioned persisted rows) → 0.
   */
  resultSchemaVersion: number;
  /**
   * Caller-minted snapshot ID. Format: `"scs_" + ULID()`. See §5.8.
   */
  snapshotId: string;
  /**
   * JCS-canonicalized SHA-256 of the raw snapshot payload, as
   * `"sha256-<hex>"`. Available on adapter calls that went through
   * `wrap_snapshot` (HTTP / MCP fresh-fetch path); `None` for in-process
   * evaluator calls (validator, distinctness check, supplied-snapshot
   * path that doesn't precompute it) which either don't have raw bytes
   * to hash or chose to skip the JCS round-trip.
   *
   * Consumers that join spec-check results back to a stored snapshot
   * blob should prefer this over `bridge_fingerprint.snapshot_timestamp`
   * (timestamps collide; content hashes don't).
   */
  snapshotSha256?: string | null;
  /**
   * Hash of the spec IR document at evaluation time. `"sha256-<hex>"`.
   * Absent when the canonical hasher refused the document (a number RFC
   * 8785 cannot carry exactly); never a placeholder digest. Two absent
   * hashes are not equal: a consumer comparing landed against pending IRs
   * must treat `None` as unknown, not as a match.
   */
  specContentHash?: string | null;
  /**
   * IR document `version` field (currently `"1.0"`).
   */
  specVersion: string;
  /**
   * One result per `IrState` in the spec.
   */
  stateResults: StateMatchResult[];
  /**
   * Aggregate summary across all evaluated states.
   */
  summary: SpecCheckSummary;
  thresholdsUsed: ThresholdConfig;
  /**
   * Soft signals — currently used for `Stale` from `SnapshotFetchError`.
   */
  warnings?: string[];
}
/**
 * The threshold configuration that was active at evaluation time.
 * Immutable snapshot for audit purposes — allows historical results
 * to be cross-checked against their contemporaneous thresholds.
 */
export interface ThresholdConfig {
  /**
   * Red threshold (0.0–1.0). Match rate < this → Red.
   */
  redThreshold: number;
  /**
   * Yellow threshold (0.0–1.0). Match rate >= this → Green.
   * Must be > `red_threshold`.
   */
  yellowThreshold: number;
}
