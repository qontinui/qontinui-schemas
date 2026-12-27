"""The accessibility target can name a browser tab with ``cdpPageUrl``."""

import pytest
from pydantic import BaseModel

from qontinui_schemas.config.models.targets import AccessibilityTarget
from qontinui_schemas.generated import TargetConfig

PAGE_URL = "https://example.test/checkout"
WITH_URL = {"type": "accessibility", "role": "button", "cdpPageUrl": PAGE_URL}
WITHOUT_URL = {"type": "accessibility", "role": "button"}


@pytest.mark.parametrize("model", [AccessibilityTarget, TargetConfig])
def test_page_url_survives_a_round_trip(model: type[BaseModel]) -> None:
    target = model.model_validate(WITH_URL)

    written = target.model_dump(by_alias=True, exclude_none=True)

    assert written["cdpPageUrl"] == PAGE_URL
    assert model.model_validate(written) == target


@pytest.mark.parametrize("model", [AccessibilityTarget, TargetConfig])
def test_absent_page_url_is_not_written(model: type[BaseModel]) -> None:
    written = model.model_validate(WITHOUT_URL).model_dump(
        by_alias=True, exclude_none=True
    )

    assert written["cdpPort"] == 9222
    assert "cdpPageUrl" not in written


def test_page_url_is_none_by_default_and_accepts_the_field_name() -> None:
    assert AccessibilityTarget().cdp_page_url is None
    assert AccessibilityTarget(cdp_page_url=PAGE_URL).cdp_page_url == PAGE_URL
