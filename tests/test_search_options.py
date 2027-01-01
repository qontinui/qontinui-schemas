"""The search options refuse match counts that no search can meet."""

from typing import Any

import pytest
from pydantic import ValidationError

from qontinui_schemas.config.models.search import MatchAdjustment, SearchOptions


@pytest.mark.parametrize("name", ["minMatches", "maxMatches"])
def test_a_negative_number_of_matches_is_refused(name: str) -> None:
    with pytest.raises(ValidationError, match="greater than or equal to 0"):
        SearchOptions.model_validate({name: -1})


def test_a_minimum_above_the_maximum_is_refused() -> None:
    with pytest.raises(
        ValidationError, match=r"minMatches \(3\) is above maxMatches \(2\)"
    ):
        SearchOptions.model_validate({"minMatches": 3, "maxMatches": 2})


@pytest.mark.parametrize(
    "given",
    [
        {},
        {"minMatches": 0},
        {"minMatches": 2, "maxMatches": 2},
        {"minMatches": 3, "maxMatches": 0},  # No limit
        {"minMatches": 3},
        {"maxMatches": 2},
    ],
)
def test_other_numbers_of_matches_are_kept(given: dict[str, Any]) -> None:
    options = SearchOptions.model_validate(given)
    assert options.model_dump(by_alias=True, exclude_none=True) == given


@pytest.mark.parametrize(
    "place",
    [
        {"system": "monitor_relative", "monitorIndex": 1},
        {"system": "virtual"},
        {"system": "screen"},
        {"monitor_index": 0},
    ],
)
def test_places_that_no_search_would_honour_are_refused(place: dict[str, Any]) -> None:
    region = {"x": 1, "y": 2, "width": 3, "height": 4}
    SearchOptions.model_validate({"searchRegions": [region]})
    with pytest.raises(ValidationError, match="A search region cannot have a system"):
        SearchOptions.model_validate({"searchRegions": [region, region | place]})
    with pytest.raises(ValidationError, match="targetOffset cannot have a system"):
        MatchAdjustment.model_validate({"targetOffset": {"x": 1, "y": 2} | place})
