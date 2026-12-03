import shutil
import sys
from pathlib import Path
from typing import List

import pytest
from ewokscore.tests.requirements.conftest import env_root  # noqa: F401
from ewokscore.tests.requirements.conftest import fast_manager_case  # noqa: F401
from ewokscore.tests.requirements.conftest import isolated_home  # noqa: F401
from ewokscore.tests.requirements.conftest import package_manager_home  # noqa: F401

_SCRIPTS = Path(__file__).parents[2] / "_bootstrap"


@pytest.fixture(params=["sh", "pwsh", "powershell"])
def script(request: pytest.FixtureRequest) -> List[str]:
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
