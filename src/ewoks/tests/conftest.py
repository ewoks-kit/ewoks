from typing import List
from unittest.mock import MagicMock

import pytest


def pytest_configure(config: pytest.Config) -> None:
    config.addinivalue_line(
        "markers",
        "package_manager_install: installs package managers from the internet, "
        "only runs when selected with '-m package_manager_install'",
    )
    config.addinivalue_line(
        "markers",
        "install_saved_workflows: installs the saved workflows from the internet, "
        "only runs when selected with '-m install_saved_workflows'",
    )


_OPT_IN_MARKERS = {
    "package_manager_install": "installs package managers",
    "install_saved_workflows": "installs the saved workflows",
}


def pytest_collection_modifyitems(
    config: pytest.Config, items: List[pytest.Item]
) -> None:
    """Skip the tests that install from the internet unless they are selected."""
    markexpr = config.getoption("markexpr", "")
    for marker, reason in _OPT_IN_MARKERS.items():
        if marker in markexpr:
            continue
        skip = pytest.mark.skip(reason=f"{reason}: select with '-m {marker}'")
        for item in items:
            if marker in item.keywords:
                item.add_marker(skip)


@pytest.fixture
def mock_icat_client(monkeypatch):
    mock_defaults = MagicMock()
    mock_defaults.METADATA_BROKERS = ["mock://broker"]

    # Create a mock for IcatClient
    mock_client = MagicMock()
    mock_client_instance = mock_client.return_value
    mock_client_instance.store_processed_data.return_value = None

    # Patch the imports in your module (replace 'your_module' with actual module name)
    monkeypatch.setattr("ewoks.bindings.icat_defaults", mock_defaults)
    monkeypatch.setattr("ewoks.bindings.IcatClient", mock_client)

    return mock_client
