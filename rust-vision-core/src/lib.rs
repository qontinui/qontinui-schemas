// SPDX-License-Identifier: MIT
//! `qontinui-vision-core` — image pipeline + output contract.
//!
//! Composable image stages that produce bytes guaranteed to satisfy a declared
//! [`OutputContract`] (e.g. Claude vision: long-edge ≤ 1568, JPEG/WebP, no alpha,
//! no metadata, ≤ 5 MB). The terminal [`Stage::Verify`] stage round-trips the
//! produced bytes back through [`image::load_from_memory`] and asserts the
//! contract — pipelines cannot emit bytes that fail their own contract.
//!
//! Phase 1 of the UI Bridge vision pipeline plan. Standalone crate with no
//! dependency on `qontinui-types` or `qontinui-runner-client`.

#![deny(missing_debug_implementations)]
#![warn(rust_2018_idioms)]

pub mod analyzers;
pub mod assertions;
pub mod cache;
pub mod component_capture;
pub mod contract;
pub mod coverage;
pub mod edge_timing;
pub mod element_clip;
pub mod element_media;
pub mod element_snapshot;
pub mod encode;
pub mod error;
pub mod frame;
pub mod image_hash;
pub mod observation;
pub mod page_health;
pub mod pipeline;
pub mod stage;
pub mod strip;
pub mod timeline;

pub use analyzers::{AnalyzeInput, Analyzer, AnalyzerResult, AnalyzerVerdict, Finding, Severity};
pub use assertions::{
    evaluate as evaluate_assertion, fold_outcomes, fold_results, Assertion, AssertionOutcome,
    AssertionResult, BaselineEntry, ComponentDiffReport, ComponentFinding, ComponentFindingKind,
    EvalContext, FoldedOutcome, OcrBlockRef, OutcomeCounts, TextMatchKind, TextTarget,
    TypographyDimension, Verdict, ViewportComparison, WcagLevel,
};
pub use cache::{sha256_of, CacheHit, CacheStats, VisionCache};
pub use component_capture::{
    CapturePortal, CaptureRect, CaptureRoot, CaptureTarget, CaptureTargetKind, CaptureViewport,
    ClipAncestor, ComponentBaseline, ComponentCapture, ComponentCaptureNode, OverflowAxis,
    COMPONENT_CAPTURE_SCHEMA_VERSION,
};
pub use contract::{AlphaPolicy, ColorSpace, EncodedFormat, MetadataPolicy, OutputContract};
pub use coverage::SnapshotCoverage;
pub use edge_timing::{
    edge_timing, EdgeTiming, EdgeTimingRow, EdgeTimingSample, MetricDistribution,
};
pub use element_clip::{ElementClip, GridClip};
pub use element_media::{
    src_digest_of, ElementMedia, MediaAlt, MediaDecoding, MediaFetchPriority, MediaKind,
    MediaLoadState, MediaLoading, MediaSize, ObjectFit,
};
pub use element_snapshot::{
    display_snapshot_id, intersection, parse_css_colour, region_contains, regions_overlap, Element,
    ElementPaint, ElementRect, ElementSnapshot, Rgb, SnapshotRegistration, VisibilityReason,
};
pub use error::VisionError;
pub use frame::{CaptureBackend, Frame, FrameSource, FrameSourceKind, Region};
pub use image_hash::{hash_bytes, hash_file, ImageHashError, ImageHashes};
pub use observation::{
    CacheProvenance, Observation, ObservationCoverage, ObservationError, ObservationState,
    ObservationStatus, Producer, Provenance, UnknownCode, UnknownInfo, UnmeasuredDimension,
};
pub use page_health::{PageHealthFinding, PageHealthSeverity, PageHealthValue};
pub use pipeline::{multi_run, MultiOutput, Pipeline};
pub use stage::{Annotation, AnnotationStyle, RedactKind, RedactRegion, ResizeStrategy, Stage};
pub use timeline::{
    AnimationEndReason, ChangeTimeline, DetectedAnimation, ExpectedStateOutcome,
    ExpectedStateResult, TimelineEvent, TimelineEventBase, TimelineSource, TimelineSummary,
    LEDGER_SOURCE_KEYS,
};
