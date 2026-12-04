"""Tests of the saved workflows of each schema version (see `saved_workflows`)."""

import subprocess
import sys
from importlib.metadata import version
from pathlib import Path
from typing import List
from typing import Optional

import pytest
from ewokscore.graph.schema import LATEST_VERSION
from ewokscore.graph.schema.model import EwoksGraph
from ewokscore.requirements import get_requirements
from ewokscore.requirements import supported_managers
from packaging.version import Version

from ...bindings import execute_graph
from ...bindings import load_graph
from .saved_workflows import saved_by
from .saved_workflows import saved_workflows
from .saved_workflows import workflow_files

_HOWTO = "https://ewokscore.readthedocs.io/en/stable/howtoguides/change_schema.html"

_SAVE_WORKFLOWS = (
    "https://github.com/ewoks-kit/ewoks/actions/workflows/save-workflows.yml"
)


@pytest.fixture(params=saved_workflows(), ids=lambda path: path.name)
def saved_workflow(request: pytest.FixtureRequest) -> Path:
    if request.param.suffix == ".ows":
        pytest.importorskip("ewoksorange")
    return request.param


def test_requirements(saved_workflow: Path) -> None:
    """The workflow is valid and its requirements can be installed."""
    graph = load_graph(saved_workflow)

    EwoksGraph(**graph.dump(representation="json_dict"))
    requirements = get_requirements(graph)

    assert "ewokscore" in {dist.name for dist in requirements.distributions}


def test_execute(saved_workflow: Path) -> None:
    assert execute_graph(saved_workflow) == {"result": 6}


@pytest.mark.parametrize("manager_name", sorted(supported_managers()))
def test_latest_schema_has_saved_workflows(manager_name: str) -> None:
    """Workflows are saved with each package manager for the latest schema
    version."""
    missing = [path.name for path in workflow_files(manager_name) if not path.exists()]
    assert not missing, (
        f"No workflows saved by {manager_name} for schema {LATEST_VERSION} "
        f"({', '.join(missing)}). {_save_instructions('ewokscore')}"
    )


def test_no_released_prerelease(saved_workflow: Path) -> None:
    """Workflows that a pre-release saved are saved again by its final release, before
    the next ewoks version."""
    saved_version = saved_by(saved_workflow)
    if saved_version is None or not saved_version.is_prerelease:
        return
    current = Version(version("ewoks"))
    assert current <= Version(saved_version.base_version), (
        f"{saved_workflow.name} was saved by ewoks {saved_version} and ewoks "
        f"{saved_version.base_version} is released. "
        f"{_save_instructions('ewoks', saved_version.base_version)}"
    )


@pytest.mark.install_saved_workflows
def test_install(saved_workflow: Path, tmp_path: Path) -> None:
    result = subprocess.run(  # noqa: S603 - Trusted test command
        [
            sys.executable,
            "-m",
            "ewoks",
            "install",
            saved_workflow,
            "--yes",
            "--env-root",
            tmp_path,
        ],
        capture_output=True,
        text=True,
    )

    assert result.returncode == 0, result.stdout + result.stderr


@pytest.mark.install_saved_workflows
def test_install_with_bootstrap_script(
    script: List[str], saved_workflow: Path, tmp_path: Path
) -> None:
    """The bootstrap script installs the workflow."""
    result = subprocess.run(  # noqa: S603 - Script under test
        [
            *script,
            "--bootstrap-dir",
            tmp_path / "bootstrap",
            saved_workflow,
            "--yes",
            "--env-root",
            tmp_path / "envs",
        ],
        capture_output=True,
        text=True,
        stdin=subprocess.DEVNULL,
    )

    assert result.returncode == 0, result.stdout + result.stderr


def _save_instructions(name: str, distribution_version: Optional[str] = None) -> str:
    if distribution_version is None:
        distribution_version = version(name)
    return (
        f"Run the 'Save workflows' GitHub workflow ({_SAVE_WORKFLOWS}) with "
        f"{name} {distribution_version} and versions of the other distributions on "
        "PyPI that accept it. Download its 'saved-workflows' artifact, extract it in "
        "src/ewoks/tests/requirements/saved_workflows and commit the files "
        f"({_HOWTO})."
    )
