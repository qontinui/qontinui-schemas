"""A workflow is not repeated a negative number of times or after a negative delay."""

from typing import Any

import pytest
from pydantic import ValidationError

from qontinui_schemas.config.models import (
    Action,
    RunWorkflowActionConfig,
    WorkflowRepetition,
    get_typed_config,
)


def typed(repetition: dict[str, Any]) -> WorkflowRepetition:
    config = {"workflowId": "called", "repetition": repetition}
    action = Action(id="rep", type="RUN_WORKFLOW", config=config)
    typed_config = get_typed_config(action)
    assert isinstance(typed_config, RunWorkflowActionConfig)
    assert typed_config.repetition is not None
    return typed_config.repetition


@pytest.mark.parametrize("enabled", [True, False])
@pytest.mark.parametrize(
    ("values", "field"),
    [
        ({"maxRepeats": -1}, "maxRepeats"),
        ({"max_repeats": -1}, "max_repeats"),
        ({"maxRepeats": 2, "delay": -1}, "delay"),
        ({"max_repeats": 2, "delay": -1}, "delay"),
    ],
)
def test_a_negative_repetition_is_refused(
    enabled: bool, values: dict[str, Any], field: str
) -> None:
    with pytest.raises(ValidationError) as refused:
        typed({"enabled": enabled, **values})
    (problem,) = refused.value.errors()
    assert problem["type"] == "greater_than_equal"
    assert problem["loc"] == ("repetition", field)


@pytest.mark.parametrize("enabled", [True, False])
@pytest.mark.parametrize("key", ["maxRepeats", "max_repeats"])
@pytest.mark.parametrize("delay", [{}, {"delay": None}, {"delay": 0}])
def test_zero_and_no_delay_are_accepted(
    enabled: bool, key: str, delay: dict[str, Any]
) -> None:
    repetition = typed({"enabled": enabled, key: 0, **delay})
    assert repetition.max_repeats == 0
    assert repetition.delay == delay.get("delay")
