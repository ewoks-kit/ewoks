"""Saved workflows of each workflow schema version. A pull request that changes a
workflow that a final ewoks release saved must say why.

File name: `schema-<schema version>-<requirements>.<json|yaml|ows>`, a workflow with
this workflow schema version and these requirements.

`<requirements>` is the name of the package manager that generated the requirements,
for example `uv`. Older workflows have other names:

- `none`: no requirements. Saved by ewoks before 0.6.0.
- `requirements-txt`: a list of `pip freeze` lines. Saved by ewoks from 0.6.0 up to
  workflow schema 1.3.

ewoksorange before 6.0.0 does not save requirements in `.ows` files. For this
reason, `schema-1.2-requirements-txt.ows` has no requirements.

The "Save workflows" GitHub workflow saves the workflows of the latest schema
version with each package manager. See
https://ewokscore.readthedocs.io/en/stable/howtoguides/change_schema.html

The GitHub workflow runs this command with the python of an environment that the
package manager created with ewoks from PyPI:

.. code-block:: bash

    python -m ewoks.tests.requirements.saved_workflows --package-manager-name uv --output-dir saved
"""

import argparse
from pathlib import Path
from typing import Dict
from typing import List
from typing import Optional
from typing import Sequence

from ewokscore.graph.schema import LATEST_VERSION
from ewokscore.requirements import get_requirements
from packaging.version import Version

from ....bindings import convert_graph
from ....bindings import load_graph

SAVED_WORKFLOWS = Path(__file__).parent

_SUM_TASK = "ewokscore.tests.examples.tasks.sumtask.SumTask"

WORKFLOW = {
    "graph": {"id": "saved"},
    "nodes": [
        {
            "id": "sum1",
            "task_type": "class",
            "task_identifier": _SUM_TASK,
            "default_inputs": [{"name": "a", "value": 1}, {"name": "b", "value": 2}],
        },
        {
            "id": "sum2",
            "task_type": "class",
            "task_identifier": _SUM_TASK,
            "default_inputs": [{"name": "b", "value": 3}],
        },
    ],
    "links": [
        {
            "source": "sum1",
            "target": "sum2",
            "data_mapping": [{"source_output": "result", "target_input": "a"}],
        }
    ],
}
"""The saved workflow. Its result is 6. Orange cannot save conditional links."""


def saved_workflows() -> List[Path]:
    """Files of the saved workflows."""
    return sorted(
        path
        for path in SAVED_WORKFLOWS.iterdir()
        if path.suffix in (".json", ".yaml", ".ows")
    )


def workflow_files(manager_name: str) -> List[Path]:
    """Files of the workflows saved with a package manager for the latest schema
    version."""
    return [
        SAVED_WORKFLOWS / f"schema-{LATEST_VERSION}-{manager_name}.{extension}"
        for extension in ("json", "yaml", "ows")
    ]


def bootstrap_distributions(workflow: Path) -> Dict[str, str]:
    """Versions of the bootstrap distributions of a saved workflow."""
    graph = load_graph(workflow)
    if not graph.graph.graph.get("requirements"):
        return dict()
    bootstrap = get_requirements(graph).bootstrap
    return dict(bootstrap.distributions) if bootstrap else dict()


def saved_by(workflow: Path) -> Optional[Version]:
    """Version of ewoks that saved a workflow. `None` when the workflow does not
    say."""
    ewoks_version = bootstrap_distributions(workflow).get("ewoks")
    return Version(ewoks_version) if ewoks_version else None


def main(argv: Optional[Sequence[str]] = None) -> None:
    parser = argparse.ArgumentParser(
        description="Save workflows with the requirements of a package manager"
    )
    parser.add_argument("--package-manager-name", required=True)
    parser.add_argument("--output-dir", required=True, type=Path)
    args = parser.parse_args(argv)
    manager_name = args.package_manager_name

    args.output_dir.mkdir(parents=True, exist_ok=True)
    for filename in workflow_files(manager_name):
        destination = args.output_dir / filename.name
        convert_graph(WORKFLOW, destination, package_manager_name=manager_name)
        print(f"Saved {destination}")
