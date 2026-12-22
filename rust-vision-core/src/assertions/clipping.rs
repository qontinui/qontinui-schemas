// SPDX-License-Identifier: MIT
//! `no_clipping`: whether an element extends past the edges its ancestors
//! clip it at.
//!
//! An element that carries a measured [`ElementClip`] is held to that. One
//! that does not is held to the box of its nearest clipping ancestor, found
//! through `parent_id` and `clips_children`.

use std::collections::{HashMap, HashSet};

use super::{require_snapshot, Assertion, AssertionResult, EvalContext};
use crate::element_clip::ElementClip;
use crate::element_snapshot::{region_contains, regions_overlap, Element};
use crate::frame::Region;
use crate::observation::UnknownCode;

pub(super) fn eval_no_clipping(scope: Option<Region>, ctx: &EvalContext<'_>) -> AssertionResult {
    let assertion = Assertion::NoClipping { region: scope };
    let snap = match require_snapshot(ctx, &assertion) {
        Ok(s) => s,
        Err(r) => return r,
    };
    // A snapshot with neither a measured clip nor a hierarchy has nothing to
    // check against. "No child extends past its parent" over no children at
    // all is a vacuous pass, and it was how every page from a producer that
    // emits no `parent_id` cleared this assertion.
    if !snap
        .elements
        .iter()
        .any(|el| el.clip.is_some() || el.parent_id.is_some())
    {
        return AssertionResult::unknown(
            assertion,
            UnknownCode::InputMissing,
            "no element in the snapshot carries a `clip` or a `parent_id`, so there is nothing \
             to clip against and nothing was checked. The producer must send each element's \
             `clip`, or its `parent_id`, for no_clipping to answer",
        );
    }
    // Index the elements by id for the ancestor walk. The first element with
    // an id wins, as in [`crate::ElementSnapshot::get`].
    let mut by_id: HashMap<&str, &Element> = HashMap::with_capacity(snap.elements.len());
    for el in &snap.elements {
        by_id.entry(el.id.as_str()).or_insert(el);
    }
    // Elements actually compared. An empty clip, a chain whose first
    // non-skipped ancestor is unregistered or bbox-less, a chain with no
    // clipping ancestor at all, a bbox-less child, or a region holding no
    // child compares nothing — and nothing compared is unknown, not a pass.
    let mut compared = 0usize;
    for el in &snap.elements {
        // A bbox-less child has no geometry to clip — skip it.
        let Some(el_bbox) = el.region() else { continue };
        if scope.is_some_and(|r| !regions_overlap(r, el_bbox)) {
            continue;
        }
        let verdict = match &el.clip {
            Some(clip) => against_clip(el, el_bbox, clip),
            None => against_ancestor(el, el_bbox, &by_id),
        };
        match verdict {
            Verdict::NotCompared => {}
            Verdict::Within => compared += 1,
            Verdict::Past(detail) => return AssertionResult::fail(assertion, detail),
        }
    }
    if compared == 0 {
        return AssertionResult::unknown(
            assertion,
            UnknownCode::InputMissing,
            format!(
                "nothing was compared: no element{} has a bbox and either a `clip` with an edge \
                 or, without a `clip`, a `parent_id` chain reaching a registered, possibly \
                 clipping ancestor (one not marked `clips_children: false`) with a bbox",
                if scope.is_some() {
                    " in the region"
                } else {
                    ""
                }
            ),
        );
    }
    AssertionResult::pass(assertion)
}

/// What one element's check came to.
enum Verdict {
    /// Nothing to compare the element with.
    NotCompared,
    Within,
    /// Past an edge, with the detail to report.
    Past(String),
}

/// Compares `bbox` with the edges the producer measured, and only with those.
fn against_clip(el: &Element, bbox: Region, clip: &ElementClip) -> Verdict {
    let edges = clip.grid_edges();
    if edges.is_open() {
        return Verdict::NotCompared;
    }
    let past_x = [
        ("left", edges.left.filter(|&e| i64::from(bbox.x) < e)),
        ("right", edges.right.filter(|&e| bbox.right() > e)),
    ];
    let past_y = [
        ("top", edges.top.filter(|&e| i64::from(bbox.y) < e)),
        ("bottom", edges.bottom.filter(|&e| bbox.bottom() > e)),
    ];
    let crossed: Vec<String> = [(past_x, &clip.by_x), (past_y, &clip.by_y)]
        .into_iter()
        .flat_map(|(sides, by)| {
            sides.into_iter().filter_map(move |(side, edge)| {
                let edge = edge?;
                Some(match by {
                    Some(by) => format!("the {side} edge ({edge} px) of {by}"),
                    None => format!("its clip's {side} edge ({edge} px)"),
                })
            })
        })
        .collect();
    if crossed.is_empty() {
        Verdict::Within
    } else {
        Verdict::Past(format!(
            "element '{}' extends past {}",
            el.id,
            crossed.join(" and ")
        ))
    }
}

/// Compares `bbox` with the whole box of the nearest clipping ancestor, for an
/// element whose clip was not measured.
fn against_ancestor(el: &Element, bbox: Region, by_id: &HashMap<&str, &Element>) -> Verdict {
    let Some(parent_id) = el.parent_id.as_deref() else {
        return Verdict::NotCompared;
    };
    let Some((ancestor, ancestor_bbox)) = nearest_clipping_ancestor(&el.id, parent_id, by_id)
    else {
        return Verdict::NotCompared;
    };
    if region_contains(ancestor_bbox, bbox) {
        return Verdict::Within;
    }
    let child = &el.id;
    Verdict::Past(if ancestor == parent_id {
        format!("element '{child}' extends past its parent '{ancestor}'")
    } else {
        format!(
            "element '{child}' extends past its clipping ancestor '{ancestor}' (the ancestors \
             between them do not clip: `clips_children: false`)"
        )
    })
}

/// The ancestor [`Assertion::NoClipping`] compares a child against, starting
/// the walk at the child's `parent_id`: ancestors measured as NOT clipping
/// (`clips_children: Some(false)`) are skipped, and the first one that is not
/// (`Some(true)`, or `None` = unmeasured, which may clip) is the answer —
/// when it is registered and has a bbox. When that first non-skipped ancestor
/// is unregistered or bbox-less, or the chain ends (or cycles) before one is
/// found, nothing is compared for this child: `None`.
///
/// The visited set is seeded with the child's own id, so a cycle that leads
/// back to the child yields `None` rather than the child as its own clipping
/// ancestor (a self-comparison would always pass). Every step visits a
/// distinct id, so the walk is bounded by the element count and any
/// `parent_id` cycle terminates.
fn nearest_clipping_ancestor<'a>(
    child_id: &'a str,
    parent_id: &'a str,
    by_id: &HashMap<&'a str, &'a Element>,
) -> Option<(&'a str, Region)> {
    let mut visited: HashSet<&str> = HashSet::from([child_id]);
    let mut current = parent_id;
    loop {
        if !visited.insert(current) {
            // A `parent_id` cycle (possibly back to the child): no clipping
            // ancestor was found.
            return None;
        }
        let ancestor = by_id.get(current)?;
        if ancestor.clips_children == Some(false) {
            // Measured as not clipping (overflow: visible): look further up.
            current = ancestor.parent_id.as_deref()?;
            continue;
        }
        return ancestor.region().map(|r| (ancestor.id.as_str(), r));
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::assertions::{evaluate, AssertionOutcome};
    use crate::element_snapshot::ElementSnapshot;

    fn el(id: &str, x: i32, y: i32, w: u32, h: u32) -> Element {
        Element {
            id: id.into(),
            bbox: Some(Region { x, y, w, h }.into()),
            ..Default::default()
        }
    }

    fn snap_of(els: Vec<Element>) -> ElementSnapshot {
        ElementSnapshot {
            elements: els,
            ..Default::default()
        }
    }

    fn check(snap: &ElementSnapshot, region: Option<Region>) -> AssertionResult {
        let ctx = EvalContext {
            snapshot: Some(snap),
            ..Default::default()
        };
        evaluate(&Assertion::NoClipping { region }, &ctx)
    }

    #[test]
    fn no_clipping_detects_overflow() {
        let mut parent = el("parent", 0, 0, 100, 100);
        let mut child = el("child", 90, 0, 50, 50); // extends past parent
        child.parent_id = Some("parent".into());
        parent.children_ids = vec!["child".into()];
        let snap = snap_of(vec![parent, child]);
        let ctx = EvalContext {
            snapshot: Some(&snap),
            ..Default::default()
        };
        let res = evaluate(&Assertion::NoClipping { region: None }, &ctx);
        assert!(!res.passed);
    }

    #[test]
    fn no_clipping_names_the_clipping_ancestor_it_compared() {
        let mut card = el("card", 0, 0, 100, 100);
        card.clips_children = Some(true);
        let mut row = el("row", 10, 10, 20, 20);
        row.parent_id = Some("card".into());
        row.clips_children = Some(false);
        let mut badge = el("badge", 90, 10, 50, 10); // past card, via row
        badge.parent_id = Some("row".into());
        let snap = snap_of(vec![card, row, badge]);
        let ctx = EvalContext {
            snapshot: Some(&snap),
            ..Default::default()
        };
        let res = evaluate(&Assertion::NoClipping { region: None }, &ctx);
        assert_eq!(res.outcome, AssertionOutcome::Failed, "{:?}", res.detail);
        let detail = res.detail.unwrap_or_default();
        assert!(
            detail.contains("clipping ancestor 'card'"),
            "the detail must name the ancestor actually compared: {detail}"
        );
    }

    #[test]
    fn no_clipping_cycle_back_to_the_child_compares_nothing() {
        // a's chain: b (no bbox, overflow-visible, skipped) -> a itself. The
        // child must never become its own clipping ancestor: a self-compare
        // always passes.
        let mut a = el("a", 0, 0, 10, 10);
        a.parent_id = Some("b".into());
        let b = Element {
            id: "b".into(),
            parent_id: Some("a".into()),
            clips_children: Some(false),
            ..Default::default()
        };
        let snap = snap_of(vec![a, b]);
        let ctx = EvalContext {
            snapshot: Some(&snap),
            ..Default::default()
        };
        let res = evaluate(&Assertion::NoClipping { region: None }, &ctx);
        assert_eq!(res.outcome, AssertionOutcome::Unknown, "{:?}", res.detail);
    }

    #[test]
    fn no_clipping_ancestor_walk_terminates_on_a_parent_id_cycle() {
        // Two overflow-visible elements naming each other as parent: the
        // walk must stop, and with no clipping ancestor nothing is compared.
        let mut a = el("a", 0, 0, 10, 10);
        a.parent_id = Some("b".into());
        a.clips_children = Some(false);
        let mut b = el("b", 0, 0, 10, 10);
        b.parent_id = Some("a".into());
        b.clips_children = Some(false);
        let snap = snap_of(vec![a, b]);
        let ctx = EvalContext {
            snapshot: Some(&snap),
            ..Default::default()
        };
        let res = evaluate(&Assertion::NoClipping { region: None }, &ctx);
        assert_eq!(res.outcome, AssertionOutcome::Unknown, "{:?}", res.detail);
    }

    /// A child past its parent's box, whose `clip` key is `clip` on the wire.
    fn overhanging_with(clip: serde_json::Value) -> AssertionResult {
        let snap: ElementSnapshot = serde_json::from_value(serde_json::json!({"elements": [
            {"id": "parent", "bbox": {"x": 0, "y": 0, "w": 100, "h": 100}},
            {"id": "child", "bbox": {"x": 90, "y": 0, "w": 50, "h": 50},
             "parent_id": "parent", "clip": clip},
        ]}))
        .unwrap();
        check(&snap, None)
    }

    #[test]
    fn a_null_clip_is_unmeasured_and_falls_back_to_the_walk() {
        let res = overhanging_with(serde_json::Value::Null);
        assert_eq!(res.outcome, AssertionOutcome::Failed);
        assert!(res.detail.unwrap().contains("its parent 'parent'"));
        // Whereas a measured clip replaces the walk, empty or not.
        let res = overhanging_with(serde_json::json!({}));
        assert_eq!(res.outcome, AssertionOutcome::Unknown);
        assert_eq!(res.code, Some(UnknownCode::InputMissing));
        let res = overhanging_with(serde_json::json!({"left": 0}));
        assert_eq!(res.outcome, AssertionOutcome::Passed);
    }

    #[test]
    fn a_failure_names_what_clips_or_else_the_edge() {
        let mut row = el("row", 5, 50, 100, 100);
        row.clip = Some(ElementClip {
            left: Some(10.0),
            bottom: Some(120.0),
            by_x: Some("'#list'".into()),
            ..Default::default()
        });
        let res = check(&snap_of(vec![row]), None);
        assert_eq!(res.outcome, AssertionOutcome::Failed);
        assert_eq!(
            res.detail.as_deref(),
            Some(
                "element 'row' extends past the left edge (10 px) of '#list' and its clip's \
                 bottom edge (120 px)"
            )
        );
    }

    #[test]
    fn a_region_holding_no_clipped_element_is_unknown() {
        let mut row = el("row", 0, 0, 50, 50);
        row.clip = Some(ElementClip {
            right: Some(10.0),
            ..Default::default()
        });
        let snap = snap_of(vec![row]);
        assert_eq!(check(&snap, None).outcome, AssertionOutcome::Failed);
        let away = Region {
            x: 500,
            y: 500,
            w: 10,
            h: 10,
        };
        let res = check(&snap, Some(away));
        assert_eq!(res.outcome, AssertionOutcome::Unknown);
        assert_eq!(res.code, Some(UnknownCode::InputMissing));
        assert!(res.detail.unwrap().contains("in the region"));
    }

    /// Each element of a mixed snapshot is held to its own evidence.
    #[test]
    fn a_mixed_snapshot_reads_the_clip_of_one_element_and_walks_for_another() {
        let list = el("list", 0, 0, 100, 100);
        // Below the list's box, on a side the measured clip leaves open.
        let mut measured = el("measured", 0, 150, 100, 20);
        measured.parent_id = Some("list".into());
        measured.clip = Some(ElementClip {
            top: Some(0.0),
            ..Default::default()
        });
        let mut walked = el("walked", 0, 10, 100, 20);
        walked.parent_id = Some("list".into());
        let snap = snap_of(vec![list.clone(), measured.clone(), walked.clone()]);
        let res = check(&snap, None);
        assert_eq!(res.outcome, AssertionOutcome::Passed, "{:?}", res.detail);

        walked.bbox = measured.bbox;
        let res = check(&snap_of(vec![list, measured, walked]), None);
        assert_eq!(res.outcome, AssertionOutcome::Failed);
        assert!(res.detail.unwrap().starts_with("element 'walked'"));
    }
}
