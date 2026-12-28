"""An action says whether a run goes on after it failed."""

import pytest
from pydantic import ValidationError

from qontinui_schemas.config.models.action import Action

CLICK = {"id": "a", "type": "CLICK", "config": {}, "position": [0, 0]}


@pytest.mark.parametrize("value", [True, False])
def test_an_action_keeps_continue_on_error(value: bool) -> None:
    given = {**CLICK, "execution": {"retryCount": 2, "continueOnError": value}}
    action = Action.model_validate(given)
    assert action.execution is not None
    assert action.execution.continue_on_error is value
    dumped = action.model_dump(mode="json", by_alias=True, exclude_none=True)
    assert dumped["execution"] == {"retryCount": 2, "continueOnError": value}


def test_continue_on_error_is_unset_by_default() -> None:
    action = Action.model_validate({**CLICK, "execution": {"retryCount": 2}})
    assert action.execution is not None
    assert action.execution.continue_on_error is None


def test_continue_on_error_is_yes_or_no() -> None:
    with pytest.raises(ValidationError):
        Action.model_validate({**CLICK, "execution": {"continueOnError": "later"}})
