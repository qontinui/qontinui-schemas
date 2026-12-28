"""A target in a state can carry search options, such as how long to wait."""

from typing import Any

import pytest

from qontinui_schemas.config.models.targets import StateImageTarget, StateStringTarget
from qontinui_schemas.generated import TargetConfig

STRING = {"type": "stateString", "stateId": "home", "stringIds": ["title"]}
IMAGE = {"type": "stateImage", "stateId": "home", "imageIds": ["logo"]}
MODELS = [(StateStringTarget, STRING), (StateImageTarget, IMAGE)]


@pytest.mark.parametrize(("model", "target"), MODELS)
def test_a_state_target_keeps_its_search_options(
    model: Any, target: dict[str, Any]
) -> None:
    given = {**target, "searchOptions": {"timeout": 5000}}
    options = model.model_validate(given).search_options
    assert options.timeout == 5000
    generated = TargetConfig.model_validate(given)
    assert generated.model_dump(mode="json", exclude_none=True) == given


@pytest.mark.parametrize(("model", "target"), MODELS)
def test_search_options_are_optional(model: Any, target: dict[str, Any]) -> None:
    assert model.model_validate(target).search_options is None
    generated = TargetConfig.model_validate(target)
    assert generated.model_dump(mode="json", exclude_none=True) == target
