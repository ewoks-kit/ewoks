# Install the python environment of an ewoks workflow with only a package
# manager. For example
#
#   & ([scriptblock]::Create((irm https://ewoks.readthedocs.io/en/stable/ewoks-install.ps1))) --package-manager-name uv demo.json
#
# or download the script first
#
#   irm https://ewoks.readthedocs.io/en/stable/ewoks-install.ps1 -OutFile ewoks-install.ps1
#   powershell -ExecutionPolicy Bypass -File ewoks-install.ps1 --package-manager-name uv demo.json
#
# Steps (see `Invoke-EwoksInstall` at the end), like ewoks-install.sh:
#
#   1. Split the arguments in options of this script and arguments of `ewoks install`.
#   2. Select the package manager.
#   3. Read the bootstrap distributions and python version from the workflow requirements.
#   4. Create a bootstrap environment with those distributions, unless it exists.
#   5. Run `ewoks install` in the bootstrap environment.
#
# The bootstrap environments are cached in ~/.ewoks/bootstrap/<manager>/<name>
# where the name is, for example, `ewoks=7.0.0@ewokscore=5.1.0@python=3.12`.
# With --native-dirs the package manager decides where they are cached.
#
# Errors are thrown instead of calling `exit`, which would close the PowerShell
# session that runs the script block. Native commands run with the "Continue"
# error action: Windows PowerShell 5.1 turns their stderr into errors.

$ErrorActionPreference = "Stop"

$usage = @'
Usage: ewoks-install.ps1 [OPTIONS] WORKFLOW [ARGS ...]

Install the python environment of an ewoks workflow with only a package
manager:

  1. Create a bootstrap environment with ewoks and the engine that saved
     the workflow.
  2. Run 'ewoks install WORKFLOW ARGS' in the bootstrap environment.

WORKFLOW is the first argument that is an existing file. ARGS are the
arguments of 'ewoks install', for example --yes. OPTIONS and ARGS can be in
any order.

Options of this script:
  --bootstrap-requirement REQ
                           Install REQ in the bootstrap environment instead of
                           the bootstrap packages of the workflow, for example
                           'ewoks>=7' or a wheel file. Repeat it for more
                           packages, for example ewoksorange.
  --bootstrap-dir DIR      Directory of the bootstrap environments.
                           Default: ~/.ewoks/bootstrap
  --install-package-manager
                           A flag without a value. Install the package manager
                           in DIR/package-managers when it is not installed,
                           also with --native-dirs.
                           Requires --package-manager-name.
  -h, --help               Show this help. After WORKFLOW: show the help of
                           'ewoks install'.

Options of this script and of 'ewoks install':
  --package-manager-name NAME
                           Package manager of the bootstrap environment and of
                           the workflow environment: uv, pixi, conda, poetry
                           or pip-venv. Default: the first installed of uv,
                           pixi, conda and poetry, else pip-venv.
  --package-manager-command COMMAND
                           Command that runs the package manager, for example
                           'python3.12' for pip-venv.
                           Requires --package-manager-name.
  --native-dirs            A flag without a value. Create the environments
                           where the package manager creates them by default
                           instead of in ~/.ewoks: a named environment for
                           conda and a directory in the current directory for
                           the other package managers. --bootstrap-dir has
                           precedence for the bootstrap environment.
  --allow-insecure         A flag without a value. Only warn when a package
                           manager has a known security problem, instead of
                           stopping.
'@

$onWindows = ($PSVersionTable.PSEdition -eq "Desktop") -or $IsWindows

# =============================================================================
# Helpers
# =============================================================================

function Write-Info([string]$message) {
    [Console]::Error.WriteLine("ewoks-install: $message")
}

# Argument quoted for PowerShell when needed
function Format-Argument([string]$argument) {
    if ($argument -match '^[A-Za-z0-9_./=:+\\-]+$') {
        return $argument
    }
    return "'" + $argument.Replace("'", "''") + "'"
}

# Arguments quoted for PowerShell and joined with spaces
function Format-Arguments([string[]]$arguments) {
    return @($arguments | ForEach-Object { Format-Argument $_ }) -join " "
}

function Test-Command([string]$name) {
    return [bool](Get-Command $name -CommandType Application -ErrorAction SilentlyContinue)
}

# Run a native command with its output on stderr instead of in the pipeline
function Invoke-Native([string[]]$command) {
    $ErrorActionPreference = "Continue"
    $arguments = @()
    if ($command.Count -gt 1) {
        $arguments = $command[1..($command.Count - 1)]
    }
    & $command[0] @arguments 2>&1 | ForEach-Object { [Console]::Error.WriteLine($_) }
    if ($LASTEXITCODE -ne 0) {
        throw "command failed: $($command -join ' ')"
    }
}

# Run a native command with additional environment variables
function Invoke-NativeWithEnv([hashtable]$variables, [string[]]$command) {
    Invoke-WithEnv $variables { Invoke-Native $command }
}

# Run a script block with additional environment variables
function Invoke-WithEnv([hashtable]$variables, [scriptblock]$block) {
    $previous = @{}
    foreach ($name in $variables.Keys) {
        $previous[$name] = [Environment]::GetEnvironmentVariable($name)
        Set-EnvironmentVariable $name $variables[$name]
    }
    try {
        & $block
    } finally {
        foreach ($name in $variables.Keys) {
            Set-EnvironmentVariable $name $previous[$name]
        }
    }
}

# Set an environment variable, or remove it when the value is $null.
# [Environment]::SetEnvironmentVariable gets "" for $null, which PowerShell 7 keeps.
function Set-EnvironmentVariable([string]$name, [object]$value) {
    if ($null -eq $value) {
        Remove-Item -LiteralPath "Env:$name" -ErrorAction SilentlyContinue
    } else {
        Set-Item -LiteralPath "Env:$name" -Value $value
    }
}

# Output of a native command
function Get-NativeOutput([string[]]$command) {
    $ErrorActionPreference = "Continue"
    $arguments = @()
    if ($command.Count -gt 1) {
        $arguments = $command[1..($command.Count - 1)]
    }
    $output = & $command[0] @arguments
    if ($LASTEXITCODE -ne 0) {
        throw "command failed: $($command -join ' ')"
    }
    return "$output".Trim()
}

# Output of a native command, or $null when it fails
function Get-NativeOutputOrNull([string[]]$command) {
    $ErrorActionPreference = "Continue"
    $arguments = @()
    if ($command.Count -gt 1) {
        $arguments = $command[1..($command.Count - 1)]
    }
    $output = & $command[0] @arguments 2>$null
    if ($LASTEXITCODE -ne 0) {
        return $null
    }
    return "$output".Trim()
}

# Python interpreter with this major.minor version, or the default one
function Find-Python([string]$majorMinor) {
    $ErrorActionPreference = "Continue"
    if ($onWindows) {
        # The python of the PATH, like the one of an active environment, when it has this version
        if ($majorMinor -and (Test-Command "python")) {
            try {
                $pathMajorMinor = Get-PythonMajorMinor @("python")
            } catch {
                $pathMajorMinor = ""
            }
            if ($pathMajorMinor -eq $majorMinor) {
                return @("python")
            }
        }
        if (Test-Command "py") {
            if ($majorMinor) {
                & py "-$majorMinor" -c "pass" 2>$null | Out-Null
                if ($LASTEXITCODE -eq 0) {
                    return @("py", "-$majorMinor")
                }
                Write-Info "Warning: python $majorMinor of the workflow is not found: using py -3"
            }
            return @("py", "-3")
        }
    } elseif ($majorMinor -and (Test-Command "python$majorMinor")) {
        return @("python$majorMinor")
    } elseif (Test-Command "python3") {
        if ($majorMinor) { Write-Info "Warning: python$majorMinor of the workflow is not found: using python3" }
        return @("python3")
    }
    if (Test-Command "python") {
        if ($majorMinor) { Write-Info "Warning: python $majorMinor of the workflow is not found: using python" }
        return @("python")
    }
    throw "no python interpreter found (see --package-manager-name uv --install-package-manager)"
}

# major.minor version of a python interpreter
function Get-PythonMajorMinor([string[]]$python) {
    return Get-NativeOutput ($python + @("-c", 'import sys; print(''%d.%d'' % sys.version_info[:2])'))
}

# Version of an installed distribution, or nothing when it is not installed
function Get-DistributionVersion([string]$python, [string]$name) {
    $ErrorActionPreference = "Continue"
    try {
        return "$(& $python -c 'import importlib.metadata as m, sys; print(m.version(sys.argv[1]))' $name 2>$null)".Trim()
    } catch {
        return ""
    }
}

# =============================================================================
# Workflow requirements
# =============================================================================

# Versions of the bootstrap distributions of a workflow file, by name
function Get-BootstrapItems([string]$content) {
    $items = Get-RequirementItems $content "python.bootstrap"
    if ($items.Count -eq 0) {
        # Before graph schema 1.5
        $items = Get-RequirementItems $content "bootstrap.distributions"
    }
    return ,$items
}

# Items of the object at a key path of the requirements of a workflow file, for
# example python or python.bootstrap, sorted by key. The requirements are JSON, which
# can be embedded in another format like the XML of .ows files, or YAML.
function Get-RequirementItems([string]$content, [string]$path) {
    $items = Get-JsonRequirementItems $content $path
    if ($items.Count -eq 0) {
        $items = Get-YamlRequirementItems $content $path
    }
    return ,$items
}

function New-Items {
    return ,([System.Collections.Generic.SortedDictionary[string, string]]::new([StringComparer]::Ordinal))
}

# Items in JSON without a JSON parser: the ones before the first nested object. For
# example `python.bootstrap` in
#
#   "python": {"version": "3.12.1", "bootstrap": {"ewoks": "7.0.0", "ewokscore": "5.1.0"}}
function Get-JsonRequirementItems([string]$content, [string]$path) {
    $q = "[""']"
    $pattern = ($path.Split(".") | ForEach-Object { "$q$_$q\s*:\s*\{" }) -join "[\s\S]*"
    $items = New-Items
    # With the quotes that XML escapes
    $found = [regex]::Matches($content.Replace("&quot;", '"'), "$pattern([^{}]*)[{}]")
    if ($found.Count -eq 0) {
        return ,$items
    }
    $members = $found[$found.Count - 1].Groups[1].Value
    foreach ($pair in [regex]::Matches($members, "$q([^""']*)$q\s*:\s*$q([^""']*)$q")) {
        $items[$pair.Groups[1].Value] = $pair.Groups[2].Value
    }
    return ,$items
}

# Items in YAML without a YAML parser: the `key: value` lines whose parent key path
# ends with requirements.<path>
function Get-YamlRequirementItems([string]$content, [string]$path) {
    $wanted = "requirements.$path"
    $indents = New-Object System.Collections.Generic.List[int]
    $keys = New-Object System.Collections.Generic.List[string]
    $items = New-Items
    foreach ($line in ($content -split "\r?\n")) {
        if ($line -match '^\s*(#|$)') {
            continue
        }
        # The dash of a list item belongs to the indentation of its first key
        $match = [regex]::Match($line, '^([ -]*)([A-Za-z0-9_.-]+):\s*(.*)$')
        if (-not $match.Success) {
            continue
        }
        # Key path of this line, from the keys of the lines with less indentation
        $indent = $match.Groups[1].Length
        while ($indents.Count -gt 0 -and $indents[$indents.Count - 1] -ge $indent) {
            $indents.RemoveAt($indents.Count - 1)
            $keys.RemoveAt($keys.Count - 1)
        }
        $indents.Add($indent)
        $keys.Add($match.Groups[2].Value)
        $parent = $keys.GetRange(0, $keys.Count - 1) -join "."
        $value = $match.Groups[3].Value
        if ($value -and (($parent -eq $wanted) -or $parent.EndsWith(".$wanted"))) {
            $items[$match.Groups[2].Value] = $value -replace "^[""']|[""']$", ""
        }
    }
    return ,$items
}

# =============================================================================
# Package managers
# =============================================================================

# Arguments of a '--package-manager-command' argument, split like `ewoks install` does
function Split-Command([string]$command) {
    if ($onWindows) {
        # Spaces escaped with a backslash are part of an argument
        return @([regex]::Split($command, '(?<!\\) ') | ForEach-Object { $_.Replace('\ ', ' ') } | Where-Object { $_ })
    }
    return @($command -split '\s+' | Where-Object { $_ })
}

# Executable as a '--package-manager-command' argument, quoted like `ewoks install`
# expects it
function Format-Command([string]$executable) {
    if ($onWindows) {
        return $executable.Replace(" ", "\ ")
    }
    if ($executable -match '^[A-Za-z0-9_./=:@%+,-]+$') {
        return $executable
    }
    return "'" + $executable.Replace("'", "'\''") + "'"
}

# Executable of a package manager installed in a directory by this script
function Get-ManagerExecutable([string]$manager, [string]$directory) {
    $suffix = ""
    if ($onWindows) { $suffix = ".exe" }
    if ($manager -eq "conda") {
        if ($onWindows) { return Join-Path (Join-Path $directory "Scripts") "conda.exe" }
        return Join-Path (Join-Path $directory "bin") "conda"
    }
    return Join-Path (Join-Path $directory "bin") "$manager$suffix"
}

# Install a package manager in a directory with its official installer
function Install-Manager([string]$manager, [string]$directory) {
    if ($manager -eq "conda" -and $directory.Contains(" ")) {
        throw "Miniforge cannot be installed in a directory with spaces: $directory (see --bootstrap-dir)"
    }
    Write-Info "Install $manager in $directory"
    if (Test-Path -LiteralPath $directory) {
        Remove-Item -LiteralPath $directory -Recurse -Force
    }
    New-Item -ItemType Directory -Path (Split-Path -Parent $directory) -Force | Out-Null
    # The PowerShell installers of uv and pixi only install Windows binaries
    # and exit their PowerShell session. Without `PSModulePath` the session of an
    # installer finds its own modules: Windows PowerShell 5.1 cannot load the
    # modules of PowerShell 7 when it is started from it.
    if ($onWindows) {
        $suffix = ".ps1"
        $runInstaller = @((Get-Process -Id $PID).Path, "-NoProfile", "-ExecutionPolicy", "Bypass", "-File")
    } else {
        $suffix = ".sh"
        $runInstaller = @("sh")
    }
    $temp = [System.IO.Path]::GetTempPath()
    $installer = Join-Path $temp ("ewoks-install-" + [guid]::NewGuid())
    try {
        switch ($manager) {
            "uv" {
                $installer += $suffix
                Invoke-WebRequest -UseBasicParsing -Uri "https://astral.sh/uv/install$suffix" -OutFile $installer
                Invoke-NativeWithEnv @{ UV_INSTALL_DIR = (Join-Path $directory "bin"); UV_NO_MODIFY_PATH = "1"; PSModulePath = $null } ($runInstaller + @($installer))
            }
            "pixi" {
                $installer += $suffix
                Invoke-WebRequest -UseBasicParsing -Uri "https://pixi.sh/install$suffix" -OutFile $installer
                Invoke-NativeWithEnv @{ PIXI_HOME = $directory; PIXI_NO_PATH_UPDATE = "1"; PSModulePath = $null } ($runInstaller + @($installer))
            }
            "poetry" {
                $installer += ".py"
                Invoke-WebRequest -UseBasicParsing -Uri "https://install.python-poetry.org" -OutFile $installer
                Invoke-NativeWithEnv @{ POETRY_HOME = $directory } (@(Find-Python "") + @($installer))
            }
            "conda" {
                $url = "https://github.com/conda-forge/miniforge/releases/latest/download"
                if ($onWindows) {
                    $installer += ".exe"
                    Invoke-WebRequest -UseBasicParsing -Uri "$url/Miniforge3-Windows-x86_64.exe" -OutFile $installer
                    # Only for this script: not on the PATH, no registry entries and no shortcuts.
                    # '/D' must be the last argument and must not be quoted.
                    $options = @("/S", "/InstallationType=JustMe", "/AddToPath=0", "/RegisterPython=0", "/NoRegistry=1", "/NoShortcuts=1", "/D=$directory")
                    $process = Start-Process -Wait -PassThru -FilePath $installer -ArgumentList $options
                    if ($process.ExitCode -ne 0) {
                        throw "the Miniforge installer failed with exit code $($process.ExitCode)"
                    }
                    # The installer leaves conda unable to create environments with entry points:
                    # https://github.com/conda/conda/issues/16856
                    $conda = Get-ManagerExecutable "conda" $directory
                    Invoke-NativeWithEnv @{ CONDA_SAFETY_CHECKS = "warn" } @($conda, "install", "--yes", "--quiet", "--prefix", $directory, "--force-reinstall", "conda-launchers")
                } else {
                    $installer += ".sh"
                    $system = "$(uname -s)".Trim()
                    if ($system -eq "Darwin") { $system = "MacOSX" }
                    $machine = "$(uname -m)".Trim()
                    Invoke-WebRequest -UseBasicParsing -Uri "$url/Miniforge3-$system-$machine.sh" -OutFile $installer
                    Invoke-Native @("bash", $installer, "-b", "-p", $directory)
                }
            }
        }
    } finally {
        Remove-Item -LiteralPath $installer -Force -ErrorAction SilentlyContinue
    }
}

# =============================================================================
# Security problems of package managers, which are the same as in the module
# ewokscore.requirements._utils.advisories
# =============================================================================

$securityProblem = "trusts compromised certificates: its downloads can be intercepted (https://discuss.python.org/t/109576)"
# First lines of the certificates emSign ECC Root CA - G3 and AAA Certificate Services
$compromisedCertificates = @(
    "MIICTjCCAdOgAwIBAgIKPPYHqWhwDtqLhDAKBggqhkjOPQQDAzBrMQswCQYDVQQG"
    "MIIEMjCCAxqgAwIBAgIBATANBgkqhkiG9w0BAQUFADB7MQswCQYDVQQGEwJHQjEb"
)
$certificatesAdvice = "With poetry, upgrade it to 2.3 or newer. With mamba, upgrade 'ca-certificates' and the certificates of the operating system. To enable this check, set 'ssl_verify' in the mamba configuration to a certificate file."
$securePixi = "0.82.1"
$securePip = "26.2.2"
$securePipPython = "3.10"
$securePipSha256 = "fd7f4dfa8190e014013b9f08f3e973f4e4c26ffd179a204895533a7254813a70"

# Stop because of a security problem, or only warn with --allow-insecure
function Deny-Insecure([hashtable]$state, [string]$message) {
    if (-not $state.AllowInsecure) {
        # The steps without this script have the same problem
        $state.ExplainFailure = $false
        throw "$message To install anyway, use --allow-insecure."
    }
    Write-Info "Warning: $message"
}

# =============================================================================
# Steps of `Invoke-EwoksInstall`, which share the `$state` hashtable
# =============================================================================

# State with the options of this script and `Forwarded`: the other arguments,
# which are for `ewoks install`
function Read-Arguments([object[]]$arguments) {
    $state = @{
        Help = $false
        InstallPackageManager = $false
        CustomRequirements = @()
        Root = ""
        NativeDirs = $false
        AllowInsecure = $false
        ExplainFailure = $true
        Manager = ""
        ManagerCommand = ""
        Workflow = ""
        Forwarded = @()
    }
    $i = 0
    while ($i -lt $arguments.Count) {
        $arg = [string]$arguments[$i]
        $i++
        if ($arg -in @("-h", "--help")) {
            # After the workflow it is the help of `ewoks install`
            if ($state.Workflow) {
                $state.Forwarded += $arg
                continue
            }
            $state.Help = $true
            return $state
        } elseif ($arg -eq "--install-package-manager") {
            $state.InstallPackageManager = $true
        } elseif ($arg.StartsWith("--install-package-manager=")) {
            throw "--install-package-manager takes no value (see --package-manager-name)"
        } elseif ($arg -eq "--native-dirs") {
            $state.NativeDirs = $true
            $state.Forwarded += $arg
        } elseif ($arg.StartsWith("--native-dirs=")) {
            throw "--native-dirs takes no value"
        } elseif ($arg -eq "--allow-insecure") {
            # Forwarded by `Invoke-EwoksInstallCommand`
            $state.AllowInsecure = $true
        } elseif ($arg.StartsWith("--allow-insecure=")) {
            throw "--allow-insecure takes no value"
        } elseif ($arg -eq "--bootstrap-requirement") {
            if ($i -ge $arguments.Count) { throw "$arg requires a value" }
            $state.CustomRequirements += [string]$arguments[$i]
            $i++
        } elseif ($arg.StartsWith("--bootstrap-requirement=")) {
            $state.CustomRequirements += $arg.Substring($arg.IndexOf("=") + 1)
        } elseif ($arg -eq "--bootstrap-dir") {
            if ($i -ge $arguments.Count) { throw "$arg requires a value" }
            $state.Root = [string]$arguments[$i]
            $i++
        } elseif ($arg.StartsWith("--bootstrap-dir=")) {
            $state.Root = $arg.Substring($arg.IndexOf("=") + 1)
        } elseif ($arg -in @("--package-manager-name", "--package-manager-command")) {
            if ($i -ge $arguments.Count) { throw "$arg requires a value" }
            $value = [string]$arguments[$i]
            $i++
            if ($arg -eq "--package-manager-name") {
                $state.Manager = $value
            } else {
                $state.ManagerCommand = $value
            }
            $state.Forwarded += @($arg, $value)
        } elseif ($arg.StartsWith("--package-manager-name=")) {
            $state.Manager = $arg.Substring($arg.IndexOf("=") + 1)
            $state.Forwarded += $arg
        } elseif ($arg.StartsWith("--package-manager-command=")) {
            $state.ManagerCommand = $arg.Substring($arg.IndexOf("=") + 1)
            $state.Forwarded += $arg
        } else {
            # The workflow is the first argument that is an existing file.
            # Its absolute path makes the printed commands work from any directory.
            if (-not $state.Workflow -and -not $arg.StartsWith("-") -and (Test-Path -LiteralPath $arg -PathType Leaf)) {
                $arg = (Resolve-Path -LiteralPath $arg).ProviderPath
                $state.Workflow = $arg
            }
            $state.Forwarded += $arg
        }
    }
    # Without a root, the package manager decides where the bootstrap environment is
    $root = $state.Root
    if (-not $root) {
        $root = Join-Path (Join-Path $HOME ".ewoks") "bootstrap"
    }
    $state.ManagersDir = Join-Path $root "package-managers"
    if (-not $state.NativeDirs) {
        $state.Root = $root
    }
    return $state
}

# Set `Manager` and `Command`: the command of the package manager as an array.
# `Command` is empty for pip-venv without '--package-manager-command'.
function Select-Manager([hashtable]$state) {
    $manager = $state.Manager.ToLower()
    if ($state.InstallPackageManager -and -not $manager) {
        throw "--install-package-manager requires --package-manager-name"
    }
    $reason = "--package-manager-name"
    if (-not $manager) {
        if ($state.ManagerCommand) {
            throw "--package-manager-command requires --package-manager-name"
        }
        $reason = "the first installed of uv, pixi, conda and poetry"
        foreach ($name in @("uv", "pixi", "conda", "poetry")) {
            if (Test-Command $name) {
                $manager = $name
                break
            }
        }
        if (-not $manager) {
            $manager = "pip-venv"
            $reason = "uv, pixi, conda and poetry are not installed"
        }
        # Otherwise `ewoks install` uses the package manager of the workflow
        $state.Forwarded += @("--package-manager-name", $manager)
    }

    $command = @()
    if ($state.ManagerCommand) {
        $command = @(Split-Command $state.ManagerCommand)
    }
    if ($manager -in @("uv", "pixi", "conda", "poetry")) {
        if (-not $command) { $command = @($manager) }
    } elseif ($manager -ne "pip-venv") {
        throw "package manager '$manager' is not supported: use uv, pixi, conda, poetry or pip-venv"
    }
    Write-Info "Package manager: $manager ($reason)"
    $state.Manager = $manager
    $state.Command = $command
}

# Set `PythonVersion` (major.minor), `Requirements` of the bootstrap environment,
# `Tag` (the name of the bootstrap environment without the python version) and, to
# check whether an existing bootstrap environment is up to date, `Pinned` (versions
# by name) and `Latest` (names without a version)
function Read-WorkflowRequirements([hashtable]$state) {
    $content = [System.IO.File]::ReadAllText((Resolve-Path -LiteralPath $state.Workflow))
    $state.PythonVersion = ""
    $python = Get-RequirementItems $content "python"
    if ($python.ContainsKey("version") -and ($python["version"] -match '^(\d+\.\d+)')) {
        $state.PythonVersion = $Matches[1]
    }

    # The `@` and `=` separators of the tag cannot be part of a distribution name or version
    $state.Pinned = New-Items
    $state.Latest = @()
    if ($state.CustomRequirements) {
        $state.Requirements = $state.CustomRequirements
        $sha = [System.Security.Cryptography.SHA256]::Create()
        $hash = $sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($state.Requirements -join " "))
        $state.Tag = "custom=" + (($hash[0..4] | ForEach-Object { $_.ToString("x2") }) -join "")
        return
    }

    $pinned = Get-BootstrapItems $content
    $latest = @()
    if (-not $pinned.ContainsKey("ewoks")) {
        Write-Info "The workflow does not provide the ewoks version: using the latest one"
        $latest += "ewoks"
    }
    if ($state.Workflow.EndsWith(".ows") -and -not $pinned.ContainsKey("ewoksorange")) {
        # Workflows saved before ewoks recorded the engine
        Write-Info "The workflow does not provide its engine: using the latest ewoksorange"
        $latest += "ewoksorange"
    }

    $requirements = @()
    $tags = @()
    foreach ($item in $pinned.GetEnumerator()) {
        $requirements += "$($item.Key)==$($item.Value)"
        $tags += "$($item.Key)=$($item.Value)"
    }
    foreach ($name in $latest) {
        if ($name -eq "ewoks") {
            $requirements += "ewoks>=7"
        } else {
            $requirements += $name
        }
        $tags += "$name=latest"
    }
    $state.Pinned = $pinned
    $state.Latest = $latest
    $state.Requirements = $requirements
    $state.Tag = $tags -join "@"
}

# Install the package manager in the bootstrap directory when it is not installed.
# `ewoks install` needs it as well.
function Initialize-Manager([hashtable]$state) {
    if (-not $state.Command -or $state.ManagerCommand -or (Test-Command $state.Command[0])) {
        return
    }
    $manager = $state.Manager
    $managerDir = Join-Path $state.ManagersDir $manager
    $executable = Get-ManagerExecutable $manager $managerDir
    if (-not (Test-Path -LiteralPath $executable -PathType Leaf)) {
        if (-not $state.InstallPackageManager) {
            throw "$manager is not installed (see --install-package-manager)"
        }
        Install-Manager $manager $managerDir
        if (-not (Test-Path -LiteralPath $executable -PathType Leaf)) {
            throw "the $manager installer did not create $executable"
        }
    }
    $state.Command = @($executable)
    $state.Forwarded += @("--package-manager-command", (Format-Command $executable))
}

# Refuse a package manager with a known security problem
function Assert-SecureManager([hashtable]$state) {
    $manager = $state.Manager
    if ($manager -eq "pixi") {
        $output = Get-NativeOutputOrNull ($state.Command + @("--version"))
        if ($output -match "^pixi (\d+(\.\d+)+)" -and [version]$Matches[1] -lt [version]$securePixi) {
            Deny-Insecure $state "pixi $($Matches[1]) $securityProblem. Upgrade it to $securePixi or newer."
        }
        return
    }
    if ($manager -notin @("conda", "poetry")) {
        return
    }

    # Their version does not show which certificates they use
    $file = Get-CertificateFile $state
    if (-not $file -or $file -match "^<" -or -not (Test-Path -LiteralPath $file -PathType Leaf)) {
        Write-Info "Warning: cannot check whether $manager trusts compromised certificates. $certificatesAdvice"
    } elseif (Select-String -LiteralPath $file -SimpleMatch -Pattern $compromisedCertificates -Quiet) {
        Deny-Insecure $state "$manager $securityProblem. Upgrade the package that provides '$file': certifi, ca-certificates or the certificates of the operating system."
    }
}

# File with the certificates that conda, mamba, micromamba or poetry trusts, or $null
function Get-CertificateFile([hashtable]$state) {
    $command = $state.Command
    if ($state.Manager -eq "poetry") {
        # Poetry prints its python interpreter, before the virtualenv, only for a project
        $pyproject = "[tool.poetry]`npackage-mode = false`n`n[tool.poetry.dependencies]`npython = `"*`"`n"
        $project = Join-Path ([System.IO.Path]::GetTempPath()) ([System.IO.Path]::GetRandomFileName())
        New-Item -ItemType Directory -Path $project -Force | Out-Null
        [System.IO.File]::WriteAllText((Join-Path $project "pyproject.toml"), $pyproject)
        # The lines are joined with spaces
        $output = Get-NativeOutputOrNull ($command + @("-C", $project, "debug", "info"))
        Remove-Item -LiteralPath $project -Recurse -Force -ErrorAction SilentlyContinue
        if ($output -match "Executable:\s*(.+?)\s+Virtualenv") {
            return Get-RequestsCertificates $Matches[1] "True"
        }
        return $null
    }

    $output = Get-NativeOutputOrNull ($command + @("info", "--json"))
    if (-not $output) {
        return $null
    }
    # Only conda and mamba 1 are python programs
    $python = ($output | ConvertFrom-Json)."sys.executable"
    if ($python) {
        $output = Get-NativeOutputOrNull ($command + @("config", "--show", "ssl_verify"))
        return Get-RequestsCertificates $python ("$output" -replace "^ssl_verify:\s*", "")
    }

    $output = Get-NativeOutputOrNull ($command + @("config", "list", "ssl_verify"))
    # Not a file by default: mamba does not report which file it uses
    "$output" -replace "^ssl_verify:\s*", ""
}

# File that the `requests` package of a python interpreter uses
function Get-RequestsCertificates([string]$python, [string]$sslVerify) {
    $code = @"
import sys, requests
session = requests.Session()
session.verify = {'True': True, 'False': False}.get(sys.argv[1], sys.argv[1])
settings = session.merge_environment_settings('https://pypi.org', {}, None, None, None)
verify = settings['verify']
print(requests.certs.where() if verify is True else verify)
"@
    Get-NativeOutputOrNull @($python, "-c", $code, $sslVerify)
}

# Set `Python`, `Location` and `Remove` (the directories of the bootstrap
# environment). The environment is created when it does not exist.
function New-BootstrapEnvironment([hashtable]$state) {
    $manager = $state.Manager
    $command = $state.Command

    # pip-venv and poetry cannot provide a python version: the interpreter decides
    $pythonVersion = $state.PythonVersion
    $basePython = @()
    if ($manager -eq "pip-venv") {
        if (-not $command) {
            $command = @(Find-Python $pythonVersion)
            $state.Command = $command
        }
        try {
            Get-NativeOutput ($command + @("-c", "import ensurepip, venv")) | Out-Null
        } catch {
            throw "$($command -join ' ') cannot create virtual environments: install the venv module of python (python3-venv on Debian and Ubuntu) or use another package manager (see --package-manager-name)"
        }
        $pythonVersion = Get-PythonMajorMinor $command
    } elseif ($manager -eq "poetry") {
        $basePython = @(Find-Python $pythonVersion)
        $pythonVersion = Get-PythonMajorMinor $basePython
    }

    $name = $state.Tag
    if ($pythonVersion) {
        $name = "$name@python=$pythonVersion"
    }
    if ($state.Root) {
        $location = Join-Path (Join-Path $state.Root $manager) $name
    } else {
        # Like `ewoks install --native-dirs`
        $location = Join-Path (Get-Location).ProviderPath $name
    }
    $python = Get-BootstrapPython $state $name $location
    if (-not $python) {
        New-Environment $state $name $location $pythonVersion $basePython
        $python = Get-BootstrapPython $state $name $location
        if (-not $python) {
            throw "the bootstrap environment has no python interpreter"
        }
    }

    # Without a root, conda and poetry decide where the python environment is
    $prefix = Get-NativeOutput @($python, "-c", "import sys; print(sys.prefix)")
    if ($manager -eq "conda") {
        $location = $prefix
    }
    $remove = @($location)
    if (-not $prefix.StartsWith($location)) {
        $remove += $prefix
    }
    $state.Location = $location
    $state.Python = $python
    $state.Remove = $remove
}

# Python interpreter of the bootstrap environment, or $null when it does not exist
function Get-BootstrapPython([hashtable]$state, [string]$name, [string]$location) {
    $command = $state.Command
    switch ($state.Manager) {
        "conda" {
            if ($state.Root) {
                $target = @("--prefix", $location)
            } else {
                $target = @("--name", $name)
            }
            return Get-NativeOutputOrNull ($command + @("run") + $target + @("python", "-c", "import sys; print(sys.executable)"))
        }
        "poetry" {
            if (-not (Test-Path -LiteralPath (Join-Path $location "pyproject.toml"))) {
                return $null
            }
            $variables = @{ VIRTUAL_ENV = $null; CONDA_PREFIX = $null }
            return Invoke-WithEnv $variables { Get-NativeOutputOrNull ($command + @("-C", $location, "env", "info", "--executable")) }
        }
    }
    if ($onWindows) {
        $venvPython = Join-Path "Scripts" "python.exe"
        $prefixPython = "python.exe"
    } else {
        $venvPython = Join-Path "bin" "python"
        $prefixPython = $venvPython
    }
    if ($state.Manager -eq "pixi") {
        $python = Join-Path $location (Join-Path ".pixi/envs/default" $prefixPython)
    } else {
        $python = Join-Path $location $venvPython
    }
    if (Test-Path -LiteralPath $python -PathType Leaf) {
        return $python
    }
    return $null
}

# Create the bootstrap environment in `location`, or by name for conda without a root
function New-Environment([hashtable]$state, [string]$name, [string]$location, [string]$pythonVersion, [string[]]$basePython) {
    $manager = $state.Manager
    $command = $state.Command
    $pythonSpec = "python"
    if ($pythonVersion) {
        $pythonSpec = "python=$pythonVersion"
    }
    if ($manager -eq "conda" -and -not $state.Root) {
        Write-Info "Create the bootstrap environment $name"
        Invoke-Native ($command + @("create", "--yes", "--quiet", "--name", $name, $pythonSpec, "pip"))
        return
    }
    Write-Info "Create the bootstrap environment $location"
    # A previous attempt failed
    if (Test-Path -LiteralPath $location) {
        Remove-Item -LiteralPath $location -Recurse -Force
    }
    New-Item -ItemType Directory -Path $location -Force | Out-Null
    switch ($manager) {
        "uv" {
            $create = $command + @("venv", "--quiet")
            if ($pythonVersion) { $create += @("--python", $pythonVersion) }
            Invoke-Native ($create + @($location))
        }
        "pixi" {
            Invoke-Native ($command + @("init", $location))
            Invoke-Native ($command + @("add", "--manifest-path", (Join-Path $location "pixi.toml"), $pythonSpec, "pip"))
        }
        "conda" {
            Invoke-Native ($command + @("create", "--yes", "--quiet", "--prefix", $location, $pythonSpec, "pip"))
        }
        "poetry" {
            $pyproject = "[tool.poetry]`npackage-mode = false`n`n[tool.poetry.dependencies]`npython = `"*`"`n"
            [System.IO.File]::WriteAllText((Join-Path $location "pyproject.toml"), $pyproject)
            $interpreter = Get-NativeOutput ($basePython + @("-c", "import sys; print(sys.executable)"))
            # Poetry uses an active virtual or conda environment instead of the one of the project.
            # Without its own python it runs the `python` command, which can be python 2.
            $variables = @{
                VIRTUAL_ENV = $null
                CONDA_PREFIX = $null
                POETRY_VIRTUALENVS_USE_POETRY_PYTHON = "true"
            }
            # Without a root, poetry decides where the python environment is
            if ($state.Root) {
                $variables.POETRY_VIRTUALENVS_IN_PROJECT = "true"
            }
            Invoke-NativeWithEnv $variables ($command + @("-C", $location, "env", "use", $interpreter))
        }
        "pip-venv" {
            Invoke-Native ($command + @("-m", "venv", $location))
        }
    }
}

# Upgrade the pip of the bootstrap environment when it has a known security problem.
# The hash makes the download with the old pip secure.
function Update-InsecurePip([hashtable]$state) {
    $python = $state.Python
    $output = Get-NativeOutput @($python, "-m", "pip", "--version")
    if ($output -notmatch "^pip (\d+(\.\d+)+)" -or [version]$Matches[1] -ge [version]$securePip) {
        return
    }
    $pipProblem = "pip $($Matches[1]) $securityProblem."
    $pythonVersion = Get-PythonMajorMinor @($python)
    if ([version]$pythonVersion -lt [version]$securePipPython) {
        Deny-Insecure $state "$pipProblem No pip version for Python $pythonVersion solves this: use another package manager, for example --package-manager-name uv."
        return
    }
    Write-Info "Upgrade pip to $securePip"
    $requirement = [System.IO.Path]::GetTempFileName()
    try {
        [System.IO.File]::WriteAllText($requirement, "pip==$securePip --hash=sha256:$securePipSha256`n")
        Invoke-Native @($python, "-m", "pip", "install", "--quiet", "--disable-pip-version-check", "--force-reinstall", "--require-hashes", "-r", $requirement)
    } catch {
        Deny-Insecure $state "$pipProblem The upgrade to pip $securePip failed."
    } finally {
        Remove-Item -LiteralPath $requirement -Force -ErrorAction SilentlyContinue
    }
}

# Install the requirements in the bootstrap environment unless it has their pinned versions
function Install-BootstrapRequirements([hashtable]$state) {
    $python = $state.Python
    if ($state.Pinned.Count -gt 0 -and $state.Latest.Count -eq 0) {
        $installed = $true
        foreach ($item in $state.Pinned.GetEnumerator()) {
            if ((Get-DistributionVersion $python $item.Key) -ne $item.Value) {
                $installed = $false
                break
            }
        }
        if ($installed) {
            return
        }
    }

    if ($state.Manager -ne "uv") {
        Update-InsecurePip $state
    }

    $requirements = $state.Requirements
    Write-Info "Install $(Format-Arguments $requirements) in $($state.Location)"
    try {
        if ($state.Manager -eq "uv") {
            # uv before 0.12.0 rejects a pre-release that only a dependency requires
            # (astral-sh/uv#19993). '--prerelease=allow' allows pre-releases of all packages.
            $prerelease = @()
            if ($requirements -match "\d[ab]\d|\drc\d|\d\.dev\d") {
                $uvVersion = Get-NativeOutput ($state.Command + @("--version"))
                if ($uvVersion -match "^uv 0\.(\d+)\." -and [int]$Matches[1] -lt 12) {
                    $prerelease = @("--prerelease=allow")
                }
            }
            Invoke-Native ($state.Command + @("pip", "install", "--quiet", "--upgrade") + $prerelease + @("--python", $python) + $requirements)
        } else {
            Invoke-Native (@($python, "-m", "pip", "install", "--quiet", "--disable-pip-version-check", "--upgrade") + $requirements)
        }
    } catch {
        throw "cannot install $(Format-Arguments $requirements) (see --bootstrap-requirement)"
    }
}

# Print and run `ewoks install` in the bootstrap environment
function Invoke-EwoksInstallCommand([hashtable]$state) {
    if ($state.AllowInsecure) {
        # The ewoks version of the workflow can be older than this option
        $help = Get-NativeOutput @($state.Python, "-m", "ewoks", "install", "--help")
        if ($help.Contains("--allow-insecure")) {
            $state.Forwarded += "--allow-insecure"
        }
    }
    $install = @("-m", "ewoks", "install") + $state.Forwarded
    $command = "& " + (Format-Arguments (@($state.Python) + $install))
    Write-Info "Run $command"
    # Printed by `ewoks install` before its summary
    $header = @(
        "Bootstrap environment"
        "  Python : $($state.Python)"
        "  Install: $command"
        "  Remove : Remove-Item -Recurse -Force $(($state.Remove | ForEach-Object { Format-Argument $_ }) -join ', ')"
    ) -join "`n"
    $previous = $env:EWOKS_INSTALL_SUMMARY_HEADER
    $env:EWOKS_INSTALL_SUMMARY_HEADER = $header
    try {
        $ErrorActionPreference = "Continue"
        & $state.Python @install
    } finally {
        # Not left in the PowerShell session that runs the script block
        $env:EWOKS_INSTALL_SUMMARY_HEADER = $previous
    }
}

# Explain how to install without this script
function Write-ManualRoute([hashtable]$state) {
    $python = "python"
    if ($state.PythonVersion) { $python = "python $($state.PythonVersion)" }
    Write-Info "The bootstrap failed. To install the workflow without the bootstrap script:"
    Write-Info "  1. Create a $python environment and run in it: pip install $(Format-Arguments $state.Requirements)"
    Write-Info "  2. Run in that environment: python -m ewoks install $(Format-Arguments $state.Forwarded)"
}

function Invoke-EwoksInstall([object[]]$arguments) {
    $state = Read-Arguments $arguments
    if ($state.Help) {
        Write-Output $usage
        return
    }
    if (-not $state.Workflow) {
        Write-Info $usage
        throw "provide the file of the workflow (no existing file in the arguments)"
    }
    Select-Manager $state
    Read-WorkflowRequirements $state

    try {
        Initialize-Manager $state
        Assert-SecureManager $state
        New-BootstrapEnvironment $state
        Install-BootstrapRequirements $state
    } catch {
        # An interruption is not caught
        if ($state.ExplainFailure) { Write-ManualRoute $state }
        throw
    }
    Invoke-EwoksInstallCommand $state
}

Invoke-EwoksInstall $args
