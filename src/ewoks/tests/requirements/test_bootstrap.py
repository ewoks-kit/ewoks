"""Tests of the scripts that run `ewoks install` with only a package manager.

The workflows are saved by `ewoks convert`. A fake bootstrap environment is
prepared in advance so the scripts do not install anything: its python interpreter
runs the ewoks under test, which is not on the python package index. Except for
the tests marked `package_manager_install`, which install package managers and
ewoks from the internet.
"""

import importlib.metadata
import json
import os
import re
import shlex
import shutil
import subprocess
import sys
from pathlib import Path
from typing import Callable
from typing import Dict
from typing import List
from typing import Optional

import pytest
import yaml
from ewokscore.requirements._utils.advisories import COMPROMISED_CERTIFICATES
from ewokscore.tests.requirements.utils import PYTHON_MINOR_VERSION

from ...bindings import convert_graph
from ...bindings import load_graph
from ..utils import bootstrap_distributions

_SCRIPTS = Path(__file__).parents[2] / "_bootstrap"
_INSTALLABLE_MANAGERS = ["uv", "pixi", "poetry", "conda"]
_GRAPH_ID = "bootstrap"


@pytest.fixture(params=["sh", "pwsh", "powershell"])
def script(request) -> List[str]:
    """Command that runs a bootstrap script. `powershell` is Windows PowerShell 5.1."""
    if request.param == "sh":
        if sys.platform == "win32":
            pytest.skip("sh is not available on Windows")
        return ["sh", str(_SCRIPTS / "ewoks-install.sh")]
    if request.param == "powershell" and sys.platform != "win32":
        pytest.skip("Windows PowerShell is only available on Windows")
    powershell = shutil.which(request.param)
    if powershell is None:
        pytest.skip(f"{request.param} is not installed")
    return [
        powershell,
        "-NoProfile",
        "-ExecutionPolicy",
        "Bypass",
        "-File",
        str(_SCRIPTS / "ewoks-install.ps1"),
    ]


@pytest.fixture
def no_managers_env(tmp_path) -> Dict[str, str]:
    """Environment variables with a PATH that only provides python and the
    system tools, which can include package managers (see `_skip_if_installed`)."""
    if sys.platform == "win32":
        system_root = os.environ.get("SystemRoot", r"C:\Windows")
        directories = [
            os.path.dirname(sys.executable),
            os.path.join(system_root, "System32"),
            system_root,
            os.path.join(system_root, "System32", "WindowsPowerShell", "v1.0"),
        ]
    else:
        bin_dir = tmp_path / "python-bin"
        bin_dir.mkdir()
        for name in ("python3", f"python{PYTHON_MINOR_VERSION}"):
            _python_wrapper(bin_dir / name)
        directories = [str(bin_dir), "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
    path = os.pathsep.join(directories)
    env = {
        name: value
        for name, value in os.environ.items()
        if name not in ("VIRTUAL_ENV", "CONDA_PREFIX")
    }
    env["PATH"] = path
    return env


@pytest.fixture(scope="module")
def saved_workflow(tmp_path_factory) -> Callable[[str], Path]:
    """Workflow saved by `ewoks convert` in a format: json, yaml or ows. Every
    format is saved once because generating the requirements takes seconds."""
    directory = tmp_path_factory.mktemp("workflows")
    workflows: Dict[str, Path] = {}

    def get(workflow_format: str) -> Path:
        if workflow_format not in workflows:
            workflows[workflow_format] = _save_workflow(directory, workflow_format)
        return workflows[workflow_format]

    return get


@pytest.fixture
def workflow_format() -> str:
    """Format of the workflow: json, yaml or ows."""
    return "json"


@pytest.fixture
def workflow(saved_workflow, workflow_format) -> Path:
    """Workflow saved by `ewoks convert`."""
    return saved_workflow(workflow_format)


@pytest.fixture
def bootstrap_dir(tmp_path) -> Path:
    """Directory of the bootstrap environments, with a space like the home
    directory of some Windows users."""
    return tmp_path / "boot strap"


@pytest.fixture
def bootstrap_python(bootstrap_dir, workflow) -> Path:
    """Python interpreter of a fake pip-venv bootstrap environment of the workflow."""
    return _fake_bootstrap_environment(bootstrap_dir, workflow)


@pytest.fixture
def failing_install(tmp_path) -> List[str]:
    """Arguments that make `ewoks install` fail before it installs anything: the
    environment of the workflow is a directory that is not a python environment."""
    env_root = tmp_path / "envs"
    (env_root / _GRAPH_ID).mkdir(parents=True)
    return ["--yes", "--clean", "--env-root", str(env_root)]


def test_run_ewoks_install(
    script, workflow, bootstrap_dir, bootstrap_python, failing_install
):
    """The bootstrap environment of the ewoks version of the workflow runs
    `ewoks install` with the arguments that are not for the script. The command is
    printed before it runs and again before the summary of `ewoks install`."""
    arguments = [str(workflow), *_pip_venv_arguments(), *failing_install]

    result = _run(script, arguments, bootstrap_dir)

    assert "is not a python environment" in result.stderr
    command = _printed_command(result)
    assert str(bootstrap_python) in command
    assert command.endswith(f"-m ewoks install {' '.join(arguments)}")
    header, _ = result.stdout.split("Install failed for")
    assert "Bootstrap environment" in header
    assert f"Install: {command}" in header


def test_manager_command_with_spaces(
    script, workflow, bootstrap_dir, bootstrap_python, failing_install, tmp_path
):
    """The package manager command is quoted like the one of `ewoks install`."""
    if script[0] != "sh":
        pytest.skip("PowerShell splits the command like `ewoks install` on Windows")
    python = tmp_path / "python bin" / "python"
    python.parent.mkdir()
    _python_wrapper(python)
    arguments = [
        str(workflow),
        "--package-manager-name",
        "pip-venv",
        "--package-manager-command",
        shlex.quote(str(python)),
    ]

    result = _run(script, [*arguments, *failing_install], bootstrap_dir)

    assert "@python=" in _printed_command(result)


def test_installed_manager_with_spaces(
    workflow, no_managers_env, bootstrap_dir, failing_install
):
    """The package manager installed by the script is passed to `ewoks install`
    quoted for the shell."""
    _skip_if_installed("uv", no_managers_env)
    if sys.platform == "win32":
        pytest.skip("sh is not available on Windows")
    uv = bootstrap_dir / "package-managers" / "uv" / "bin" / "uv"
    uv.parent.mkdir(parents=True)
    uv.write_text("#!/bin/sh\nexit 1\n")
    uv.chmod(0o755)
    _fake_bootstrap_environment(bootstrap_dir, workflow, manager="uv")

    result = _run(
        ["sh", str(_SCRIPTS / "ewoks-install.sh")],
        [str(workflow), "--package-manager-name", "uv", *failing_install],
        bootstrap_dir,
        env=no_managers_env,
    )

    command = shlex.split(_printed_command(result))
    manager_command = command[command.index("--package-manager-command") + 1]
    assert shlex.split(manager_command) == [str(uv)]


def test_native_dirs(
    script, workflow, bootstrap_dir, bootstrap_python, failing_install
):
    """With `--native-dirs` the bootstrap environment is where the package manager
    creates environments, which is the current directory for pip-venv, and
    `ewoks install` gets the flag."""
    arguments = [str(workflow), *_pip_venv_arguments(), "--native-dirs"]

    result = _run(
        script, [*arguments, *failing_install], None, cwd=bootstrap_dir / "pip-venv"
    )

    command = _printed_command(result)
    assert str(bootstrap_python) in command
    assert "--native-dirs" in command


def test_allow_insecure(
    script, workflow, bootstrap_dir, bootstrap_python, failing_install
):
    """`ewoks install` gets the flag."""
    arguments = [str(workflow), *_pip_venv_arguments(), "--allow-insecure"]

    result = _run(script, [*arguments, *failing_install], bootstrap_dir)

    assert "--allow-insecure" in _printed_command(result)


@pytest.mark.parametrize(
    "manager, version, certificate, insecure",
    [
        ("pixi", "pixi 0.82.0", "", True),
        ("pixi", "pixi 0.100.0", "", False),
        ("conda", "", COMPROMISED_CERTIFICATES[0], True),
        ("conda", "", COMPROMISED_CERTIFICATES[1], True),
        ("conda", "", "secure", False),
    ],
    ids=["pixi-old", "pixi-new", "emsign", "aaa", "secure"],
)
@pytest.mark.parametrize("allow", [False, True])
def test_insecure_manager(
    script,
    workflow,
    bootstrap_dir,
    tmp_path,
    manager,
    version,
    certificate,
    insecure,
    allow,
):
    """The script stops before it creates the bootstrap environment, or only warns."""
    if " " in sys.executable or " " in str(tmp_path):
        pytest.skip("the package manager command is split on spaces")
    certificates = tmp_path / "cacert.pem"
    certificates.write_text(f"-----BEGIN CERTIFICATE-----\n{certificate}\n")
    fake_manager = tmp_path / "manager.py"
    fake_manager.write_text(
        "import sys\n"
        f"if '--version' in sys.argv: print({version!r})\n"
        "elif 'info' in sys.argv: print('{}')\n"
        f"elif 'config' in sys.argv: print('ssl_verify:', {str(certificates)!r})\n"
        "else: sys.exit(1)\n"
    )
    arguments = [
        str(workflow),
        "--package-manager-name",
        manager,
        "--package-manager-command",
        f"{sys.executable} {fake_manager}",
    ]
    if allow:
        arguments.append("--allow-insecure")

    result = _run(script, arguments, bootstrap_dir)

    assert result.returncode != 0
    stderr = _error_text(result.stderr)
    assert ("trusts compromised certificates" in stderr) == insecure
    stopped = "Create the bootstrap environment" not in stderr
    assert stopped == (insecure and not allow)


@pytest.mark.parametrize("after_workflow", [False, True])
def test_help(script, workflow, bootstrap_dir, bootstrap_python, after_workflow):
    """The help after the workflow is the help of `ewoks install`."""
    arguments = [str(workflow), *_pip_venv_arguments()]
    if after_workflow:
        arguments.append("--help")
    else:
        arguments.insert(0, "--help")

    result = _run(script, arguments, bootstrap_dir)

    assert result.returncode == 0
    assert ("--env-root" in result.stdout) == after_workflow


def test_relative_workflow(
    script, workflow, bootstrap_dir, bootstrap_python, failing_install
):
    """`ewoks install` gets the absolute path of the workflow."""
    result = _run(
        script,
        [workflow.name, *_pip_venv_arguments(), *failing_install],
        bootstrap_dir,
        cwd=workflow.parent,
    )

    command = _printed_command(result).replace("'", "")
    assert f"-m ewoks install {workflow}" in command


def test_python_without_venv(script, workflow, bootstrap_dir, tmp_path):
    """pip-venv needs a python interpreter that can create virtual environments."""
    if sys.platform == "win32":
        pytest.skip("the fake python is a POSIX shell script")
    python = tmp_path / "python"
    python.write_text(
        '#!/bin/sh\ncase "$*" in *ensurepip*) exit 1 ;; esac\n'
        f'exec "{sys.executable}" "$@"\n'
    )
    python.chmod(0o755)
    arguments = [
        str(workflow),
        "--package-manager-name",
        "pip-venv",
        "--package-manager-command",
        str(python),
    ]

    result = _run(script, arguments, bootstrap_dir)

    assert result.returncode != 0
    assert "cannot create virtual environments" in result.stderr


def test_no_workflow(script, bootstrap_dir):
    result = _run(script, ["--test", "demo"], bootstrap_dir)

    assert result.returncode != 0
    assert "provide the file of the workflow" in result.stderr


@pytest.mark.parametrize(
    "arguments, error",
    [
        (
            ["--package-manager-name", "unknown"],
            "package manager 'unknown' is not supported: use uv, pixi, conda, poetry "
            "or pip-venv",
        ),
        (
            ["--install-package-manager"],
            "--install-package-manager requires --package-manager-name",
        ),
        (
            ["--install-package-manager=uv"],
            "--install-package-manager takes no value (see --package-manager-name)",
        ),
    ],
)
def test_argument_error(script, workflow, bootstrap_dir, arguments, error):
    result = _run(script, [str(workflow), *arguments], bootstrap_dir)

    assert result.returncode != 0
    assert error in _error_text(result.stderr)


@pytest.mark.parametrize("manager", _INSTALLABLE_MANAGERS)
def test_native_bootstrap_environment(
    script, workflow, failing_install, manager, tmp_path
):
    """With `--native-dirs` the package manager decides where the bootstrap
    environment is, like for `ewoks install --native-dirs`. The isolated home
    directory of the tests configures conda and poetry."""
    if not shutil.which(manager):
        pytest.skip(f"{manager} is not installed")
    root = {
        "conda": Path(os.environ["CONDA_ENVS_DIRS"]),
        "poetry": Path(os.environ["POETRY_VIRTUALENVS_PATH"]),
    }.get(manager, tmp_path)
    arguments = [
        "--native-dirs",
        "--bootstrap-requirement",
        "pip",
        str(workflow),
        "--package-manager-name",
        manager,
        *failing_install,
    ]

    result = _run(script, arguments, None, timeout=1800, cwd=tmp_path)

    command = _printed_command(result)
    assert str(root) in command.split(" -m ewoks install ")[0]
    assert "--native-dirs" in command


def test_manager_not_installed(script, workflow, no_managers_env, bootstrap_dir):
    _skip_if_installed("pixi", no_managers_env)

    result = _run(
        script,
        [str(workflow), "--package-manager-name", "pixi"],
        bootstrap_dir,
        env=no_managers_env,
    )

    assert result.returncode != 0
    assert "pixi is not installed (see --install-package-manager)" in result.stderr


@pytest.mark.parametrize("select", [True, False])
def test_print_manager(
    script,
    workflow,
    no_managers_env,
    bootstrap_dir,
    bootstrap_python,
    failing_install,
    select,
):
    """The script prints the package manager and why it uses it, and passes it to
    `ewoks install`."""
    for name in ("uv", "pixi", "conda", "poetry"):
        _skip_if_installed(name, no_managers_env)
    arguments = [str(workflow), *failing_install]
    if select:
        arguments += ["--package-manager-name", "pip-venv"]

    result = _run(script, arguments, bootstrap_dir, env=no_managers_env)

    if select:
        reason = "--package-manager-name"
    else:
        reason = "uv, pixi, conda and poetry are not installed"
    assert f"Package manager: pip-venv ({reason})" in result.stderr
    assert "--package-manager-name pip-venv" in _printed_command(result)


def test_install_conda_in_directory_with_spaces(
    script, workflow, no_managers_env, bootstrap_dir
):
    _skip_if_installed("conda", no_managers_env)

    result = _run(
        script,
        [
            "--install-package-manager",
            str(workflow),
            "--package-manager-name",
            "conda",
        ],
        bootstrap_dir,
        env=no_managers_env,
    )

    assert result.returncode != 0
    assert "Miniforge cannot be installed in a directory with spaces" in result.stderr
    assert "Install conda in" not in result.stderr


@pytest.mark.package_manager_install
@pytest.mark.parametrize("manager", ["pip-venv", *_INSTALLABLE_MANAGERS])
def test_install_prerelease(script, workflow, bootstrap_dir, failing_install, manager):
    """The bootstrap environment can have a pre-release that requires another
    pre-release: ewoks 7.0.0rc2 requires ewoksutils>=2.0.0rc1."""
    if manager == "conda":
        # Miniforge cannot be installed in a directory with spaces
        bootstrap_dir = bootstrap_dir.with_name("bootstrap")
    arguments = [
        "--install-package-manager",
        "--bootstrap-requirement",
        "ewoks==7.0.0rc2",
        str(workflow),
        "--package-manager-name",
        manager,
        # No secure pip exists for Python 3.8 and 3.9
        "--allow-insecure",
        *failing_install,
    ]

    result = _run(script, arguments, bootstrap_dir, timeout=1800)

    assert "is not a python environment" in result.stderr, result.stderr


@pytest.mark.package_manager_install
@pytest.mark.parametrize("manager", _INSTALLABLE_MANAGERS)
def test_install_manager(
    script, workflow, no_managers_env, bootstrap_dir, failing_install, manager
):
    """The package manager is installed in the bootstrap directory, used again
    by the next run and passed to `ewoks install`."""
    _skip_if_installed(manager, no_managers_env)
    if manager == "conda":
        # Miniforge cannot be installed in a directory with spaces
        bootstrap_dir = bootstrap_dir.with_name("bootstrap")
    arguments = [
        "--bootstrap-requirement",
        "ewoks",
        str(workflow),
        "--package-manager-name",
        manager,
        *failing_install,
    ]

    result = _run(
        script,
        ["--install-package-manager", *arguments],
        bootstrap_dir,
        env=no_managers_env,
        timeout=1800,
    )

    assert f"Install {manager} in" in result.stderr
    manager_dir = bootstrap_dir / "package-managers" / manager
    command = _printed_command(result)
    if sys.platform == "win32":
        # `ewoks install` splits the command on spaces that are not escaped
        assert str(manager_dir).replace(" ", "\\ ") in command
    else:
        assert str(manager_dir) in command

    result = _run(script, arguments, bootstrap_dir, env=no_managers_env)

    assert f"Install {manager} in" not in result.stderr
    assert _printed_command(result) == command


@pytest.mark.parametrize("workflow_format", ["json", "yaml", "ows"])
def test_requirements_of_any_format(
    script, workflow, bootstrap_dir, bootstrap_python, failing_install
):
    """The bootstrap environment of the bootstrap distributions of the workflow is
    used, whatever the format of the workflow."""
    result = _run(
        script,
        [str(workflow), *_pip_venv_arguments(), *failing_install],
        bootstrap_dir,
    )

    assert "Install ewoks" not in result.stderr
    assert str(bootstrap_python) in _printed_command(result)


@pytest.mark.parametrize("workflow_format", ["json", "yaml", "ows"])
@pytest.mark.parametrize("schema_version", ["1.4", "1.5"])
def test_requirements_of_any_schema(
    script, bootstrap_dir, failing_install, tmp_path, workflow_format, schema_version
):
    """The bootstrap distributions and the python version are found in each graph
    schema that has them."""
    names = ["ewoks"]
    if workflow_format == "ows":
        pytest.importorskip("ewoksorange")
        names.append("ewoksorange")
    distributions = {name: importlib.metadata.version(name) for name in names}
    installed = [{"name": "mypackage", "version": "1.0", "git": {"commit": "123"}}]
    python = {"version": f"{PYTHON_MINOR_VERSION}.1"}
    if schema_version == "1.4":
        requirements = {
            "bootstrap": {"distributions": distributions},
            "python": python,
            "distributions": installed,
        }
    else:
        python.update(distributions=installed, bootstrap=distributions)
        requirements = {"python": python}
    attributes = {"schema_version": schema_version, "requirements": requirements}
    if workflow_format == "ows":
        content = f"<scheme><ewoks_graph_attrs>{json.dumps(attributes)}</ewoks_graph_attrs></scheme>"
    elif workflow_format == "yaml":
        content = yaml.safe_dump({"graph": attributes}, sort_keys=False)
    else:
        content = json.dumps({"graph": attributes})
    workflow = tmp_path / f"workflow.{workflow_format}"
    workflow.write_text(content)
    python_executable = _fake_environment(bootstrap_dir, distributions)

    result = _run(
        script,
        [str(workflow), "--package-manager-name", "pip-venv", *failing_install],
        bootstrap_dir,
    )

    assert "Install ewoks" not in result.stderr
    assert str(python_executable) in _printed_command(result)


@pytest.mark.parametrize(
    "requirement, uv_version, prerelease",
    [
        ("ewoks==7.0.0rc2", "0.11.0", True),
        ("ewoks==7.0.0rc2", "0.12.0", False),
        ("ewoks==7.0.0", "0.11.0", False),
    ],
)
def test_uv_prerelease(
    script, workflow, bootstrap_dir, tmp_path, requirement, uv_version, prerelease
):
    """uv before 0.12.0 installs pre-releases when a bootstrap requirement is a
    pre-release. `test_install_prerelease` cannot test this with uv 0.12.0 or later."""
    if sys.platform == "win32":
        pytest.skip("the fake uv is a POSIX shell script")
    arguments_file = tmp_path / "uv-pip-arguments"
    uv = tmp_path / "bin" / "uv"
    uv.parent.mkdir()
    uv.write_text(
        "#!/bin/sh\n"
        f'if [ "$1" = --version ]; then echo "uv {uv_version} (fake)"; exit 0; fi\n'
        'if [ "$1" = venv ]; then\n'
        "    for location; do :; done\n"
        '    mkdir -p "$location/bin"\n'
        f'    printf \'#!/bin/sh\\nexec "{sys.executable}" "$@"\\n\' >"$location/bin/python"\n'
        '    chmod +x "$location/bin/python"\n'
        "    exit 0\n"
        "fi\n"
        f'echo "$@" >"{arguments_file}"\n'
        "exit 1\n"
    )
    uv.chmod(0o755)
    env = {**os.environ, "PATH": f"{uv.parent}{os.pathsep}{os.environ['PATH']}"}

    _run(
        script,
        [
            "--bootstrap-requirement",
            requirement,
            str(workflow),
            "--package-manager-name",
            "uv",
        ],
        bootstrap_dir,
        env=env,
    )

    assert ("--prerelease=allow" in arguments_file.read_text()) == prerelease


def _skip_if_installed(manager: str, env: Dict[str, str]) -> None:
    """Skip a test that needs a package manager to be missing from the PATH."""
    if shutil.which(manager, path=env["PATH"]):
        pytest.skip(f"{manager} is installed in a system directory")


def _fake_bootstrap_environment(
    root: Path, workflow: Path, manager: str = "pip-venv"
) -> Path:
    """Bootstrap environment of a workflow, as the scripts cache it, whose python
    interpreter is the one of the tests. The scripts find the ewoks under test
    installed in it, so they do not install anything. Returns the python
    interpreter."""
    requirements = load_graph(str(workflow)).graph.graph["requirements"]
    return _fake_environment(root, bootstrap_distributions(requirements), manager)


def _fake_environment(
    root: Path, distributions: Dict[str, str], manager: str = "pip-venv"
) -> Path:
    """Fake bootstrap environment with these distributions. Returns the python
    interpreter."""
    if sys.platform == "win32":
        pytest.skip("the fake bootstrap environment is a POSIX shell script")
    pinned = "@".join(
        f"{name}={version}" for name, version in sorted(distributions.items())
    )
    name = f"{pinned}@python={PYTHON_MINOR_VERSION}"
    python = root / manager / name / "bin" / "python"
    python.parent.mkdir(parents=True)
    _python_wrapper(python)
    return python


def _python_wrapper(path: Path) -> None:
    """POSIX shell script that runs the python interpreter of the tests."""
    with open(path, "w", encoding="utf-8") as fh:
        fh.write(f'#!/bin/sh\nexec "{sys.executable}" "$@"\n')
    path.chmod(0o755)


def _save_workflow(directory: Path, workflow_format: str) -> Path:
    """Workflow saved by `ewoks convert` with its requirements."""
    if workflow_format == "ows":
        pytest.importorskip("ewoksorange")
    filename = directory / f"workflow.{workflow_format}"
    convert_graph(
        {"graph": {"id": _GRAPH_ID}, "nodes": [], "links": []},
        str(filename),
        package_manager_name="pip-venv",
        package_manager_command=(sys.executable,),
    )
    return filename


def _pip_venv_arguments() -> List[str]:
    return [
        "--package-manager-name",
        "pip-venv",
        "--package-manager-command",
        sys.executable,
    ]


def _error_text(stderr: str) -> str:
    """Error message without the colors and the line wrapping of PowerShell."""
    stderr = re.sub(r"\x1b\[[0-9;]*m", "", stderr)
    return " ".join(stderr.replace("|", " ").split())


def _printed_command(result: "subprocess.CompletedProcess[str]") -> str:
    """`ewoks install` command that a script printed before running it."""
    prefix = "ewoks-install: Run "
    for line in result.stderr.splitlines():
        if line.startswith(prefix):
            return line[len(prefix) :]
    raise AssertionError(f"no command printed:\n{result.stderr}")


def _run(
    script: List[str],
    arguments: List[str],
    bootstrap_dir: Optional[Path],
    env: Optional[Dict[str, str]] = None,
    timeout: float = 300,
    cwd: Optional[Path] = None,
) -> "subprocess.CompletedProcess[str]":
    if bootstrap_dir is not None:
        arguments = ["--bootstrap-dir", str(bootstrap_dir), *arguments]
    return subprocess.run(  # noqa: S603 - Script under test
        [*script, *arguments],
        capture_output=True,
        text=True,
        env=env,
        cwd=cwd,
        stdin=subprocess.DEVNULL,
        timeout=timeout,
    )
