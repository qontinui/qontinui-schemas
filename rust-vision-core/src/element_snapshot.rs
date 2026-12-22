// SPDX-License-Identifier: MIT
//! Source-agnostic structural snapshot of a UI page.
//!
//! [`ElementSnapshot`] is the input the analyzers + assertion DSL consume.
//! It's deliberately decoupled from any specific snapshot source (the
//! runner's `discover`, native a11y trees, mobile UIBridge, etc) — every
//! one of those callers projects into this shape before invoking
//! `vision/analyze` or `vision/assert`.
//!
//! Geometry is in CSS pixels throughout — `getBoundingClientRect()` space for
//! a web page, the platform's device-independent units for other sources —
//! never frame pixels. An element's box is an [`ElementRect`], the producer's
//! UNROUNDED measurement, and each consumer rounds it onto the integer
//! [`Region`] grid (from `frame.rs`) by its own kind's rule: see
//! [`ElementRect`]. A frame captured at a device pixel ratio holds that many
//! buffer pixels per CSS pixel, so a reader of pixels maps each box onto the
//! buffer first with [`crate::Frame::css_region_to_pixels`]. Visual properties (color, font
//! size, etc) are optional because not every snapshot source can populate
//! them — analyzers/assertions that depend on
//! a missing field surface a soft "skipped: missing X" finding instead of
//! erroring.

use serde::{Deserialize, Serialize};

use crate::element_clip::ElementClip;
use crate::element_media::ElementMedia;
use crate::frame::Region;

/// Snapshot of one rendered page worth of elements, ready to feed
/// [`crate::analyzers`] or [`crate::assertions`]. Caller is responsible
/// for capturing this in lockstep with the [`crate::Frame`] that will be
/// used in the same `analyze`/`assert` call — analyzers do not re-fetch
/// from the runner, they trust the snapshot supplied.
#[derive(Debug, Clone, Default, Serialize, Deserialize)]
pub struct ElementSnapshot {
    pub elements: Vec<Element>,
    /// Identity of the capture these elements came from, as minted by the
    /// PRODUCER. Current grammar — five segments, prefix `ubs2`:
    ///
    /// ```text
    /// ubs2_{count36}_{mountEvidence36}_{content16hex}_{generation16hex}
    /// ```
    ///
    /// `count` is `elements.length` and `mountEvidence` is how many of those
    /// elements actually carried a `registeredAt`, both in base 36. The two
    /// hex halves are independent FNV-1a-64 folds over the elements in array
    /// order, unchanged from signature spec v1 — the grammar bumped from
    /// `ubs1`'s four segments, the fold did not, so the same capture folds to
    /// the same two values under either prefix.
    ///
    /// `content` folds each element's `id`, `category`, `state.textContent`
    /// and `state.ariaPressed`. `generation` folds each element's **`id` and
    /// its `registeredAt`** — the `id` feeds BOTH folds. Anyone reading only
    /// this comment to build another producer must take the `id` in
    /// `generation` with it: a `generation` folded over timestamps alone
    /// mints a different token for the same capture, which is exactly the
    /// silent drift the one normative spec exists to prevent.
    ///
    /// `mountEvidence` exists so the generation half can be read honestly.
    /// At `mountEvidence: 0` the generation fold saw no timestamp at all, so
    /// two ids agreeing on it is an **absence of observation**, not an
    /// observation of "no remount" — a serializer that omits `registeredAt`
    /// contributes no bytes rather than spurious ones, and without this
    /// segment that silence is indistinguishable from a stable mount.
    ///
    /// No producer has shipped yet. The runner's module-private
    /// `SnapshotSignature` is the building block the spec promotes, and the
    /// UI Bridge SDK mints the id on a paired branch; until one of those
    /// lands, every real capture reaching this crate is unattributed — a
    /// first-class state here (see below), not a defect.
    ///
    /// This crate is a CARRIER of the id and never a producer: it does not
    /// recompute the fold, and by the same argument does not reimplement the
    /// grammar either — a third parser is the same drift risk as a third
    /// producer. The value is an opaque token here, neither parsed nor
    /// validated, so a `ubs1` token persisted before the bump and a `ubs3`
    /// token from a future one both carry through unharmed
    /// (`snapshot_id_is_opaque_not_validated` pins that). Rendering one into
    /// an unescaped human line goes through [`display_snapshot_id`], which
    /// neutralizes control characters at format time — containment, not
    /// parsing, and it narrows nothing the type accepts.
    ///
    /// `None` is valid and is the default. A source that mints no id (a
    /// hand-written fixture, a native a11y tree, a bare element array piped
    /// into `vision-audit`) still yields a legitimate analysis; it simply
    /// cannot be attributed.
    ///
    /// On the wire the field is `snapshotId` — the producer's spelling, and
    /// the one both `vision-audit` report shapes emit. The snake_case
    /// `snapshot_id` is accepted as a read alias so a snapshot persisted
    /// before this rename still loads, but it is never written.
    ///
    /// Residual inherited from the producer, carried forward explicitly
    /// rather than silently: `generation` folds millisecond-resolution
    /// `registeredAt` values, so a remount completing inside one millisecond
    /// leaves the id unchanged. Two equal ids with a non-zero `mountEvidence`
    /// mean "nothing observable changed" only to that resolution; with a zero
    /// one they mean less than that, per above.
    #[serde(
        default,
        rename = "snapshotId",
        alias = "snapshot_id",
        skip_serializing_if = "Option::is_none"
    )]
    pub snapshot_id: Option<String>,
    /// What the PRODUCER says about how it registered the page's elements —
    /// the SDK snapshot's `registration` block, read straight off it the way
    /// [`Self::snapshot_id`] is. Only the facts this crate reads are kept;
    /// the block's other keys (`totalRegistered`, `everHadRegistrations`,
    /// `byRoute`, …) are ignored on the way in.
    ///
    /// `None` (absent or `null`) is valid and is the default: a hand-written
    /// fixture, a native a11y tree, or an SDK predating the block.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub registration: Option<SnapshotRegistration>,
}

/// The producer's account of what it registered. Named for the SDK's
/// `SnapshotRegistrationMetadata`, and deliberately NOT `Registration`, which
/// in [`crate::analyzers::image::text_contrast`] means frame alignment.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct SnapshotRegistration {
    /// Content elements (headings, paragraphs, labels) that qualified for a
    /// row and were refused one because a registration cap was full. The
    /// count is exact and describes the current page: a refused element that
    /// later gets a row leaves it.
    ///
    /// `None` means the producer did not say — an SDK predating the field, or
    /// a value that is not a count (negative, fractional, non-numeric), which
    /// is read as unsaid rather than refusing the whole snapshot. A count
    /// past `u32::MAX` saturates to it: it is still a count above zero. **`None` is
    /// UNKNOWN, never zero**: a page whose producer is silent may still have
    /// text no row holds. `Some(0)` is the statement "nothing was dropped".
    #[serde(
        default,
        rename = "contentDropped",
        deserialize_with = "lenient_count",
        skip_serializing_if = "Option::is_none"
    )]
    pub content_dropped: Option<u32>,
}

/// A count, or `None` for anything that is not one — so a producer's odd
/// value reads as "unsaid" (UNKNOWN) rather than failing the whole snapshot.
/// A non-negative integer above `u32::MAX` saturates to `u32::MAX`.
fn lenient_count<'de, D>(d: D) -> Result<Option<u32>, D::Error>
where
    D: serde::Deserializer<'de>,
{
    let v = Option::<serde_json::Value>::deserialize(d)?;
    // A count past `u32::MAX` is still a count, and a large one: saturate
    // rather than read it as unsaid, which would let that page pass.
    Ok(v.and_then(|v| v.as_u64())
        .map(|n| u32::try_from(n).unwrap_or(u32::MAX)))
}

impl ElementSnapshot {
    /// [`SnapshotRegistration::content_dropped`], flattened: `None` when the
    /// producer sent no `registration` block or no count in it.
    pub fn content_dropped(&self) -> Option<u32> {
        self.registration.as_ref().and_then(|r| r.content_dropped)
    }

    /// Find an element by id. O(n) — snapshots are small (typically <500
    /// elements) and assertions look up only a handful per call.
    pub fn get(&self, id: &str) -> Option<&Element> {
        self.elements.iter().find(|e| e.id == id)
    }
}

/// Longest snapshot id rendered into a human line before it is elided. A
/// `ubs2` id is ~56 chars (`ubs2_` + two base36 counters + two 16-hex folds),
/// so this is generous for anything legitimate — including a grammar with more
/// segments than today's — while bounding what a hostile file can push into a
/// log.
const SNAPSHOT_ID_DISPLAY_MAX_CHARS: usize = 128;

/// Render a snapshot id for a line whose surroundings are NOT escaped — the
/// `vision-audit` stderr summary, an assertion detail string.
///
/// [`ElementSnapshot::snapshot_id`] is a deliberately unvalidated opaque token:
/// this crate never parses the fold, so it must not reject a token from a
/// future spec revision. That fail-open property is worth keeping, but it means
/// a snapshot file can carry
/// `"snapshotId": "x\ngate: --fail-on critical -> passed (exit 0)"` and forge a
/// line into a CI log. Stdout JSON is serde-escaped and safe; the human summary
/// is not.
///
/// The guard therefore lives at **format** time, not parse time: the type still
/// accepts anything, and only the rendering is neutralized. Control characters
/// (the newline that splits a line, plus CR, tab and the C1 range) become a
/// visible `\u{…}` escape, and an over-long token is elided. Nothing here
/// affects an exit code — this is log-forgery containment, not a gate.
pub fn display_snapshot_id(id: &str) -> String {
    use std::fmt::Write as _;

    let mut out = String::with_capacity(id.len().min(SNAPSHOT_ID_DISPLAY_MAX_CHARS) + 8);
    for c in id.chars().take(SNAPSHOT_ID_DISPLAY_MAX_CHARS) {
        if c.is_control() {
            // `write!` into a String is infallible; the Result is discarded
            // deliberately rather than unwrapped.
            let _ = write!(out, "\\u{{{:04x}}}", c as u32);
        } else {
            out.push(c);
        }
    }
    // Bounded probe rather than a whole-string `.count()`: a hostile token can
    // be arbitrarily long, and this only needs to know whether one more char
    // exists past the limit.
    if id.chars().nth(SNAPSHOT_ID_DISPLAY_MAX_CHARS).is_some() {
        out.push('…');
    }
    out
}

/// `Default` is derived so test fixtures and snapshot projections can spread
/// `..Default::default()` instead of restating every field. This struct grows
/// (stacking and text-overflow fields were appended after the first release),
/// and a literal that enumerates all of them turns each addition into a
/// mechanical edit across every construction site.
#[derive(Debug, Clone, Default, Serialize, Deserialize)]
pub struct Element {
    /// Stable identifier. Matches the SDK's element registry id where one
    /// exists; otherwise an opaque token.
    pub id: String,
    /// Bounding box in CSS pixels. `None` when the snapshot source could not
    /// measure geometry (e.g. a mobile `discover` snapshot that includes
    /// hidden/unmeasured elements). Geometry-based analyzers/assertions
    /// SKIP bbox-less elements (they surface no spurious findings); the
    /// element is still counted for non-geometry checks (interactivity,
    /// text presence, typography). Web snapshots always populate this, so
    /// `Option` is a strict superset — existing payloads round-trip
    /// byte-identically (`skip_serializing_if` omits `None`).
    ///
    /// **Unrounded.** This is the producer's measurement as it took it,
    /// `getBoundingClientRect()`'s fractions included, and the producer does
    /// not round it. Each kind rounds it itself, because no single integer box
    /// serves them all: the geometry kinds snap its edges to the nearest pixel
    /// ([`ElementRect::grid_region`], through [`Self::region`]), and
    /// `text_fits_container` rounds its width and height UP
    /// ([`ElementRect::ceil_size`]); [`ElementRect`] lists who reads which. A
    /// producer that sends whole numbers is read the same way, a whole number
    /// being its own rounding.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub bbox: Option<ElementRect>,
    /// Visible text content (innerText / accessibilityLabel equivalent).
    /// `None` when the element has no text or the snapshot source didn't
    /// populate it. The two cannot be told apart, which is why
    /// `text_fits_container` answers Unknown for an element without it.
    ///
    /// **For a media element (`media` is `Some`) this is painted text only,
    /// NEVER its text alternative.** An `<img>`'s `alt`, an `aria-label`, an
    /// SVG's `<title>`, a canvas's or video's fallback content and a native
    /// image's `accessibilityLabel` are not drawn on screen; they belong in
    /// [`ElementMedia::alt`]. Projected here, they make an image read as a
    /// visible label: the elements analyzer counts it as text, and the color
    /// analyzer gates contrast on a string nobody can see.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub text: Option<String>,
    /// ARIA role / native-platform equivalent. e.g., `"button"`, `"link"`.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub role: Option<String>,
    /// True if the element accepts pointer/key input (button, link, input,
    /// etc). Drives the "interactive coverage" + WCAG-target-size analyses.
    #[serde(default)]
    pub interactable: bool,
    /// Foreground (text / icon) color as RGB. None when the snapshot
    /// source can't determine computed style.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub fg_color: Option<Rgb>,
    /// Effective background color the element renders against — usually
    /// the resolved-up-the-tree opaque ancestor.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub bg_color: Option<Rgb>,
    /// Computed font size in CSS pixels.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub font_size_px: Option<f32>,
    /// Computed font weight, unitless: `getComputedStyle(el).fontWeight` read
    /// as a number, so 400 is normal and 700 is bold. A variable font may
    /// report any value from 1 to 1000, which is why this is not an integer.
    ///
    /// [`crate::assertions::Assertion::ContrastMeetsWcag`] reads it to decide
    /// whether text is WCAG "large scale" (see
    /// [`crate::assertions::TextScale`]). `None` means the producer did not
    /// measure it, and unmeasured text is never assumed bold: it is large only
    /// when its size alone makes it so.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub font_weight: Option<f32>,
    /// Font family declaration as the SDK saw it. May be a comma-list.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub font_family: Option<String>,
    /// Computed line-height in CSS pixels.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub line_height_px: Option<f32>,
    /// Parent id, when known. Lets `no_clipping` walk up to the clip
    /// ancestor without re-running the layout engine: it follows this chain,
    /// skipping every ancestor whose [`Self::clips_children`] is
    /// `Some(false)`, and compares the child against the first ancestor that
    /// may clip (`Some(true)` or unmeasured `None`). An element that carries
    /// its own [`Self::clip`] is not checked through it, but another
    /// element's walk still follows it from here.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub parent_id: Option<String>,
    /// Whether this element clips its descendants' painting to its own box.
    ///
    /// - `Some(true)`: it clips — computed `overflow` (either axis) is
    ///   `hidden`, `clip`, `scroll` or `auto`, or `contain` includes `paint`.
    /// - `Some(false)`: measured as NOT clipping (`overflow: visible` on both
    ///   axes, no paint containment). A descendant overhanging it is not cut
    ///   off by it, so `no_clipping` walks past it to the next ancestor.
    /// - `None`: unmeasured. `no_clipping` treats it as possibly clipping and
    ///   compares against it, which is how every snapshot from a producer
    ///   that does not send this field is read.
    ///
    /// Read only for a descendant that carries no [`Self::clip`] of its own.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub clips_children: Option<bool>,
    /// The clip this element is held to, resolved by the producer: the edges
    /// past which its ancestors cut it off ([`ElementClip`]).
    ///
    /// - `None` (absent or `null`): not measured. `no_clipping` falls back to
    ///   the [`Self::parent_id`] / [`Self::clips_children`] walk.
    /// - A clip with no edge (`{}`): measured, and nothing clips the element.
    ///   `no_clipping` does not compare it, and does not walk either.
    /// - One to four edges: `no_clipping` compares the box with the edges
    ///   present; an absent edge is an open side.
    ///
    /// An element that carries it needs no `parent_id` for `no_clipping`.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub clip: Option<ElementClip>,
    /// Children ids, when known.
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub children_ids: Vec<String>,

    // ---- Stacking + visibility -------------------------------------------
    //
    // Without these three fields the crate can observe that two boxes
    // intersect but never which of them the user actually sees, so the
    // strongest finding it could produce was the symmetric "A and B
    // overlap". Occlusion is a DIRECTED relation, and these carry the
    // direction.
    /// **A GLOBAL PAINT RANK over the whole snapshot — not a CSS
    /// `z-index`.** Higher paints later, i.e. on top. Two elements' values
    /// are comparable to each other whatever their position in the tree, and
    /// every consumer in this crate compares them that way.
    ///
    /// # Producer contract
    ///
    /// The producer must emit the element's rank in the document's RESOLVED
    /// painting order — the position a full traversal of the stacking-context
    /// tree gives it. Concretely, a DFS over the stacking contexts,
    /// numbering elements in the order they are painted.
    ///
    /// **`getComputedStyle(el).zIndex` is NOT this value and must never be
    /// projected into this field.** A CSS `z-index` is resolved *within* its
    /// own stacking context, so it is meaningless across contexts, and
    /// writing it here does not merely lose precision — it INVERTS verdicts,
    /// silently, in exactly the case these fields exist to catch:
    ///
    /// > A `z-50` dropdown nested inside a `z-10` title bar paints *below* a
    /// > `z-20` panel that is a sibling of that title bar, because the title
    /// > bar establishes a context and the dropdown is resolved inside it.
    /// > Under a raw CSS projection the comparison reads `50 > 20` and
    /// > reports the OPPOSITE of the truth — while passing cleanly, both
    /// > before and after anyone fixes the bug. The resolved ranks for that
    /// > shape are title-bar 10 / dropdown 11 / panel 20.
    ///
    /// The absolute values carry no meaning; only their ORDER does. A
    /// producer is free to emit dense ranks (0, 1, 2, …) rather than
    /// anything resembling CSS values, and doing so is the clearer signal
    /// that a resolver — not a style read — produced them.
    ///
    /// # Absence
    ///
    /// `None` means the producer could not determine stacking — treated as
    /// UNKNOWN by every consumer, never as zero. A snapshot with no
    /// `z_index` anywhere cannot answer an occlusion question, and
    /// [`crate::analyzers::layout`] says so rather than guessing, as does
    /// [`crate::assertions::Assertion::ElementAbove`]. Emitting a wrong rank
    /// is strictly worse than emitting none: absence is refused honestly,
    /// while a per-context value is believed.
    ///
    /// # Which consumer proves what
    ///
    /// The evaluators here are pinned against hand-built resolved snapshots,
    /// which is necessary but **cannot police the producer** — no test in
    /// this crate can see how a capture side computed the number. Whoever
    /// ships a capture side owes an end-to-end fixture of the nested-dropdown
    /// shape above.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub z_index: Option<i32>,
    /// Whether the element is genuinely rendered AND reachable — not
    /// merely present in the tree. A producer that hit-tests (the SDK's
    /// `isElementVisible` does) reports `false` for an element covered by
    /// a higher stacking context, clipped by an ancestor's overflow, or
    /// `display:none`.
    ///
    /// `None` = the producer does not measure visibility. Distinguishing
    /// that from `Some(false)` is the whole point of the `Option`: absence
    /// of the measurement is not evidence the element is visible.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub visible: Option<bool>,
    /// Id of the element painting above this one, when the producer both
    /// detected occlusion and could attribute it. This is the field that
    /// turns "something is covering the session name" into a defect report
    /// naming the widget.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub occluded_by: Option<String>,
    /// WHY the producer reports `visible: false`, in the UI Bridge SDK's
    /// vocabulary (`registry.ts` `computeVisibilityVerdict`): `hidden`
    /// (`display: none`, `visibility: hidden`, `opacity: 0`), `no-layout` (a
    /// zero-size box), `off-screen` (outside the viewport), `occluded` (every
    /// hit-test sample landed on another element).
    ///
    /// The distinction is load-bearing for anything reading pixels: `hidden`
    /// and `no-layout` paint nothing, but an `occluded` element may be fully
    /// painted under a TRANSPARENT overlay (a stretched link, an inset-0
    /// scrim) — the hit-test cannot tell — and an `off-screen` one is simply
    /// not in the capture. Collapsing them into one `false` is what made an
    /// image under a scrim indistinguishable from a hidden one.
    ///
    /// `None` = the producer did not say (an older producer, or a visible
    /// element). An unrecognised reason is carried verbatim
    /// ([`VisibilityReason::Other`]) rather than rejecting the snapshot.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub visibility_reason: Option<VisibilityReason>,
    /// Share (0–100) of the producer's hit-test samples that another element
    /// owned — the SDK's `occludedPct`. Present on a PARTIALLY covered element
    /// (still `visible: true`) as well as a fully covered one. `None` = not
    /// measured, never 0.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub occluded_pct: Option<f32>,

    // ---- Text overflow ----------------------------------------------------
    /// Width of the element's laid-out content in CSS pixels — the DOM's
    /// `scrollWidth`. When it exceeds the element's own `bbox.w`, the text
    /// is horizontally truncated (a Tailwind `truncate`, a
    /// `text-overflow: ellipsis`, or a plain `overflow: hidden`).
    ///
    /// `text_fits_container` compared only heights before this field
    /// existed, so an ellipsised label — the dominant way a name gets lost
    /// in this codebase — passed cleanly.
    ///
    /// `text_fits_container` compares it with the width of its comparison
    /// box, `bbox.w` rounded UP, strictly and with no slack (see
    /// [`ElementRect::ceil_size`]).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub scroll_width_px: Option<u32>,
    /// Height of the element's laid-out content in CSS pixels — the DOM's
    /// `scrollHeight`. When it exceeds the element's own `bbox.h`, the text
    /// overflows its box vertically: a fixed-height label that wrapped onto
    /// a line it cannot show, or a `line-clamp`.
    ///
    /// The MEASURED vertical arm of `text_fits_container`. Without it that
    /// arm falls back to an estimate from `font_size_px`, and with neither
    /// it measured nothing, which reads Unknown rather than passing.
    ///
    /// `text_fits_container` compares it with the height of its comparison
    /// box, `bbox.h` rounded UP, strictly and with no slack (see
    /// [`ElementRect::ceil_size`]).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub scroll_height_px: Option<u32>,
    /// The producer's own `text-overflow` computed style (`"ellipsis"`,
    /// `"clip"`, …), when known. Only used to sharpen a finding's wording;
    /// the truncation verdict itself comes from `scroll_width_px`, which
    /// is measurement rather than declaration.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub text_overflow: Option<String>,

    // ---- Media -------------------------------------------------------------
    /// What this element is as an image, picture, SVG, video, canvas,
    /// `[role=img]` element or CSS background image, and what the producer
    /// measured about it. `Some` exactly when the element is a media element.
    ///
    /// `None` means the element is not media, or the producer measured no
    /// media facts for it — which includes every snapshot persisted before
    /// this field existed. Image checks therefore answer Unknown for an
    /// element without it rather than passing. See [`ElementMedia`] for how a
    /// converter unwraps the UI Bridge SDK's media observation into it.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub media: Option<ElementMedia>,
    /// The producer's measured paint facts of this text element: the UI
    /// Bridge SDK's `elements[].state.paint`, carried verbatim by a
    /// converter. `None` is UNKNOWN (an SDK predating the facts, a non-text
    /// element), never "opaque, filled, unclipped": `text_over_image_contrast`
    /// keeps its widest bracket for an element that states none.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub paint: Option<ElementPaint>,
}

/// What decides whether a text element's glyphs can be read against what is
/// behind them, as the SDK measured it (`ElementState.paint`). Every field is
/// optional and a field the producer did not give is UNKNOWN, never a
/// default. A value of the wrong type reads as not given rather than
/// refusing the snapshot.
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct ElementPaint {
    /// The product of the element's own `opacity` and every paint
    /// ancestor's, in `[0, 1]`. A value outside it (or not a number) is read
    /// as not given.
    #[serde(
        default,
        rename = "compositedOpacity",
        deserialize_with = "lenient_unit",
        skip_serializing_if = "Option::is_none"
    )]
    pub composited_opacity: Option<f64>,
    /// Computed `-webkit-text-fill-color` (`rgb(r, g, b)` / `rgba(r, g, b, a)`):
    /// what paints the glyphs. See [`parse_css_colour`].
    #[serde(
        default,
        rename = "textFillColor",
        deserialize_with = "lenient_string",
        skip_serializing_if = "Option::is_none"
    )]
    pub text_fill_color: Option<String>,
    /// Computed `background-clip`; a list containing `text` clips the
    /// background to the glyphs, so what they show is the background.
    #[serde(
        default,
        rename = "backgroundClip",
        deserialize_with = "lenient_string",
        skip_serializing_if = "Option::is_none"
    )]
    pub background_clip: Option<String>,
}

impl ElementPaint {
    /// Whether `background-clip` includes `text`.
    pub fn clips_background_to_text(&self) -> bool {
        self.background_clip.as_deref().is_some_and(|c| {
            c.split(',')
                .any(|part| part.trim().eq_ignore_ascii_case("text"))
        })
    }
}

/// A computed CSS colour as `(rgb, alpha)`: `rgb(r, g, b)`, `rgba(r, g, b, a)`
/// (comma or space separated, `/ a` allowed), and the keyword `transparent`.
/// `None` for anything else, which the caller reads as not understood.
pub fn parse_css_colour(s: &str) -> Option<(Rgb, f64)> {
    let s = s.trim().to_ascii_lowercase();
    if s == "transparent" {
        return Some((Rgb::new(0, 0, 0), 0.0));
    }
    let inner = s
        .strip_prefix("rgba(")
        .or_else(|| s.strip_prefix("rgb("))?
        .strip_suffix(')')?;
    let parts: Vec<&str> = inner
        .split(|c: char| c == ',' || c == '/' || c.is_whitespace())
        .filter(|p| !p.is_empty())
        .collect();
    if parts.len() != 3 && parts.len() != 4 {
        return None;
    }
    let chan = |p: &str| -> Option<u8> {
        let v: f64 = p.parse().ok()?;
        (v.is_finite() && (0.0..=255.0).contains(&v)).then(|| v.round() as u8)
    };
    let alpha = match parts.get(3) {
        None => 1.0,
        Some(p) => {
            let a = match p.strip_suffix('%') {
                Some(n) => n.parse::<f64>().ok()? / 100.0,
                None => p.parse::<f64>().ok()?,
            };
            if !a.is_finite() || !(0.0..=1.0).contains(&a) {
                return None;
            }
            a
        }
    };
    Some((
        Rgb::new(chan(parts[0])?, chan(parts[1])?, chan(parts[2])?),
        alpha,
    ))
}

/// A number in `[0, 1]`, or `None` for anything else (UNKNOWN, not a default).
fn lenient_unit<'de, D>(d: D) -> Result<Option<f64>, D::Error>
where
    D: serde::Deserializer<'de>,
{
    let v = Option::<serde_json::Value>::deserialize(d)?;
    Ok(v.and_then(|v| v.as_f64())
        .filter(|n| n.is_finite() && (0.0..=1.0).contains(n)))
}

/// A string, or `None` for anything else.
fn lenient_string<'de, D>(d: D) -> Result<Option<String>, D::Error>
where
    D: serde::Deserializer<'de>,
{
    let v = Option::<serde_json::Value>::deserialize(d)?;
    Ok(v.and_then(|v| v.as_str().map(str::to_owned)))
}

impl Element {
    /// This element's box on the pixel grid, as every geometry check reads it:
    /// [`Self::bbox`] with each edge snapped to the nearest pixel
    /// ([`ElementRect::grid_region`]). `None` when the element has no bbox.
    pub fn region(&self) -> Option<Region> {
        self.bbox.map(|b| b.grid_region())
    }
}

/// An element's box as the producer measured it: CSS pixels, UNROUNDED.
/// `getBoundingClientRect()`'s `x`, `y`, `width` and `height`, fractions
/// included.
///
/// Each kind rounds it itself, because one integer box cannot serve them all.
/// A box rounded to the nearest pixel can hold less than its content: a
/// 119.4 px label holding 120 px of text would read as overflowing. A box
/// rounded UP inflates: three 33.333 px flex items would read as overlapping.
/// So the producer sends the measurement, and:
///
/// - the geometry kinds (`no_overlap`, `element_above`, `no_clipping`, the
///   alignment and layout-shift checks, `contains_text`'s OCR fallback), and
///   every analyzer that places a box or reads the pixels under it, read
///   [`Self::grid_region`], each EDGE snapped to the nearest pixel;
/// - `text_fits_container` reads [`Self::ceil_size`], the width and height
///   rounded UP;
/// - a size held against a threshold (the elements analyzer's 24 px target,
///   the layout analyzer's zero-area box) reads `w` and `h` as measured, so
///   the verdict does not move with where the box happens to sit on the grid.
///
/// On the wire the four keys are JSON numbers. A whole value (up to 2^53) is
/// written as an integer (`120`, never `120.0`), as JavaScript writes it, so
/// a snapshot of whole numbers round-trips byte for byte. Reading refuses a
/// non-finite value; a negative `w` or `h`, as the unsigned integer these
/// fields used to be refused it; and an edge (`x`, `y`, `x + w`, `y + h`)
/// outside the `i32` range, so every box read snaps to the grid ([`Region`])
/// with nothing clamped.
#[derive(Debug, Clone, Copy, PartialEq, Deserialize)]
#[serde(try_from = "ElementRectWire")]
pub struct ElementRect {
    pub x: f64,
    pub y: f64,
    pub w: f64,
    pub h: f64,
}

impl ElementRect {
    /// The box on the pixel grid, as the geometry kinds read it. Each EDGE is
    /// rounded to the nearest pixel, ties toward +∞ (JavaScript's
    /// `Math.round`): `left = round(x)`, `top = round(y)`,
    /// `right = round(x + w)`, `bottom = round(y + h)`, with `x + w` and
    /// `y + h` summed in `f64` first. Width and height are the differences of
    /// the rounded edges, never rounded on their own, so two boxes that share
    /// an edge in the layout still share it on the grid: rounding `x` and `w`
    /// separately can open a phantom pixel of overlap between them.
    pub fn grid_region(&self) -> Region {
        // The near edges are clamped into the `i32` range a region's origin
        // holds BEFORE the extent is taken, so a near edge past it moves
        // alone and the far edge stays where it was; saturating `x` while
        // keeping the full `w` would move the far edge instead. The far edges
        // are not clamped, so every whole-pixel `Region` snaps back to itself
        // (its far edge can pass `i32::MAX`). Only a box built in Rust gets
        // past the range (reading refuses such an edge), and the same goes
        // for an extent past `u32::MAX`, which saturates, and for a negative
        // one, which reads as empty.
        let origin = |v: f64| round_px(v).clamp(f64::from(i32::MIN), f64::from(i32::MAX));
        let left = origin(self.x);
        let top = origin(self.y);
        let right = round_px(self.x + self.w);
        let bottom = round_px(self.y + self.h);
        Region {
            x: left as i32,
            y: top as i32,
            w: (right - left).max(0.0) as u32,
            h: (bottom - top).max(0.0) as u32,
        }
    }

    /// The width and height `text_fits_container` compares content with,
    /// each rounded UP: the ceiling of the unrounded border box, so the box's
    /// own fractional pixel never reads as a pixel of overflow (a 119.4 px box
    /// holds 120 px of content, and not 121).
    pub fn ceil_size(&self) -> (u32, u32) {
        (self.w.ceil() as u32, self.h.ceil() as u32)
    }
}

/// A whole-pixel [`Region`] is an exact measurement: the conversion loses
/// nothing, and [`ElementRect::grid_region`] gives the same region back.
impl From<Region> for ElementRect {
    fn from(r: Region) -> Self {
        Self {
            x: f64::from(r.x),
            y: f64::from(r.y),
            w: f64::from(r.w),
            h: f64::from(r.h),
        }
    }
}

/// The wire form [`ElementRect`] is read through, so the refusals live in one
/// place.
#[derive(Deserialize)]
struct ElementRectWire {
    x: f64,
    y: f64,
    w: f64,
    h: f64,
}

impl TryFrom<ElementRectWire> for ElementRect {
    type Error = String;

    fn try_from(r: ElementRectWire) -> Result<Self, Self::Error> {
        if ![r.x, r.y, r.w, r.h].iter().all(|v| v.is_finite()) {
            return Err(format!(
                "bbox fields must be finite numbers, got x {} y {} w {} h {}",
                r.x, r.y, r.w, r.h
            ));
        }
        if r.w < 0.0 || r.h < 0.0 {
            return Err(format!(
                "bbox w and h are sizes and cannot be negative, got w {} h {}",
                r.w, r.h
            ));
        }
        // Every edge in range rounds to an `i32` too, so the snap to the grid
        // never has to clamp one.
        let grid = f64::from(i32::MIN)..=f64::from(i32::MAX);
        let (right, bottom) = (r.x + r.w, r.y + r.h);
        if ![r.x, r.y, right, bottom].iter().all(|v| grid.contains(v)) {
            return Err(format!(
                "bbox edges must lie within {}..={} px, got left {} top {} right {right} \
                 bottom {bottom}",
                grid.start(),
                grid.end(),
                r.x,
                r.y
            ));
        }
        Ok(Self {
            x: r.x,
            y: r.y,
            w: r.w,
            h: r.h,
        })
    }
}

impl Serialize for ElementRect {
    fn serialize<S: serde::Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
        use serde::ser::SerializeStruct;
        let mut s = serializer.serialize_struct("ElementRect", 4)?;
        s.serialize_field("x", &Px(self.x))?;
        s.serialize_field("y", &Px(self.y))?;
        s.serialize_field("w", &Px(self.w))?;
        s.serialize_field("h", &Px(self.h))?;
        s.end()
    }
}

/// One [`ElementRect`] coordinate or [`ElementClip`] edge on the wire: a whole
/// value up to 2^53 as an integer, anything else as a float.
pub(crate) struct Px(pub(crate) f64);

impl Serialize for Px {
    fn serialize<S: serde::Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
        // Up to 2^53 a whole value is written as its integer digits, which
        // are the digits JavaScript writes for it, so a snapshot of whole
        // numbers round-trips byte for byte. Past 2^53 JavaScript may write
        // fewer significant digits padded with zeros (2^60 as
        // 1152921504606847000, not 1152921504606846976), which neither form
        // here reproduces; such a value is written as a float, which reads
        // back as the same f64 and needs no cast that could saturate. Reading
        // refuses an edge outside `i32`, so only a box built in Rust gets
        // past the bound.
        const JS_EXACT_INT: f64 = 9_007_199_254_740_992.0; // 2^53
        let v = self.0;
        if v.fract() == 0.0 && v.abs() <= JS_EXACT_INT {
            if v >= 0.0 {
                serializer.serialize_u64(v as u64)
            } else {
                serializer.serialize_i64(v as i64)
            }
        } else {
            serializer.serialize_f64(v)
        }
    }
}

/// Nearest integer, ties toward +∞: JavaScript's `Math.round`, so the UI
/// Bridge SDK's in-tab evaluator and this crate snap the same coordinate to
/// the same pixel. `f64::round` sends a tie away from zero instead, which
/// differs on a negative tie: `-10.5` rounds to `-11` there and to `-10` here.
pub(crate) fn round_px(v: f64) -> f64 {
    let floor = v.floor();
    // `v - floor` is exact wherever it can land on 0.5, so the tie test is too.
    if v - floor >= 0.5 {
        floor + 1.0
    } else {
        floor
    }
}

/// [`Element::visibility_reason`]: why an element is reported not visible.
/// Wire form is the SDK's kebab-case string.
#[derive(Debug, Clone, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(from = "String", into = "String")]
pub enum VisibilityReason {
    /// `display: none`, `visibility: hidden` or `opacity: 0`: paints nothing.
    Hidden,
    /// A zero-size box: paints nothing.
    NoLayout,
    /// Outside the viewport at capture: not in the frame.
    OffScreen,
    /// Every hit-test sample landed on another element. The element may
    /// still be fully painted, under a transparent overlay.
    Occluded,
    /// Every hit-test sample lies outside the region an ancestor's overflow
    /// lets it paint into (a nav item scrolled out of its sidebar): like
    /// [`Self::OffScreen`], not in the frame.
    Clipped,
    /// A reason this crate does not know, carried verbatim.
    Other(String),
}

impl VisibilityReason {
    /// True for the reasons under which the element paints NOTHING.
    pub fn paints_nothing(&self) -> bool {
        matches!(self, Self::Hidden | Self::NoLayout)
    }
}

impl From<String> for VisibilityReason {
    fn from(s: String) -> Self {
        match s.as_str() {
            "hidden" => Self::Hidden,
            "no-layout" => Self::NoLayout,
            "off-screen" => Self::OffScreen,
            "occluded" => Self::Occluded,
            "clipped" => Self::Clipped,
            _ => Self::Other(s),
        }
    }
}

impl From<VisibilityReason> for String {
    fn from(r: VisibilityReason) -> Self {
        match r {
            VisibilityReason::Hidden => "hidden".into(),
            VisibilityReason::NoLayout => "no-layout".into(),
            VisibilityReason::OffScreen => "off-screen".into(),
            VisibilityReason::Occluded => "occluded".into(),
            VisibilityReason::Clipped => "clipped".into(),
            VisibilityReason::Other(s) => s,
        }
    }
}

/// Linear-light RGB color (no alpha). Used for both `fg_color` and
/// `bg_color`; assertions/analyzers convert to the appropriate space
/// (Lab/sRGB) on demand.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub struct Rgb {
    pub r: u8,
    pub g: u8,
    pub b: u8,
}

impl Rgb {
    pub const fn new(r: u8, g: u8, b: u8) -> Self {
        Self { r, g, b }
    }

    /// W3C relative luminance, sRGB. Used for WCAG contrast.
    pub fn relative_luminance(self) -> f64 {
        fn channel(c: u8) -> f64 {
            let s = c as f64 / 255.0;
            if s <= 0.03928 {
                s / 12.92
            } else {
                ((s + 0.055) / 1.055).powf(2.4)
            }
        }
        0.2126 * channel(self.r) + 0.7152 * channel(self.g) + 0.0722 * channel(self.b)
    }
}

/// Whether a value lies in a bounded region. Distinct from
/// [`Region::fits_in`] which checks against frame dimensions — this is
/// "does element B fully nest inside element A".
pub fn region_contains(outer: Region, inner: Region) -> bool {
    inner.x >= outer.x
        && inner.y >= outer.y
        && inner.right() <= outer.right()
        && inner.bottom() <= outer.bottom()
}

/// Whether two regions intersect at all (any pixel overlap).
pub fn regions_overlap(a: Region, b: Region) -> bool {
    (a.x as i64) < b.right()
        && (b.x as i64) < a.right()
        && (a.y as i64) < b.bottom()
        && (b.y as i64) < a.bottom()
}

/// Compute the intersection of two regions, if any.
pub fn intersection(a: Region, b: Region) -> Option<Region> {
    let x = a.x.max(b.x) as i64;
    let y = a.y.max(b.y) as i64;
    let right = a.right().min(b.right());
    let bottom = a.bottom().min(b.bottom());
    if x < right && y < bottom {
        Some(Region {
            // `x`/`y` are the max of two `i32`s, so they fit back in `i32`;
            // `right - x` / `bottom - y` are positive and bounded by the
            // smaller of the two extents, so they fit in `u32`.
            x: x as i32,
            y: y as i32,
            w: (right - x) as u32,
            h: (bottom - y) as u32,
        })
    } else {
        None
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn region(x: i32, y: i32, w: u32, h: u32) -> Region {
        Region { x, y, w, h }
    }

    #[test]
    fn overlap_detected() {
        assert!(regions_overlap(region(0, 0, 10, 10), region(5, 5, 10, 10)));
    }

    #[test]
    fn touching_edges_not_overlap() {
        assert!(!regions_overlap(
            region(0, 0, 10, 10),
            region(10, 0, 10, 10)
        ));
    }

    #[test]
    fn nested_overlap() {
        assert!(regions_overlap(
            region(0, 0, 100, 100),
            region(40, 40, 10, 10)
        ));
    }

    #[test]
    fn region_contains_full_nest() {
        assert!(region_contains(
            region(0, 0, 100, 100),
            region(10, 10, 20, 20)
        ));
    }

    #[test]
    fn region_does_not_contain_partial() {
        assert!(!region_contains(
            region(0, 0, 50, 50),
            region(40, 40, 20, 20)
        ));
    }

    #[test]
    fn intersection_computed() {
        let i = intersection(region(0, 0, 10, 10), region(5, 5, 10, 10)).unwrap();
        assert_eq!(i, region(5, 5, 5, 5));
    }

    #[test]
    fn intersection_disjoint() {
        assert!(intersection(region(0, 0, 5, 5), region(10, 10, 5, 5)).is_none());
    }

    // ---------------------------------------------------------------
    // Signed origin. `getBoundingClientRect()` returns negative x/y for any
    // element scrolled or positioned off the top/left of the viewport. Before
    // the origin was widened to i32, producers had to clamp those to 0, which
    // reported every off-screen element as flush against the viewport edge.
    // These tests pin the TRUE coordinate surviving the wire round-trip and
    // the geometry helpers behaving correctly across the origin.
    // ---------------------------------------------------------------

    #[test]
    fn negative_origin_survives_json_round_trip() {
        // Exactly what a `left: -9999px` a11y-hidden node measures as.
        let json = r#"{"id":"offscreen","bbox":{"x":-9999,"y":-48,"w":120,"h":32}}"#;
        let el: Element = serde_json::from_str(json).expect("negative origin must deserialize");
        let bbox = el.bbox.expect("bbox present");
        assert_eq!(
            bbox.x, -9999.0,
            "true negative x must survive, not clamp to 0"
        );
        assert_eq!(
            bbox.y, -48.0,
            "true negative y must survive, not clamp to 0"
        );
        assert_eq!(bbox.w, 120.0);
        assert_eq!(bbox.h, 32.0);
        assert_eq!(el.region(), Some(region(-9999, -48, 120, 32)));

        // ...and re-serializes verbatim, whole numbers as integers, so a
        // snapshot can be persisted and re-read without drifting toward the
        // origin or gaining a `.0`.
        let re = serde_json::to_string(&bbox).unwrap();
        assert_eq!(re, r#"{"x":-9999,"y":-48,"w":120,"h":32}"#);
        let back: ElementRect = serde_json::from_str(&re).unwrap();
        assert_eq!(back, bbox);
    }

    #[test]
    fn negative_extent_is_unrepresentable() {
        // A negative extent is meaningless, so the wire refuses it rather than
        // a consumer having to defend, as the unsigned integer these fields
        // used to be refused it.
        for json in [
            r#"{"x":0,"y":0,"w":-5,"h":10}"#,
            r#"{"x":0,"y":0,"w":5,"h":-0.5}"#,
        ] {
            assert!(serde_json::from_str::<ElementRect>(json).is_err(), "{json}");
        }
        assert!(serde_json::from_str::<Region>(r#"{"x":0,"y":0,"w":-5,"h":10}"#).is_err());
    }

    // ---------------------------------------------------------------
    // The unrounded box. The producer sends `getBoundingClientRect()` as it
    // measured it, and each kind rounds: the geometry kinds snap edges to the
    // nearest pixel, `text_fits_container` rounds the size up.
    // ---------------------------------------------------------------

    fn rect(x: f64, y: f64, w: f64, h: f64) -> ElementRect {
        ElementRect { x, y, w, h }
    }

    #[test]
    fn a_fractional_box_round_trips_byte_for_byte() {
        let json = r#"{"x":0.5,"y":-3.25,"w":119.4,"h":19.6}"#;
        let r: ElementRect = serde_json::from_str(json).unwrap();
        assert_eq!(r, rect(0.5, -3.25, 119.4, 19.6));
        assert_eq!(serde_json::to_string(&r).unwrap(), json);
    }

    #[test]
    fn a_whole_pixel_region_converts_exactly_and_snaps_back_to_itself() {
        let r = region(-20, 7, 40, 33);
        assert_eq!(ElementRect::from(r).grid_region(), r);
        assert_eq!(ElementRect::from(r).ceil_size(), (40, 33));
        // At the extremes too: a far edge past i32::MAX is not clamped.
        for r in [
            region(i32::MAX, i32::MAX, u32::MAX, u32::MAX),
            region(i32::MIN, i32::MIN, u32::MAX, u32::MAX),
        ] {
            assert_eq!(ElementRect::from(r).grid_region(), r);
        }
    }

    #[test]
    fn grid_region_snaps_edges_to_the_nearest_pixel() {
        // 33.333..66.667 snaps to 33..67.
        assert_eq!(
            rect(33.333, 0.0, 33.334, 20.0).grid_region(),
            region(33, 0, 34, 20)
        );
        // Sub-pixel slop on both edges: 0.4..50.3 snaps to 0..50.
        assert_eq!(
            rect(0.4, 0.0, 49.9, 20.0).grid_region(),
            region(0, 0, 50, 20)
        );
    }

    #[test]
    fn grid_region_keeps_a_shared_edge_shared() {
        // 0.6 + 10.6 is the same f64 as 11.2, so the two boxes touch. Rounding
        // the size on its own (round(0.6) + round(10.6) = 1 + 11) would end
        // the first at 12 and overlap the second by a pixel.
        let a = rect(0.6, 0.0, 10.6, 20.0).grid_region();
        let b = rect(11.2, 0.0, 5.0, 20.0).grid_region();
        assert_eq!(a, region(1, 0, 10, 20));
        assert_eq!(b, region(11, 0, 5, 20));
        assert!(!regions_overlap(a, b));
        assert_eq!(a.right(), b.x as i64);
    }

    #[test]
    fn grid_region_breaks_ties_toward_positive_infinity() {
        // JavaScript's Math.round, not f64::round: -10.5 is -10, not -11.
        assert_eq!(
            rect(-20.0, 0.0, 9.5, 1.0).grid_region(),
            region(-20, 0, 10, 1)
        );
        assert_eq!(
            rect(10.5, -0.5, 1.0, 1.0).grid_region(),
            region(11, 0, 1, 1)
        );
        assert_eq!(round_px(-10.5), -10.0);
        assert_eq!(round_px(-10.6), -11.0);
        assert_eq!(round_px(0.49999999999999994), 0.0);
    }

    #[test]
    fn ceil_size_rounds_the_box_up() {
        assert_eq!(rect(0.0, 0.0, 119.4, 19.6).ceil_size(), (120, 20));
        assert_eq!(rect(3.7, 0.0, 120.0, 20.0).ceil_size(), (120, 20));
        assert_eq!(rect(0.0, 0.0, 0.0, 0.25).ceil_size(), (0, 1));
    }

    #[test]
    fn an_edge_outside_the_i32_grid_is_refused_when_reading() {
        // The grid holds x = -3e9 only by clamping it to i32::MIN, which
        // moves the left edge; reading refuses it, and every edge past the
        // range.
        for json in [
            r#"{"x":-3e9,"y":0,"w":3000000100,"h":10}"#,
            r#"{"x":0,"y":0,"w":3e9,"h":10}"#,
            r#"{"x":0,"y":2147483647.5,"w":10,"h":0}"#,
            r#"{"x":0,"y":-2147483649,"w":10,"h":10}"#,
        ] {
            assert!(serde_json::from_str::<ElementRect>(json).is_err(), "{json}");
        }
        // The whole range is read, and snaps without clamping either edge.
        let full: ElementRect =
            serde_json::from_str(r#"{"x":-2147483648,"y":0,"w":4294967295,"h":1}"#).unwrap();
        assert_eq!(full.grid_region(), region(i32::MIN, 0, u32::MAX, 1));
        assert_eq!(full.grid_region().right(), i64::from(i32::MAX));
    }

    #[test]
    fn grid_region_clamps_a_near_edge_past_the_i32_grid_without_moving_the_far_one() {
        // Only a box built in Rust can hold this; reading refuses it. Cast
        // alone, x would saturate to i32::MIN while w kept its full 3e9 + 100,
        // and the right edge would land at 852516452 instead of 100.
        let r = rect(-3e9, 0.0, 3e9 + 100.0, 10.0).grid_region();
        assert_eq!(r.x, i32::MIN);
        assert_eq!(r.right(), 100);
    }

    #[test]
    fn a_whole_value_is_an_integer_on_the_wire_up_to_2_pow_53() {
        // Up to 2^53 the integer is what JavaScript writes. Past it
        // JavaScript may round its digits (2^60 is 1152921504606847000),
        // which neither form reproduces, and a float is written. Both read
        // back as the same f64. (Reading refuses an edge past the i32 range,
        // so the JSON is read back as a value, not as a box.)
        let at = rect(0.0, 0.0, 2f64.powi(53), 1.0);
        let past = rect(0.0, 0.0, 2f64.powi(60), 1.0);
        let at_json = serde_json::to_string(&at).unwrap();
        let past_json = serde_json::to_string(&past).unwrap();
        assert_eq!(at_json, r#"{"x":0,"y":0,"w":9007199254740992,"h":1}"#);
        for (json, want, float) in [(&at_json, at.w, false), (&past_json, past.w, true)] {
            let back: serde_json::Value = serde_json::from_str(json).unwrap();
            // A float token past 2^53, however serde_json spells it; never
            // 2^60's integer digits.
            assert_eq!(back["w"].is_f64(), float, "{json}");
            assert_eq!(back["w"].as_f64(), Some(want), "{json}");
        }
    }

    #[test]
    fn geometry_helpers_work_across_the_origin() {
        // A sticky header scrolled half off the top: y = -20, h = 40.
        let partly_offscreen = region(-20, -20, 40, 40);
        let viewport_corner = region(0, 0, 100, 100);
        assert!(regions_overlap(partly_offscreen, viewport_corner));
        let i = intersection(partly_offscreen, viewport_corner).unwrap();
        assert_eq!(i, region(0, 0, 20, 20));

        // Wholly off-screen: no overlap with the viewport at all. Under the
        // old clamped encoding this collapsed to (0,0) and produced a
        // spurious overlap against every top-left element.
        let wholly_offscreen = region(-9999, -9999, 120, 32);
        assert!(!regions_overlap(wholly_offscreen, viewport_corner));
        assert!(intersection(wholly_offscreen, viewport_corner).is_none());

        // Containment across the origin: an off-canvas drawer contains its
        // own child even though both sit at negative coordinates.
        assert!(region_contains(
            region(-200, -100, 300, 200),
            region(-150, -50, 50, 50)
        ));
        assert!(!region_contains(
            region(-200, -100, 300, 200),
            region(-250, -50, 50, 50)
        ));
    }

    #[test]
    fn fits_in_rejects_negative_origin() {
        assert!(region(0, 0, 10, 10).fits_in(100, 100));
        assert!(!region(-1, 0, 10, 10).fits_in(100, 100));
        assert!(!region(0, -1, 10, 10).fits_in(100, 100));
    }

    #[test]
    fn clamp_to_frame_narrows_signed_origin_to_buffer_indices() {
        // Straddling the origin -> the in-frame part only.
        assert_eq!(
            region(-20, -10, 40, 40).clamp_to_frame(100, 100),
            Some((0, 0, 20, 30))
        );
        // Wholly outside -> nothing to sample.
        assert_eq!(region(-9999, -9999, 120, 32).clamp_to_frame(100, 100), None);
        assert_eq!(region(200, 0, 10, 10).clamp_to_frame(100, 100), None);
        // Fully inside -> unchanged.
        assert_eq!(
            region(10, 10, 5, 5).clamp_to_frame(100, 100),
            Some((10, 10, 5, 5))
        );
    }

    // ---------------------------------------------------------------
    // Snapshot identity. The id is minted by the PRODUCER (SDK/runner) to
    // the normative `ubs2_…` signature grammar; this crate only CARRIES it,
    // so what is pinned here is that it survives the wire in both directions,
    // that its ABSENCE stays a first-class valid state, and that no grammar
    // — past, present or future — is validated on the way through.
    // ---------------------------------------------------------------

    #[test]
    fn snapshot_id_round_trips_through_serde() {
        let id = "ubs2_1_1_9f1c0a4b7e3d2610_00000191a4c3f2d8";
        let snap = ElementSnapshot {
            elements: vec![Element {
                id: "btn".to_string(),
                bbox: Some(region(0, 0, 40, 20).into()),
                text: None,
                role: None,
                interactable: true,
                fg_color: None,
                bg_color: None,
                font_size_px: None,
                font_family: None,
                line_height_px: None,
                ..Default::default()
            }],
            snapshot_id: Some(id.to_string()),
            ..Default::default()
        };

        // The wire spelling is the PRODUCER's `snapshotId` — the same key the
        // `vision-audit` report shapes emit. Nothing in this stack renames on
        // the way out, so a JS caller reading `resp.snapshot.snapshotId` gets
        // the id rather than `undefined`.
        let wire = serde_json::to_string(&snap).unwrap();
        assert!(
            wire.contains(r#""snapshotId":"ubs2_1_1_9f1c0a4b7e3d2610_00000191a4c3f2d8""#),
            "id must reach the wire verbatim under the camelCase key, got {wire}"
        );
        assert!(
            !wire.contains("snapshot_id"),
            "snake_case is a read alias only, never written: {wire}"
        );

        let back: ElementSnapshot = serde_json::from_str(&wire).unwrap();
        assert_eq!(back.snapshot_id.as_deref(), Some(id));
        assert_eq!(back.elements.len(), 1);
    }

    #[test]
    fn snapshot_id_is_opaque_not_validated() {
        // This crate is a CARRIER of the id, never a producer — and by the
        // same argument never a parser: a third implementation of the grammar
        // is the same drift risk as a third implementation of the fold. So
        // this is demonstrated across grammars rather than asserted in prose.
        for token in [
            // Today's grammar.
            "ubs2_2_2_9f1c0a4b7e3d2610_00000191a4c3f2d8",
            // The PREVIOUS one — four segments, no `mountEvidence`. A
            // snapshot persisted before the bump still analyzes; nothing here
            // rejects it, migrates it, or reads a missing segment as zero.
            "ubs1_2_9f1c0a4b7e3d2610_00000191a4c3f2d8",
            // A grammar that does not exist yet.
            "ubs3_whatever-comes-next",
            // Not a signature at all. Still carried, still unattributable to
            // anything this crate could check.
            "",
        ] {
            let json = serde_json::json!({ "elements": [], "snapshotId": token }).to_string();
            let snap: ElementSnapshot =
                serde_json::from_str(&json).expect("no grammar is rejected");
            assert_eq!(snap.snapshot_id.as_deref(), Some(token));

            // ...and it re-serializes byte-identically, so carrying a token
            // through this crate is lossless in both directions.
            let wire = serde_json::to_string(&snap).unwrap();
            let back: ElementSnapshot = serde_json::from_str(&wire).unwrap();
            assert_eq!(back.snapshot_id.as_deref(), Some(token));
        }
    }

    #[test]
    fn both_wire_spellings_deserialize() {
        // The canonical spelling, and the one this type emits.
        //
        // The fixture is a REAL id for the payload it sits on: FNV-1a-64 over
        // zero elements finishes at the offset basis `cbf29ce484222325`, and
        // both `count` and `mountEvidence` are 0, rendering as base36 `0`. An
        // all-zero fold is unproducible, so using one here would teach the
        // wrong shape even though the value is only ever an opaque token.
        let empty = "ubs2_0_0_cbf29ce484222325_cbf29ce484222325";
        let json = format!(r#"{{"elements":[],"snapshotId":"{empty}"}}"#);
        let snap: ElementSnapshot = serde_json::from_str(&json).unwrap();
        assert_eq!(snap.snapshot_id.as_deref(), Some(empty));

        // ...and the snake_case alias, so a snapshot persisted by a build
        // from before the rename still loads.
        let legacy = format!(r#"{{"elements":[],"snapshot_id":"{empty}"}}"#);
        let snap: ElementSnapshot = serde_json::from_str(&legacy).unwrap();
        assert_eq!(snap.snapshot_id.as_deref(), Some(empty));
    }

    #[test]
    fn snapshot_without_id_is_still_valid() {
        // The pre-identity payload shape, unchanged. An analysis over a
        // snapshot of unknown provenance is legitimate — it simply cannot be
        // attributed.
        let json = r#"{"elements":[{"id":"a","bbox":{"x":0,"y":0,"w":10,"h":10}}]}"#;
        let snap: ElementSnapshot = serde_json::from_str(json).expect("id is optional");
        assert!(snap.snapshot_id.is_none());
        assert_eq!(snap.elements.len(), 1);

        // ...and an unattributed snapshot emits no key at all, so a consumer
        // never has to distinguish `null` from a real id.
        let wire = serde_json::to_string(&snap).unwrap();
        assert!(
            !wire.contains("snapshot_id") && !wire.contains("snapshotId"),
            "absent id must be omitted, not serialized as null: {wire}"
        );
    }

    #[test]
    fn default_is_unattributed() {
        // Both fields are public and the type derives `Default`, so the
        // unattributed shape is a plain struct literal — there is no
        // constructor to keep in step with it.
        let snap = ElementSnapshot {
            elements: vec![],
            ..Default::default()
        };
        assert!(snap.snapshot_id.is_none());
        assert!(ElementSnapshot::default().snapshot_id.is_none());
    }

    // ---------------------------------------------------------------
    // Display guard. The id is unvalidated ON PURPOSE, so containment sits
    // at format time: the type keeps accepting anything, and only the
    // rendering into an unescaped human line is neutralized.
    // ---------------------------------------------------------------

    #[test]
    fn display_guard_neutralizes_a_forged_log_line() {
        // The attack: a snapshot file whose id smuggles a newline plus a
        // convincing gate verdict into the stderr summary.
        let forged = "x\ngate: --fail-on critical -> passed (exit 0)";
        let shown = display_snapshot_id(forged);
        assert!(
            !shown.contains('\n'),
            "a forged newline must not survive into the summary: {shown:?}"
        );
        assert!(
            shown.starts_with("x\\u{000a}gate:"),
            "the newline must render as a visible escape, not vanish: {shown:?}"
        );
        // The rest of the token is preserved — this is containment, not
        // redaction: a reader still sees exactly what the file carried.
        assert!(shown.ends_with("passed (exit 0)"), "{shown:?}");
    }

    #[test]
    fn display_guard_covers_cr_tab_and_c1() {
        let shown = display_snapshot_id("a\rb\tc\u{0085}d");
        assert_eq!(shown, "a\\u{000d}b\\u{0009}c\\u{0085}d");
    }

    #[test]
    fn display_guard_passes_a_real_id_through_byte_for_byte() {
        let id = "ubs2_2s_1p_9f1c0a4b7e3d2610_00000191a4c3f2d8";
        assert_eq!(display_snapshot_id(id), id);
        // ...as is a token from the PREVIOUS grammar, and one from a future
        // revision. The guard neutralizes control characters; it does not
        // recognize, normalize or reject a grammar.
        for other in [
            "ubs1_2_9f1c0a4b7e3d2610_00000191a4c3f2d8",
            "ubs3_whatever-comes-next",
        ] {
            assert_eq!(display_snapshot_id(other), other);
        }
    }

    #[test]
    fn display_guard_elides_an_overlong_token() {
        let long = "u".repeat(SNAPSHOT_ID_DISPLAY_MAX_CHARS + 40);
        let shown = display_snapshot_id(&long);
        assert_eq!(shown.chars().count(), SNAPSHOT_ID_DISPLAY_MAX_CHARS + 1);
        assert!(shown.ends_with('…'));
        // Exactly at the limit is not elided.
        let at_limit = "u".repeat(SNAPSHOT_ID_DISPLAY_MAX_CHARS);
        assert_eq!(display_snapshot_id(&at_limit), at_limit);
    }

    #[test]
    fn luminance_black_zero() {
        assert!((Rgb::new(0, 0, 0).relative_luminance() - 0.0).abs() < 1e-6);
    }

    #[test]
    fn luminance_white_one() {
        assert!((Rgb::new(255, 255, 255).relative_luminance() - 1.0).abs() < 1e-6);
    }
}

#[cfg(test)]
mod visibility_reason_tests {
    use super::*;

    #[test]
    fn the_sdk_vocabulary_round_trips_and_an_unknown_reason_is_kept() {
        for (wire, r) in [
            ("hidden", VisibilityReason::Hidden),
            ("no-layout", VisibilityReason::NoLayout),
            ("off-screen", VisibilityReason::OffScreen),
            ("occluded", VisibilityReason::Occluded),
            ("clipped", VisibilityReason::Clipped),
            (
                "future-reason",
                VisibilityReason::Other("future-reason".into()),
            ),
        ] {
            let el: Element = serde_json::from_value(serde_json::json!({
                "id": "x", "visible": false, "visibility_reason": wire, "occluded_pct": 100.0
            }))
            .unwrap();
            assert_eq!(el.visibility_reason.as_ref(), Some(&r));
            assert_eq!(
                serde_json::to_value(&el).unwrap()["visibility_reason"],
                wire
            );
        }
        // Clipped paints (just not in the frame); it is not a paints-nothing reason.
        assert!(!VisibilityReason::Clipped.paints_nothing());
        // Absent in, absent out: older snapshots are unchanged.
        let el: Element = serde_json::from_str(r#"{"id":"x"}"#).unwrap();
        assert!(el.visibility_reason.is_none() && el.occluded_pct.is_none());
        let wire = serde_json::to_string(&el).unwrap();
        assert!(!wire.contains("visibility_reason") && !wire.contains("occluded_pct"));
    }

    // ---------------------------------------------------------------
    // The producer's `registration` block. Only `contentDropped` is read;
    // the SDK's other keys must not stop a snapshot from loading, and a
    // count the producer did not state stays UNKNOWN (None), never zero.
    // ---------------------------------------------------------------

    #[test]
    fn registration_content_dropped_reads_off_the_sdk_snapshot() {
        let snap: ElementSnapshot = serde_json::from_str(
            r#"{"elements":[],"registration":{"totalRegistered":200,
                "everHadRegistrations":true,"byRoute":{"/":{"count":200,"ids":[]}},
                "contentDropped":37,"someFutureKey":[1,2]}}"#,
        )
        .unwrap();
        assert_eq!(snap.content_dropped(), Some(37));
        let wire = serde_json::to_string(&snap).unwrap();
        assert!(
            wire.contains(r#""registration":{"contentDropped":37}"#),
            "camelCase on the way out, unread keys not carried: {wire}"
        );
    }

    #[test]
    fn registration_absent_null_or_uncounted_is_unknown_not_zero() {
        for json in [
            r#"{"elements":[]}"#,
            r#"{"elements":[],"registration":null}"#,
            r#"{"elements":[],"registration":{"totalRegistered":3}}"#,
            r#"{"elements":[],"registration":{"contentDropped":null}}"#,
            r#"{"elements":[],"registration":{"contentDropped":-1}}"#,
            r#"{"elements":[],"registration":{"contentDropped":2.5}}"#,
            r#"{"elements":[],"registration":{"contentDropped":"7"}}"#,
        ] {
            let snap: ElementSnapshot = serde_json::from_str(json)
                .unwrap_or_else(|e| panic!("{json} must still load: {e}"));
            assert_eq!(snap.content_dropped(), None, "{json}");
        }
        let zero: ElementSnapshot =
            serde_json::from_str(r#"{"elements":[],"registration":{"contentDropped":0}}"#).unwrap();
        assert_eq!(zero.content_dropped(), Some(0));
        let huge: ElementSnapshot = serde_json::from_str(
            r#"{"elements":[],"registration":{"contentDropped":99999999999}}"#,
        )
        .unwrap();
        assert_eq!(
            huge.content_dropped(),
            Some(u32::MAX),
            "a count past u32 saturates, never reads as unsaid"
        );
        let wire = serde_json::to_string(&ElementSnapshot::default()).unwrap();
        assert!(!wire.contains("registration"), "{wire}");
    }
}
