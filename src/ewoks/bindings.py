import datetime
import importlib.metadata
import logging
import os
import re
import shlex
import sys
from contextlib import contextmanager
from pathlib import Path
from typing import Any
from typing import Callable
from typing import Dict
from typing import Generator
from typing import List
from typing import Optional
from typing import Tuple
from typing import Union

from ewokscore import requirements as _requirements
from ewokscore.engine_interface import WorkflowEngine
from ewokscore.events.contexts import RawExecInfoType
from ewokscore.events.contexts import job_context
from ewokscore.graph import TaskGraph
from ewokscore.graph.inputs import graph_inputs_as_table
from ewokscore.graph.schema.model import EwoksGraph
from ewokscore.requirements.environment import Environment
from pydantic import ValidationError
from tabulate import tabulate

from . import _engines
from . import graph_cache
from .errors import AbortException

try:
    from ewoksjob.bindings import submit_graph as _submit_graph
    from ewoksjob.client.futures import FutureInterface
except ImportError:
    _submit_graph = None
    FutureInterface = Any

try:
    from pyicat_plus.client import defaults as icat_defaults
    from pyicat_plus.client.main import IcatClient
except ImportError:
    IcatClient = None
    icat_defaults = None


__all__ = ["execute_graph", "load_graph", "save_graph", "convert_graph", "submit_graph"]

logger = logging.getLogger(__name__)


def execute_graph(
    graph,
    engine: Optional[str] = None,
    inputs: Optional[List[dict]] = None,
    load_options: Optional[dict] = None,
    varinfo: Optional[dict] = None,
    execinfo: RawExecInfoType = None,
    task_options: Optional[dict] = None,
    outputs: Optional[List[dict]] = None,
    merge_outputs: Optional[bool] = True,
    environment: Optional[dict] = None,
    convert_destination: Optional[Any] = None,
    save_options: Optional[dict] = None,
    upload_parameters: Optional[dict] = None,
    **execute_options,
) -> Optional[dict]:
    with job_context(execinfo, engine=engine) as execinfo:
        with _upload_context(upload_parameters):
            if environment:
                environment = {k: str(v) for k, v in environment.items()}
                os.environ.update(environment)

            # Load the graph
            if load_options is None:
                load_options = dict()
            graph = load_graph(graph, inputs=inputs, **load_options)

            # Save the graph (with inputs)
            if convert_destination is not None:
                convert_graph(graph, convert_destination, save_options=save_options)

            # Execute the graph
            engine_api = _engines.get_execution_engine(engine)
            result = engine_api.execute_graph(
                graph,
                varinfo=varinfo,
                execinfo=execinfo,
                task_options=task_options,
                outputs=outputs,
                merge_outputs=merge_outputs,
                **execute_options,
            )

            return result


@contextmanager
def _upload_context(upload_parameters: Optional[dict]) -> Generator[None, None, None]:
    if upload_parameters is None:
        yield
        return

    if IcatClient is None:
        raise RuntimeError("requires the 'pyicat-plus' package")

    metadata = upload_parameters.setdefault("metadata", {})
    if "startDate" not in metadata:
        metadata["startDate"] = datetime.datetime.now().astimezone()

    yield

    # Only upload when no exception is raised.

    if "endDate" not in metadata:
        metadata["endDate"] = datetime.datetime.now().astimezone()

    metadata_urls = upload_parameters.pop(
        "metadata_urls", icat_defaults.METADATA_BROKERS
    )
    client = IcatClient(metadata_urls=metadata_urls)
    logger.info(
        "Upload processed dataset '%s' metadata to ICAT: %s",
        upload_parameters.get("dataset"),
        upload_parameters.get("path"),
    )
    client.store_processed_data(**upload_parameters)


def submit_graph(
    graph,
    _celery_options: Optional[dict] = None,
    resolve_graph_remotely: Optional[bool] = None,
    load_options: Optional[dict] = None,
    **options,
) -> FutureInterface:
    """Submit a workflow to be executed remotely.

    The client loads the workflow by default, for example from a file. With
    `resolve_graph_remotely`, the worker loads the workflow.

    :param graph: the workflow, in any representation that `load_graph` accepts.
    :param _celery_options: options of the celery `send_task`, for example `queue`.
    :param resolve_graph_remotely: load the workflow on the worker instead of on the
                                   client, for example a file that only the worker
                                   can read.
    :param load_options: options of `load_graph`.
    :param options: arguments of `execute_graph` on the worker.
    """
    if _submit_graph is None:
        raise RuntimeError("requires the 'ewoksjob' package")
    return _submit_graph(
        graph,
        _convert_graph=_load_graph,
        _celery_options=_celery_options,
        resolve_graph_remotely=resolve_graph_remotely,
        load_options=load_options,
        **options,
    )


def _load_graph(graph, load_options: Optional[dict] = None) -> dict:
    return convert_graph(
        graph, None, load_options=load_options, save_requirements=False
    )


@graph_cache.cache
def load_graph(
    graph: Any,
    inputs: Optional[List[dict]] = None,
    representation: Optional[str] = None,
    root_dir: Optional[Union[str, Path]] = None,
    root_module: Optional[str] = None,
    **load_options,
) -> TaskGraph:
    """Load a workflow.

    With load option `graph_cache_max_size > 0`, the workflow is cached in memory.
    When the source of the workflow changes, flush the cache with
    `graph_cache_max_size=0`.

    :param graph: the workflow, for example a file name or a dictionary.
    :param inputs: inputs to add to the workflow (see
                   `ewoksutils.task_utils.task_inputs`).
    :param representation: representation of `graph`. Default: derived from
                           `graph`.
    :param root_dir: directory of path-like workflow representations and of
                     sub-workflow task identifiers. Default: the current directory.
    :param root_module: python root module of module-like workflow representations
                        and of sub-workflow task identifiers.
    :param load_options: options of the engine that loads the workflow, and
                         `graph_cache_max_size`.
    """
    engine_api, representation = _engines.get_serialization_engine(
        graph, representation=representation
    )
    return engine_api.deserialize_graph(
        graph,
        inputs=inputs,
        representation=representation,
        root_dir=root_dir,
        root_module=root_module,
        **load_options,
    )


def save_graph(
    graph: TaskGraph,
    destination,
    representation: Optional[str] = None,
    **save_options,
) -> Union[str, dict]:
    engine_api, representation = _engines.get_serialization_engine(
        destination, representation=representation
    )
    return engine_api.serialize_graph(
        graph, destination, representation=representation, **save_options
    )


def convert_graph(
    source,
    destination,
    inputs: Optional[List[dict]] = None,
    load_options: Optional[dict] = None,
    save_options: Optional[dict] = None,
    save_requirements: bool = True,
    package_manager_name: Optional[str] = None,
    package_manager_command: Union[None, str, Tuple[str, ...]] = None,
    on_requirements: Optional[Callable[[Optional[str]], None]] = None,
) -> Union[str, dict]:
    """Convert a workflow to another representation.

    :param source: the workflow, in any representation that `load_graph` accepts.
    :param destination: where to save the workflow, for example a file name.
    :param inputs: inputs to add to the workflow (see
                   `ewoksutils.task_utils.task_inputs`).
    :param load_options: options of `load_graph`.
    :param save_options: options of `save_graph`.
    :param save_requirements: save the requirements of the current python
                              environment in the workflow.
    :param package_manager_name: package manager that generates the requirements.
                                 Default: the package manager of the current python
                                 environment.
    :param package_manager_command: command that runs the package manager, as
                                    arguments or as a string. In the string, quote
                                    like a POSIX shell, or escape spaces with a
                                    backslash on Windows. Requires
                                    `package_manager_name`.
    :param on_requirements: called with the name of the package manager that
                            generated the requirements, or `None` when they are
                            not saved.
    """
    if load_options is None:
        load_options = dict()
    if save_options is None:
        save_options = dict()
    graph = load_graph(source, inputs=inputs, **load_options)

    if save_requirements:
        if not package_manager_command:
            package_manager_command = tuple()
        elif isinstance(package_manager_command, str):
            package_manager_command = _split_command(package_manager_command)

        engine, _ = _engines.get_serialization_engine(
            destination, representation=save_options.get("representation")
        )
        manager_name = _requirements.add_requirements(
            graph,
            manager_name=package_manager_name,
            manager_command=package_manager_command,
            bootstrap=_bootstrap_distributions(engine),
        )
        logger.info("Requirements generated with the %r package manager", manager_name)
    else:
        manager_name = None
        logger.info("Requirements not saved")

    if on_requirements is not None:
        on_requirements(manager_name)

    return save_graph(graph, destination, **save_options)


def _bootstrap_distributions(engine: WorkflowEngine) -> Dict[str, str]:
    """Version of ewoks and of the distribution of the engine that saves a workflow."""
    distributions = {"ewoks": importlib.metadata.version("ewoks")}
    engine_distribution = _engines.get_engine_distribution(engine)
    if engine_distribution:
        name, version = engine_distribution
        distributions[name] = version
    return distributions


def show_graph(
    source,
    inputs: Optional[List[dict]] = None,
    load_options: Optional[dict] = None,
    original_source: Optional[str] = None,
    column_widths: Optional[Dict[str, Optional[int]]] = None,
) -> Union[str, dict]:
    if load_options is None:
        load_options = dict()
    graph = load_graph(source, inputs=inputs, **load_options)
    _print_graph(graph, column_widths=column_widths, original_source=original_source)


def _print_graph(
    graph: TaskGraph,
    column_widths: Optional[Dict[str, Optional[int]]] = None,
    original_source: Optional[str] = None,
) -> None:
    column_names, rows, metadata, footnotes = graph_inputs_as_table(
        graph, column_widths=column_widths
    )
    print()
    if original_source:
        print(f"Workflow: {original_source}")
    else:
        print("Workflow:")
    for key, value in metadata.items():
        label = key.replace("_", " ").capitalize()
        print(f"{label}: {value}")
    if rows:
        print(tabulate(rows, headers=column_names, tablefmt=_table_format()))
    else:
        print("No workflow input parameters detected!")
    for footnote in footnotes:
        print(footnote)


def install_graph(
    source,
    skip_prompt: bool = False,
    in_place: bool = False,
    env_name: Optional[str] = None,
    env_root: Optional[Union[str, Path]] = None,
    native_dirs: bool = False,
    python_version: Optional[str] = None,
    ensure_ewoks: bool = False,
    clean: bool = False,
    package_manager_name: Optional[str] = None,
    package_manager_command: Union[None, str, Tuple[str, ...]] = None,
    load_options: Optional[dict] = None,
) -> Environment:
    """Install the requirements of a workflow in a python environment.

    :param source: the workflow, in any format that `load_graph` accepts.
    :param skip_prompt: do not ask to confirm each installation and removal.
    :param in_place: install in the current python environment instead of in a new
                     environment.
    :param env_name: name of the environment. Default: the workflow identifier.
    :param env_root: directory that contains the environment. Default:
                     `~/.ewoks/envs`.
    :param native_dirs: let the package manager decide where the environment is
                        instead of `~/.ewoks/envs`. Ignored when `env_root` is
                        given.
    :param python_version: python version of the new environment. Default: the
                           python version of the requirements.
    :param ensure_ewoks: add ewoks when the requirements do not contain it.
    :param clean: remove the environment first when it exists. Without `clean`,
                  the requirements are installed in the existing environment.
    :param package_manager_name: package manager that installs the requirements.
                                 Default: the package manager that generated the
                                 requirements, when it is available.
    :param package_manager_command: command that runs the package manager, as
                                    arguments or as a string. In the string, quote
                                    like a POSIX shell, or escape spaces with a
                                    backslash on Windows. Requires
                                    `package_manager_name`.
    :param load_options: options of `load_graph`.
    :raises ValueError: `in_place` with an environment name, root or `clean`
    :raises AbortException: installation not confirmed
    """
    if in_place and (env_name or env_root or clean):
        raise ValueError(
            "Installing in the current python environment does not create an "
            "environment"
        )
    if load_options is None:
        load_options = dict()
    graph = load_graph(source, **load_options)

    requirements = _requirements.get_requirements(graph)

    if not in_place and env_name is None:
        env_name = _requirements.environment_name(graph)

    if not package_manager_command:
        package_manager_command = tuple()
    elif isinstance(package_manager_command, str):
        package_manager_command = _split_command(package_manager_command)

    return _requirements.install_requirements(
        requirements,
        env_name=env_name,
        env_root=env_root,
        native_dirs=native_dirs,
        manager_name=package_manager_name,
        manager_command=package_manager_command,
        python_version=python_version,
        extra_distributions=("ewoks",) if ensure_ewoks else tuple(),
        clean=clean,
        confirm=None if skip_prompt else _confirm_installation,
    )


def _confirm_installation(description: str) -> None:
    """
    :raises AbortException: installation not confirmed
    """
    answer = input(f"{description}\nDo you want to proceed (y/N)?")
    if answer.lower() not in ("y", "yes"):
        raise AbortException()


def _split_command(command: str) -> Tuple[str, ...]:
    if sys.platform == "win32":
        return tuple(_shlex_split(command))
    return tuple(shlex.split(command))


def _shlex_split(command: str) -> Tuple[str, ...]:
    r"""
    Split a string on spaces, but treat escaped spaces (\ ) as part of the token.
    """
    parts = re.split(r"(?<!\\) ", command)
    parts = [p.replace(r"\ ", " ") for p in parts]
    return tuple(p for p in parts if p)


def lint_graph(
    source: Any,
    inputs: Optional[List[dict]] = None,
    load_options: Optional[dict] = None,
    original_source: Optional[str] = None,
):
    if load_options is None:
        load_options = dict()
    graph = load_graph(source, inputs=inputs, **load_options)
    try:
        EwoksGraph(**graph.dump(representation="json_dict"))
    except ValidationError as e:
        print(f"Workflow {original_source or ''} has validation errors!")
        for line in str(e).split("\n"):
            print(f"    {line}")
    else:
        print(f"Workflow {original_source or ''} linted without errors!")


def draw_graph(
    source: Any,
    destination: Union[str, Path],
    inputs: Optional[List[dict]] = None,
    load_options: Optional[dict] = None,
) -> None:
    """Draw a workflow as an SVG image (requires the `ewoksdraw` package)."""
    try:
        from ewoksdraw import graph_to_svg
    except ImportError as e:
        if sys.version_info < (3, 10):
            raise RuntimeError(
                "ewoksdraw is only available for Python 3.10 and above."
            ) from e
        else:
            raise RuntimeError(
                "requires the 'ewoksdraw' package (pip install ewoks[draw])"
            ) from e
    if load_options is None:
        load_options = dict()
    graph = load_graph(source, inputs=inputs, **load_options)
    graph_to_svg(graph, destination)


def _table_format() -> str:
    """Return the fancy table format if the terminal can show it, else the ASCII one."""
    try:
        "╒═╤╕│╞╪╡├┼┤╘╧╛".encode(sys.stdout.encoding or "ascii")
    except UnicodeEncodeError:
        return "grid"
    if os.name == "posix" and not _locale_is_utf8():
        return "grid"
    return "fancy_grid"


def _locale_is_utf8() -> bool:
    """The terminal inherits the locale, which is POSIX when no variable is set.

    ``LC_CTYPE`` is ignored because Python sets it to ``C.UTF-8`` itself
    when the locale is POSIX.
    """
    # LC_ALL overrides LANG (POSIX).
    locale_name = os.environ.get("LC_ALL") or os.environ.get("LANG") or ""
    return "utf8" in locale_name.lower().replace("-", "")
