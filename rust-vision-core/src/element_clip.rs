// SPDX-License-Identifier: MIT
//! The resolved clip of one element: the window its ancestors let it paint
//! in, as the producer measured it.

use serde::{Deserialize, Serialize};

use crate::element_snapshot::{round_px, Px};

/// The edges past which an element is cut off, resolved by the producer from
/// the live layout. `no_clipping` compares the element's box with them.
///
/// Edges are CSS pixels in viewport coordinates, the same space as
/// [`crate::Element::bbox`], and **unrounded**: a reader snaps them to the
/// pixel grid itself ([`Self::grid_edges`]). An absent edge is an open side,
/// so a clip with no edge at all (`{}` on the wire) says "measured, and
/// nothing clips this element".
///
/// How the producer resolves them:
///
/// - The x axis and the y axis are resolved separately, so `left`/`right` and
///   `top`/`bottom` may come from different ancestors.
/// - An ancestor that cuts content off (`overflow: hidden` or `clip`)
///   contributes both edges of its axis, at its padding box (moved by its
///   `overflow-clip-margin` where that applies).
/// - A scroll container (`auto` or `scroll`) contributes only the edge it
///   scrolls from, because content past the other one is reached by
///   scrolling: left/top, or right/bottom for right-to-left, reversed flex
///   and vertical writing modes. That edge is sent where it lay at scroll
///   position 0, so a row scrolled out of view is not past it.
///
/// Reading refuses a non-finite edge, an edge outside the `i32` range,
/// `right < left`, `bottom < top`, and any unknown key: every field is
/// optional, so a misspelt edge would otherwise read as an open side. A
/// refused clip makes the whole snapshot unreadable, so send a window that
/// shows nothing as equal edges, never as crossed ones.
///
/// An edge sent as `null` reads as absent, an open side. JavaScript's
/// `JSON.stringify` writes `NaN` and `Infinity` as `null`, so a producer must
/// check its own arithmetic: a `NaN` edge arrives here as "not clipped".
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
#[serde(try_from = "ElementClipWire")]
pub struct ElementClip {
    #[serde(skip_serializing_if = "Option::is_none", serialize_with = "ser_edge")]
    pub left: Option<f64>,
    #[serde(skip_serializing_if = "Option::is_none", serialize_with = "ser_edge")]
    pub top: Option<f64>,
    #[serde(skip_serializing_if = "Option::is_none", serialize_with = "ser_edge")]
    pub right: Option<f64>,
    #[serde(skip_serializing_if = "Option::is_none", serialize_with = "ser_edge")]
    pub bottom: Option<f64>,
    /// What clips the x axis, for a failure's detail only: it completes "the
    /// left edge (N px) of …", so it names the box, not the edge. Never
    /// changes an outcome.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub by_x: Option<String>,
    /// What clips the y axis, as [`Self::by_x`] does the x axis.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub by_y: Option<String>,
}

/// The edges of an [`ElementClip`] on the pixel grid. `None` is an open side.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct GridClip {
    pub left: Option<i64>,
    pub top: Option<i64>,
    pub right: Option<i64>,
    pub bottom: Option<i64>,
}

impl ElementClip {
    /// The four edges on the pixel grid, each rounded to the nearest pixel
    /// with ties toward +∞, exactly as a box's edges are
    /// ([`crate::ElementRect::grid_region`]).
    pub fn grid_edges(&self) -> GridClip {
        let snap = |edge: Option<f64>| edge.map(|v| round_px(v) as i64);
        GridClip {
            left: snap(self.left),
            top: snap(self.top),
            right: snap(self.right),
            bottom: snap(self.bottom),
        }
    }
}

impl GridClip {
    /// Whether no side is bounded, so there is nothing to compare with.
    pub fn is_open(&self) -> bool {
        self.left.is_none() && self.top.is_none() && self.right.is_none() && self.bottom.is_none()
    }
}

fn ser_edge<S: serde::Serializer>(edge: &Option<f64>, serializer: S) -> Result<S::Ok, S::Error> {
    edge.map(Px).serialize(serializer)
}

/// The wire form [`ElementClip`] is read through, so the refusals live in one
/// place.
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct ElementClipWire {
    left: Option<f64>,
    top: Option<f64>,
    right: Option<f64>,
    bottom: Option<f64>,
    by_x: Option<String>,
    by_y: Option<String>,
}

impl TryFrom<ElementClipWire> for ElementClip {
    type Error = String;

    fn try_from(c: ElementClipWire) -> Result<Self, Self::Error> {
        let grid = f64::from(i32::MIN)..=f64::from(i32::MAX);
        for (name, edge) in [
            ("left", c.left),
            ("top", c.top),
            ("right", c.right),
            ("bottom", c.bottom),
        ] {
            let Some(v) = edge else { continue };
            if !v.is_finite() {
                return Err(format!("clip.{name} must be a finite number, got {v}"));
            }
            if !grid.contains(&v) {
                return Err(format!(
                    "clip.{name} must lie within {}..={} px, got {v}",
                    grid.start(),
                    grid.end()
                ));
            }
        }
        for (near_name, near, far_name, far) in [
            ("left", c.left, "right", c.right),
            ("top", c.top, "bottom", c.bottom),
        ] {
            if let (Some(near), Some(far)) = (near, far) {
                if far < near {
                    return Err(format!(
                        "clip.{far_name} ({far}) must not be less than clip.{near_name} ({near})"
                    ));
                }
            }
        }
        Ok(Self {
            left: c.left,
            top: c.top,
            right: c.right,
            bottom: c.bottom,
            by_x: c.by_x,
            by_y: c.by_y,
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde::de::value::{Error as ValueError, MapDeserializer};
    use serde_json::json;

    fn read(v: serde_json::Value) -> Result<ElementClip, String> {
        serde_json::from_value(v).map_err(|e| e.to_string())
    }

    /// Read `text`, write it back, and require the same bytes.
    fn round_trips(text: &str) {
        let clip: ElementClip = serde_json::from_str(text).expect("the clip reads");
        assert_eq!(serde_json::to_string(&clip).unwrap(), text);
    }

    #[test]
    fn an_empty_and_a_partial_clip_round_trip_byte_for_byte() {
        round_trips("{}");
        round_trips(r#"{"left":8.5,"top":-120}"#);
        round_trips(r#"{"left":8.5,"top":-120,"right":400.25,"bottom":300,"by_x":"a","by_y":"b"}"#);
    }

    #[test]
    fn a_null_edge_is_an_open_side() {
        let clip = read(json!({"left": null, "right": 40, "by_x": null})).unwrap();
        assert_eq!(clip, read(json!({"right": 40})).unwrap());
        assert!(read(json!({"left": null})).unwrap().grid_edges().is_open());
    }

    #[test]
    fn a_window_that_shows_nothing_is_equal_edges() {
        let clip = read(json!({"left": 40, "right": 40})).unwrap();
        assert_eq!((clip.left, clip.right), (Some(40.0), Some(40.0)));
        assert!(read(json!({"left": 40, "right": 39})).is_err());
    }

    #[test]
    fn a_non_finite_edge_is_refused() {
        // JSON cannot spell one (JavaScript writes `null` for it, which is an
        // open side), but another format can hand one over.
        for v in [f64::NAN, f64::INFINITY, f64::NEG_INFINITY] {
            let de = MapDeserializer::<_, ValueError>::new([("top", SomeF64(v))].into_iter());
            let err = ElementClip::deserialize(de).unwrap_err().to_string();
            assert!(err.contains("clip.top must be a finite number"), "{err}");
        }
    }

    /// An `f64` that reads as a present `Option<f64>`.
    #[derive(Clone, Copy)]
    struct SomeF64(f64);

    impl<'de> serde::de::IntoDeserializer<'de, ValueError> for SomeF64 {
        type Deserializer = Self;
        fn into_deserializer(self) -> Self {
            self
        }
    }

    impl<'de> serde::Deserializer<'de> for SomeF64 {
        type Error = ValueError;
        fn deserialize_any<V: serde::de::Visitor<'de>>(
            self,
            visitor: V,
        ) -> Result<V::Value, ValueError> {
            visitor.visit_f64(self.0)
        }
        fn deserialize_option<V: serde::de::Visitor<'de>>(
            self,
            visitor: V,
        ) -> Result<V::Value, ValueError> {
            visitor.visit_some(self)
        }
        serde::forward_to_deserialize_any! {
            bool i8 i16 i32 i64 u8 u16 u32 u64 f32 f64 char str string bytes
            byte_buf unit unit_struct newtype_struct seq tuple tuple_struct map
            struct enum identifier ignored_any
        }
    }

    #[test]
    fn an_edge_outside_the_i32_range_is_refused() {
        for (edge, v) in [
            ("left", -2_147_483_649.0),
            ("top", -2_147_483_649.0),
            ("right", 2_147_483_648.0),
            ("bottom", 2_147_483_648.0),
        ] {
            let err = read(json!({ edge: v })).unwrap_err();
            assert!(
                err.contains(&format!("clip.{edge} must lie within")),
                "{err}"
            );
        }
        assert!(read(json!({"left": i32::MIN, "right": i32::MAX})).is_ok());
    }

    #[test]
    fn a_far_edge_before_its_near_edge_is_refused() {
        let err = read(json!({"left": 10, "right": 9.5})).unwrap_err();
        assert!(err.contains("clip.right (9.5)"), "{err}");
        let err = read(json!({"top": 10, "bottom": 9.5})).unwrap_err();
        assert!(err.contains("clip.bottom (9.5)"), "{err}");
        // An empty window is a measurement; edges on different axes are not
        // compared with each other.
        assert!(read(json!({"left": 10, "right": 10})).is_ok());
        assert!(read(json!({"left": 10, "bottom": 0})).is_ok());
    }

    #[test]
    fn an_unknown_key_is_refused() {
        for key in ["byX", "botom", "x"] {
            let err = read(json!({ key: 1 })).unwrap_err();
            assert!(err.contains("unknown field"), "{key}: {err}");
        }
    }

    #[test]
    fn edges_snap_to_the_nearest_pixel_with_ties_toward_positive_infinity() {
        let grid = ElementClip {
            left: Some(-10.5),
            top: Some(0.49),
            right: Some(200.5),
            bottom: None,
            ..Default::default()
        }
        .grid_edges();
        assert_eq!(
            grid,
            GridClip {
                left: Some(-10),
                top: Some(0),
                right: Some(201),
                bottom: None,
            }
        );
        assert!(!grid.is_open());
        assert!(ElementClip::default().grid_edges().is_open());
    }
}
