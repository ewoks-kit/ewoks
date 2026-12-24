#!/bin/sh
# Install the python environment of an ewoks workflow with only a package
# manager. For example
#
#   curl -LsSf https://ewoks.readthedocs.io/en/stable/ewoks-install.sh | sh -s -- --package-manager-name uv demo.json
#
# or download the script first
#
#   curl -LsSf -o ewoks-install.sh https://ewoks.readthedocs.io/en/stable/ewoks-install.sh
#   sh ewoks-install.sh --package-manager-name uv demo.json
#
# Steps (see `main` at the end):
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
set -eu

usage() {
    cat <<'EOF'
Usage: ewoks-install.sh [OPTIONS] WORKFLOW [ARGS ...]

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
EOF
}

# =============================================================================
# Helpers
# =============================================================================

say() {
    printf 'ewoks-install: %s\n' "$*" >&2
}

die() {
    say "Error: $*"
    exit 1
}

# Argument quoted for the shell when needed
quote() {
    case $1 in
        '' | *[!A-Za-z0-9_./=:@%+,-]*)
            printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"
            ;;
        *)
            printf '%s' "$1"
            ;;
    esac
}

# Arguments quoted for the shell and joined with spaces
quote_all() {
    for arg in "$@"; do
        printf '%s ' "$(quote "$arg")"
    done | sed 's/ $//'
}

# Absolute path of a file
absolute_path() {
    case $1 in
        /*) printf '%s' "$1" ;;
        *) printf '%s/%s' "$(pwd)" "$1" ;;
    esac
}

# Python interpreter with this major.minor version, or the default one
find_python() {
    if [ -n "$1" ] && command -v "python$1" >/dev/null 2>&1; then
        printf 'python%s' "$1"
    elif command -v python3 >/dev/null 2>&1; then
        [ -z "$1" ] || say "Warning: python$1 of the workflow is not found: using python3"
        printf 'python3'
    else
        die "no python interpreter found (see --package-manager-name uv --install-package-manager)"
    fi
}

# major.minor version of a python interpreter
python_major_minor() {
    "$@" -c 'import sys; print("%d.%d" % sys.version_info[:2])'
}

# Version of an installed distribution, or nothing when it is not installed
distribution_version() {
    "$1" -c 'import importlib.metadata as m, sys; print(m.version(sys.argv[1]))' "$2" 2>/dev/null || true
}

# Download a URL to a file
download() {
    if command -v curl >/dev/null 2>&1; then
        curl -LsSf -o "$2" "$1" || die "cannot download $1"
    elif command -v wget >/dev/null 2>&1; then
        wget -q -O "$2" "$1" || die "cannot download $1"
    else
        die "curl or wget is needed to download $1"
    fi
}

# =============================================================================
# Workflow requirements
# =============================================================================

# `name version` lines of the bootstrap distributions of a workflow file
bootstrap_items() {
    items=$(requirement_items "$1" python.bootstrap)
    # Before graph schema 1.5
    [ -n "$items" ] || items=$(requirement_items "$1" bootstrap.distributions)
    printf '%s\n' "$items"
}

# `key value` lines of the object at a key path of the requirements of a workflow
# file, for example python or python.bootstrap. The requirements are JSON, which can be
# embedded in another format like the XML of .ows files, or YAML.
requirement_items() {
    items=$(json_requirement_items "$1" "$2")
    [ -n "$items" ] || items=$(yaml_requirement_items "$1" "$2")
    printf '%s\n' "$items"
}

# Items in JSON without a JSON parser: the ones before the first nested object. For
# example `python.bootstrap` in
#
#   "python": {"version": "3.12.1", "bootstrap": {"ewoks": "7.0.0", "ewokscore": "5.1.0"}}
json_requirement_items() {
    q="[\"']"
    s='[[:space:]]*'
    pattern=""
    old_ifs=$IFS
    IFS=.
    for key in $2; do
        pattern="$pattern${pattern:+.*}${q}$key${q}$s:$s{"
    done
    IFS=$old_ifs
    # On one line, with the quotes that XML escapes
    tr -d '\n\r' <"$1" | sed 's/&quot;/"/g' | sed -n "s/.*$pattern\([^{}]*\)[{}].*/\1/p" |
        awk -v sq="'" '
            {
                quoted = "[\"" sq "][^\"" sq "]*[\"" sq "]"
                quotes = "^[ \t]*[\"" sq "]|[\"" sq "][ \t]*$"
                rest = $0
                while (match(rest, quoted "[ \t]*:[ \t]*" quoted)) {
                    pair = substr(rest, RSTART, RLENGTH)
                    rest = substr(rest, RSTART + RLENGTH)
                    colon = index(pair, ":")
                    key = substr(pair, 1, colon - 1)
                    value = substr(pair, colon + 1)
                    gsub(quotes, "", key)
                    gsub(quotes, "", value)
                    print key " " value
                }
            }
        '
}

# Items in YAML without a YAML parser: the `key: value` lines whose parent key
# path ends with requirements.<path>
yaml_requirement_items() {
    awk -v wanted="requirements.$2" -v sq="'" '
        {
            sub(/\r$/, "")
            if ($0 ~ /^[ \t]*(#|$)/) next
            # The dash of a list item belongs to the indentation of its first key
            match($0, /^[ -]*/)
            indent = RLENGTH
            rest = substr($0, indent + 1)
            if (rest !~ /^[A-Za-z0-9_.-]+:/) next
            key = rest
            sub(/:.*/, "", key)
            value = rest
            sub(/^[^:]*:[ \t]*/, "", value)
            # Key path of this line, from the keys of the lines with less indentation
            while (depth > 0 && indents[depth] >= indent) depth--
            depth++
            indents[depth] = indent
            keys[depth] = key
            if (value == "" || depth < 2) next
            parent = keys[1]
            for (i = 2; i < depth; i++) parent = parent "." keys[i]
            n = length(parent) - length(wanted)
            if (n < 0 || substr(parent, n + 1) != wanted) next
            if (n > 0 && substr(parent, n, 1) != ".") next
            gsub("^[\"" sq "]|[\"" sq "]$", "", value)
            print key " " value
        }
    ' "$1"
}

# =============================================================================
# Package managers
# =============================================================================

# Run the package manager command `cmd`, which is quoted for the shell like the
# '--package-manager-command' argument of `ewoks install`
run_manager() {
    eval "set -- $cmd \"\$@\""
    "$@"
}

# Executable of a package manager installed in a directory by this script
manager_executable() {
    case $1 in
        uv) printf '%s/bin/uv' "$2" ;;
        pixi) printf '%s/bin/pixi' "$2" ;;
        poetry) printf '%s/bin/poetry' "$2" ;;
        conda) printf '%s/bin/conda' "$2" ;;
    esac
}

# Install a package manager in a directory with its official installer
install_manager() {
    if [ "$1" = conda ]; then
        case $2 in
            *" "*) die "Miniforge cannot be installed in a directory with spaces: $2 (see --bootstrap-dir)" ;;
        esac
    fi
    say "Install $1 in $2"
    rm -rf "$2"
    mkdir -p "$(dirname "$2")"
    # Removed by `on_exit` when the installation fails.
    # The Miniforge installer requires the '.sh' suffix.
    installer_dir=$(mktemp -d)
    installer=$installer_dir/installer.sh
    case $1 in
        uv)
            download https://astral.sh/uv/install.sh "$installer"
            UV_INSTALL_DIR=$2/bin UV_NO_MODIFY_PATH=1 sh "$installer" >&2 ||
                die "the uv installer failed"
            ;;
        pixi)
            download https://pixi.sh/install.sh "$installer"
            PIXI_HOME=$2 PIXI_NO_PATH_UPDATE=1 sh "$installer" >&2 ||
                die "the pixi installer failed"
            ;;
        poetry)
            download https://install.python-poetry.org "$installer"
            POETRY_HOME=$2 "$(find_python "")" "$installer" >&2 ||
                die "the poetry installer failed"
            ;;
        conda)
            system=$(uname -s)
            [ "$system" != Darwin ] || system=MacOSX
            download "https://github.com/conda-forge/miniforge/releases/latest/download/Miniforge3-$system-$(uname -m).sh" "$installer"
            bash "$installer" -b -p "$2" >&2 ||
                die "the Miniforge installer failed"
            ;;
    esac
    rm -rf "$installer_dir"
    installer_dir=""
}

# =============================================================================
# Security problems of package managers, which are the same as in the module
# ewokscore.requirements._utils.advisories
# =============================================================================

security_problem="trusts compromised certificates: its downloads can be intercepted (https://discuss.python.org/t/109576)"
# First lines of the certificates emSign ECC Root CA - G3 and AAA Certificate Services
compromised_emsign=MIICTjCCAdOgAwIBAgIKPPYHqWhwDtqLhDAKBggqhkjOPQQDAzBrMQswCQYDVQQG
compromised_aaa=MIIEMjCCAxqgAwIBAgIBATANBgkqhkiG9w0BAQUFADB7MQswCQYDVQQGEwJHQjEb
certificates_advice="With poetry, upgrade it to 2.3 or newer. With mamba, upgrade 'ca-certificates' and the certificates of the operating system. To enable this check, set 'ssl_verify' in the mamba configuration to a certificate file."
secure_pixi=0.82.1
secure_pip=26.2.2
secure_pip_python=3.10
secure_pip_sha256=fd7f4dfa8190e014013b9f08f3e973f4e4c26ffd179a204895533a7254813a70

# The first version is older than the second version
is_older() {
    awk -v first="$1" -v second="$2" 'BEGIN {
        split(first, a, "."); split(second, b, ".")
        for (i = 1; i <= 3; i++) if (a[i] + 0 != b[i] + 0) exit !(a[i] + 0 < b[i] + 0)
        exit 1
    }'
}

# Stop because of a security problem, or only warn with --allow-insecure
refuse() {
    if [ "$allow_insecure" = 0 ]; then
        # The steps without this script have the same problem
        explain_failure=0
        die "$1 To install anyway, use --allow-insecure."
    fi
    say "Warning: $1"
}

# =============================================================================
# Steps of `main`, which share their variables
# =============================================================================

# Set the options of this script and `forwarded`: the other arguments, which are
# for `ewoks install`, quoted for the shell
parse_arguments() {
    install_package_manager=0
    custom_requirements="" # Quoted for the shell
    root=""
    native_dirs=0
    allow_insecure=0
    manager=""
    manager_command=""
    workflow=""
    forwarded=""
    while [ $# -gt 0 ]; do
        arg=$1
        shift
        case $arg in
            -h | --help)
                # After the workflow it is the help of `ewoks install`
                if [ -n "$workflow" ]; then
                    forwarded="$forwarded $arg"
                    continue
                fi
                usage
                exit 0
                ;;
            --install-package-manager)
                install_package_manager=1
                ;;
            --install-package-manager=*)
                die "--install-package-manager takes no value (see --package-manager-name)"
                ;;
            --native-dirs)
                native_dirs=1
                forwarded="$forwarded $arg"
                ;;
            --native-dirs=*)
                die "--native-dirs takes no value"
                ;;
            --allow-insecure)
                # Forwarded by `run_ewoks_install`
                allow_insecure=1
                ;;
            --allow-insecure=*)
                die "--allow-insecure takes no value"
                ;;
            --bootstrap-requirement)
                [ $# -gt 0 ] || die "$arg requires a value"
                custom_requirements="$custom_requirements $(quote "$1")"
                shift
                ;;
            --bootstrap-requirement=*)
                custom_requirements="$custom_requirements $(quote "${arg#*=}")"
                ;;
            --bootstrap-dir)
                [ $# -gt 0 ] || die "$arg requires a value"
                root=$1
                shift
                ;;
            --bootstrap-dir=*)
                root=${arg#*=}
                ;;
            --package-manager-name | --package-manager-command)
                [ $# -gt 0 ] || die "$arg requires a value"
                if [ "$arg" = --package-manager-name ]; then
                    manager=$1
                else
                    manager_command=$1
                fi
                forwarded="$forwarded $arg $(quote "$1")"
                shift
                ;;
            --package-manager-name=*)
                manager=${arg#*=}
                forwarded="$forwarded $(quote "$arg")"
                ;;
            --package-manager-command=*)
                manager_command=${arg#*=}
                forwarded="$forwarded $(quote "$arg")"
                ;;
            *)
                # The workflow is the first argument that is an existing file.
                # Its absolute path makes the printed commands work from any directory.
                if [ -z "$workflow" ] && [ -f "$arg" ]; then
                    arg=$(absolute_path "$arg")
                    workflow=$arg
                fi
                forwarded="$forwarded $(quote "$arg")"
                ;;
        esac
    done
    custom_requirements=${custom_requirements# }
    forwarded=${forwarded# }
    # Without a root, the package manager decides where the bootstrap environment is
    managers_dir=${root:-$HOME/.ewoks/bootstrap}/package-managers
    if [ -z "$root" ] && [ "$native_dirs" = 0 ]; then
        root=$HOME/.ewoks/bootstrap
    fi

    if [ -z "$workflow" ]; then
        usage >&2
        die "provide the file of the workflow (no existing file in the arguments)"
    fi
}

# Set `manager` and `cmd`: the command of the package manager, quoted for the shell.
# `cmd` is empty for pip-venv without '--package-manager-command'.
select_manager() {
    manager=$(printf '%s' "$manager" | tr '[:upper:]' '[:lower:]')
    if [ "$install_package_manager" = 1 ] && [ -z "$manager" ]; then
        die "--install-package-manager requires --package-manager-name"
    fi
    reason="--package-manager-name"
    if [ -z "$manager" ]; then
        [ -z "$manager_command" ] || die "--package-manager-command requires --package-manager-name"
        reason="the first installed of uv, pixi, conda and poetry"
        for name in uv pixi conda poetry; do
            if command -v "$name" >/dev/null 2>&1; then
                manager=$name
                break
            fi
        done
        if [ -z "$manager" ]; then
            manager=pip-venv
            reason="uv, pixi, conda and poetry are not installed"
        fi
        # Otherwise `ewoks install` uses the package manager of the workflow
        forwarded="$forwarded --package-manager-name $manager"
    fi

    case $manager in
        uv | pixi | conda | poetry) cmd=${manager_command:-$manager} ;;
        pip-venv) cmd=$manager_command ;;
        *) die "package manager '$manager' is not supported: use uv, pixi, conda, poetry or pip-venv" ;;
    esac
    say "Package manager: $manager ($reason)"
}

# Set `python_version` (major.minor), `requirements` of the bootstrap environment
# (quoted for the shell), `tag` (the name of the bootstrap environment without the
# python version) and, to check whether an existing bootstrap environment is up to
# date, `pinned` (`name version` lines) and `latest` (names without a version)
read_workflow_requirements() {
    python_version=$(requirement_items "$workflow" python | sed -n 's/^version //p' | tail -n 1)
    python_version=$(printf '%s' "$python_version" | sed -n 's/^\([0-9]*\.[0-9]*\).*/\1/p')

    # The `@` and `=` separators of the tag cannot be part of a distribution name or version
    if [ -n "$custom_requirements" ]; then
        pinned=""
        latest=""
        requirements=$custom_requirements
        tag=custom=$(printf '%s' "$requirements" | cksum | cut -d ' ' -f 1)
        return
    fi

    pinned=$(bootstrap_items "$workflow" | sed '/^$/d' | LC_ALL=C sort)
    latest=""
    if ! pins ewoks; then
        say "The workflow does not provide the ewoks version: using the latest one"
        latest=ewoks
    fi
    case $workflow in
        *.ows)
            if ! pins ewoksorange; then
                # Workflows saved before ewoks recorded the engine
                say "The workflow does not provide its engine: using the latest ewoksorange"
                latest="$latest ewoksorange"
            fi
            ;;
    esac

    requirements=""
    tag=""
    while read -r name dist_version; do
        [ -n "$name" ] || continue
        requirements="$requirements $(quote "$name==$dist_version")"
        tag=${tag:+$tag@}$name=$dist_version
    done <<EOF
$pinned
EOF
    for name in $latest; do
        if [ "$name" = ewoks ]; then
            requirements="$requirements $(quote "ewoks>=7")"
        else
            requirements="$requirements $(quote "$name")"
        fi
        tag=${tag:+$tag@}$name=latest
    done
    requirements=${requirements# }
}

# The bootstrap distributions of the workflow have a version of this distribution
pins() {
    printf '%s\n' "$pinned" | grep -q "^$1 "
}

# Install the package manager in the bootstrap directory when it is not installed.
# `ewoks install` needs it as well.
ensure_manager() {
    if [ -z "$cmd" ] || [ -n "$manager_command" ] || command -v "$cmd" >/dev/null 2>&1; then
        return
    fi
    manager_dir=$managers_dir/$manager
    executable=$(manager_executable "$manager" "$manager_dir")
    if [ ! -x "$executable" ]; then
        [ "$install_package_manager" = 1 ] ||
            die "$manager is not installed (see --install-package-manager)"
        install_manager "$manager" "$manager_dir"
        [ -x "$executable" ] || die "the $manager installer did not create $executable"
    fi
    cmd=$(quote "$executable")
    forwarded="$forwarded --package-manager-command $(quote "$cmd")"
}

# Refuse a package manager with a known security problem
check_manager() {
    case $manager in
        pixi)
            manager_version=$(run_manager --version 2>/dev/null | sed -n '1s/^pixi //p')
            if [ -n "$manager_version" ] && is_older "$manager_version" "$secure_pixi"; then
                refuse "pixi $manager_version $security_problem. Upgrade it to $secure_pixi or newer."
            fi
            return
            ;;
        conda | poetry) ;;
        *) return ;;
    esac

    # Their version does not show which certificates they use
    certificates=$(certificate_file)
    if [ ! -f "$certificates" ]; then
        say "Warning: cannot check whether $manager trusts compromised certificates. $certificates_advice"
    elif grep -qF -e "$compromised_emsign" -e "$compromised_aaa" "$certificates"; then
        refuse "$manager $security_problem. Upgrade the package that provides '$certificates': certifi, ca-certificates or the certificates of the operating system."
    fi
}

# File with the certificates that conda, mamba, micromamba or poetry trusts, or nothing
certificate_file() {
    if [ "$manager" = poetry ]; then
        # Poetry prints its python interpreter, before the virtualenv, only for a project
        project=$(mktemp -d)
        printf '[tool.poetry]\npackage-mode = false\n\n[tool.poetry.dependencies]\npython = "*"\n' >"$project/pyproject.toml"
        manager_python=$(run_manager -C "$project" debug info 2>/dev/null | sed -n -e '/^Virtualenv/q' -e 's/^Executable: *//p')
        rm -rf "$project"
        [ -z "$manager_python" ] || requests_certificates "$manager_python" True
        return
    fi

    # Only conda and mamba 1 are python programs
    manager_python=$(run_manager info --json 2>/dev/null | sed -n 's/^ *"sys.executable": "\(.*\)".*/\1/p' | sed -n 1p)
    if [ -n "$manager_python" ]; then
        ssl_verify=$(run_manager config --show ssl_verify 2>/dev/null | sed -n 's/^ssl_verify: //p')
        requests_certificates "$manager_python" "$ssl_verify"
        return
    fi

    # Not a file by default: mamba does not report which file it uses
    run_manager config list ssl_verify 2>/dev/null | sed -n 's/^ssl_verify: //p'
}

# File that the `requests` package of a python interpreter uses
requests_certificates() {
    "$1" -c "
import sys, requests
session = requests.Session()
session.verify = {'True': True, 'False': False}.get(sys.argv[1], sys.argv[1])
settings = session.merge_environment_settings('https://pypi.org', {}, None, None, None)
verify = settings['verify']
print(requests.certs.where() if verify is True else verify)
" "$2" 2>/dev/null || true
}

# Set `python`, `location` and `remove` (the directories of the bootstrap
# environment, quoted for the shell). The environment is created when it does not exist.
create_bootstrap_environment() {
    # pip-venv and poetry cannot provide a python version: the interpreter decides
    env_python_version=$python_version
    case $manager in
        pip-venv)
            [ -n "$cmd" ] || cmd=$(find_python "$python_version")
            run_manager -c 'import ensurepip, venv' 2>/dev/null ||
                die "$cmd cannot create virtual environments: install the venv module of python (python3-venv on Debian and Ubuntu) or use another package manager (see --package-manager-name)"
            env_python_version=$(python_major_minor run_manager)
            ;;
        poetry)
            base_python=$(find_python "$python_version")
            env_python_version=$(python_major_minor "$base_python")
            ;;
    esac

    bootstrap_name=$tag${env_python_version:+@python=$env_python_version}
    if [ -n "$root" ]; then
        location=$root/$manager/$bootstrap_name
    else
        # Like `ewoks install --native-dirs`
        location=$(pwd)/$bootstrap_name
    fi
    if ! python=$(bootstrap_python); then
        create_environment
        python=$(bootstrap_python) || die "the bootstrap environment has no python interpreter"
    fi

    # Without a root, conda and poetry decide where the python environment is
    prefix=$("$python" -c 'import sys; print(sys.prefix)')
    if [ "$manager" = conda ]; then
        location=$prefix
    fi
    remove=$(quote "$location")
    case $prefix in
        "$location" | "$location"/*) ;;
        *) remove="$remove $(quote "$prefix")" ;;
    esac
}

# Python interpreter of the bootstrap environment. Fails when it does not exist.
bootstrap_python() {
    case $manager in
        conda)
            if [ -n "$root" ]; then
                set -- --prefix "$location"
            else
                set -- --name "$bootstrap_name"
            fi
            run_manager run "$@" python -c 'import sys; print(sys.executable)' 2>/dev/null
            ;;
        poetry)
            [ -f "$location/pyproject.toml" ] || return 1
            (
                unset VIRTUAL_ENV CONDA_PREFIX
                run_manager -C "$location" env info --executable 2>/dev/null
            )
            ;;
        pixi)
            set -- "$location/.pixi/envs/default/bin/python"
            [ -x "$1" ] && printf '%s' "$1"
            ;;
        *)
            set -- "$location/bin/python"
            [ -x "$1" ] && printf '%s' "$1"
            ;;
    esac
}

# Create the bootstrap environment in `location`, or by name for conda without a root
create_environment() {
    if [ "$manager" = conda ] && [ -z "$root" ]; then
        say "Create the bootstrap environment $bootstrap_name"
        run_manager create --yes --quiet --name "$bootstrap_name" "python${env_python_version:+=$env_python_version}" pip >&2
        return
    fi
    say "Create the bootstrap environment $location"
    # A previous attempt failed
    rm -rf "$location"
    mkdir -p "$location"
    case $manager in
        uv)
            run_manager venv --quiet ${env_python_version:+--python "$env_python_version"} "$location" >&2
            ;;
        pixi)
            run_manager init "$location" >&2
            run_manager add --manifest-path "$location/pixi.toml" "python${env_python_version:+=$env_python_version}" pip >&2
            ;;
        conda)
            run_manager create --yes --quiet --prefix "$location" "python${env_python_version:+=$env_python_version}" pip >&2
            ;;
        poetry)
            printf '[tool.poetry]\npackage-mode = false\n\n[tool.poetry.dependencies]\npython = "*"\n' >"$location/pyproject.toml"
            interpreter=$("$base_python" -c 'import sys; print(sys.executable)')
            # Poetry uses an active virtual or conda environment instead of the one of the project.
            # Without its own python it runs the `python` command, which can be python 2.
            (
                unset VIRTUAL_ENV CONDA_PREFIX
                export POETRY_VIRTUALENVS_USE_POETRY_PYTHON=true
                # Without a root, poetry decides where the python environment is
                [ -z "$root" ] || export POETRY_VIRTUALENVS_IN_PROJECT=true
                run_manager -C "$location" env use "$interpreter" >&2
            )
            ;;
        pip-venv)
            run_manager -m venv "$location" >&2
            ;;
    esac
}

# The bootstrap environment has the pinned versions
pinned_installed() {
    while read -r name dist_version; do
        [ "$(distribution_version "$python" "$name" </dev/null)" = "$dist_version" ] || return 1
    done <<EOF
$pinned
EOF
}

# Upgrade the pip of the bootstrap environment when it has a known security problem.
# The hash makes the download with the old pip secure.
upgrade_insecure_pip() {
    pip_version=$("$python" -m pip --version | sed 's/^pip \([^ ]*\).*/\1/')
    if ! is_older "$pip_version" "$secure_pip"; then
        return
    fi
    pip_python=$(python_major_minor "$python")
    if is_older "$pip_python" "$secure_pip_python"; then
        refuse "pip $pip_version $security_problem. No pip version for Python $pip_python solves this: use another package manager, for example --package-manager-name uv."
        return
    fi
    say "Upgrade pip $pip_version to $secure_pip"
    pip_requirement=$(mktemp)
    printf 'pip==%s --hash=sha256:%s\n' "$secure_pip" "$secure_pip_sha256" >"$pip_requirement"
    "$python" -m pip install --quiet --disable-pip-version-check --force-reinstall --require-hashes -r "$pip_requirement" >&2 ||
        refuse "pip $pip_version $security_problem. The upgrade to pip $secure_pip failed."
    rm -f "$pip_requirement"
}

# Install the requirements in the bootstrap environment unless it has their pinned versions
install_bootstrap_requirements() {
    if [ -n "$pinned" ] && [ -z "$latest" ] && pinned_installed; then
        return
    fi

    [ "$manager" = uv ] || upgrade_insecure_pip

    say "Install $requirements in $location"
    if [ "$manager" = uv ]; then
        # uv before 0.12.0 rejects a pre-release that only a dependency requires
        # (astral-sh/uv#19993). '--prerelease=allow' allows pre-releases of all packages.
        prerelease=""
        case $requirements in
            *[0-9][ab][0-9]* | *[0-9]rc[0-9]* | *[0-9].dev[0-9]*)
                case $(run_manager --version) in
                    uv\ 0.[0-9].* | uv\ 0.1[01].*) prerelease=--prerelease=allow ;;
                esac
                ;;
        esac
        eval "run_manager pip install --quiet --upgrade $prerelease --python \"\$python\" $requirements" >&2 ||
            die "cannot install $requirements (see --bootstrap-requirement)"
    else
        eval "\"\$python\" -m pip install --quiet --disable-pip-version-check --upgrade $requirements" >&2 ||
            die "cannot install $requirements (see --bootstrap-requirement)"
    fi
}

# Print and run `ewoks install` in the bootstrap environment
run_ewoks_install() {
    # The ewoks version of the workflow can be older than this option
    if [ "$allow_insecure" = 1 ] && "$python" -m ewoks install --help | grep -q -e --allow-insecure; then
        forwarded="$forwarded --allow-insecure"
    fi
    eval "set -- \"\$python\" -m ewoks install $forwarded"
    say "Run $(quote_all "$@")"

    # Printed by `ewoks install` before its summary
    EWOKS_INSTALL_SUMMARY_HEADER=$(
        printf 'Bootstrap environment\n'
        printf '  Python : %s\n' "$python"
        printf '  Install: %s\n' "$(quote_all "$@")"
        printf '  Remove : rm -rf %s' "$remove"
    )
    export EWOKS_INSTALL_SUMMARY_HEADER
    if [ ! -t 0 ] && (exec </dev/tty) 2>/dev/null; then
        # Confirmation prompts do not read stdin, which is this script with `curl | sh`
        exec "$@" </dev/tty
    fi
    exec "$@"
}

# Remove temporary files and, after a failure, explain how to install without this script
on_exit() {
    status=$?
    [ -z "$installer_dir" ] || rm -rf "$installer_dir"
    # Not after an interruption
    if [ "$status" != 0 ] && [ "$status" -lt 128 ] && [ "$explain_failure" = 1 ]; then
        say "The bootstrap failed. To install the workflow without the bootstrap script:"
        say "  1. Create a python${python_version:+ $python_version} environment and run in it: pip install $requirements"
        say "  2. Run in that environment: python -m ewoks install $forwarded"
    fi
    exit "$status"
}

# The whole script is parsed before it runs, which matters with `curl | sh`
main() {
    installer_dir=""
    explain_failure=0
    trap on_exit EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM

    parse_arguments "$@"
    select_manager
    read_workflow_requirements

    explain_failure=1
    ensure_manager
    check_manager
    create_bootstrap_environment
    install_bootstrap_requirements
    run_ewoks_install
}

main "$@"
