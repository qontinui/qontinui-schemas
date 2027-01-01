"""Places on the screen are read as the Rust and TypeScript types write them."""

from typing import Any

import pytest
from pydantic import ValidationError

from qontinui_schemas.config.models.geometry import Coordinates, Region


@pytest.mark.parametrize("name", ["monitorIndex", "monitor_index"])
@pytest.mark.parametrize("model", [Coordinates, Region])
def test_both_spellings_of_the_monitor_are_read(
    model: type[Coordinates] | type[Region], name: str
) -> None:
    place: dict[str, Any] = {"x": 1, "y": 2, "system": "monitor_relative"}
    if model is Region:
        place |= {"width": 3, "height": 4}
    with pytest.raises(ValidationError, match="monitor_index is required"):
        model.model_validate(place)
    read = model.model_validate(place | {name: 1})
    assert read.monitor_index == 1
    assert read.model_dump(mode="json", by_alias=True) == place | {"monitorIndex": 1}
