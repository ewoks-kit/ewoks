.. _install_uv:

uv
==

End-to-end walk-through of `workflow installation and execution <../install.rst>`_
with `uv <https://docs.astral.sh/uv/>`_.

Install uv
----------

.. tabs::

    .. group-tab:: Linux

        .. code-block:: bash

            export UV_INSTALL_DIR=$HOME/.local/bin  # default when XDG_BIN_HOME and XDG_DATA_HOME are unset
            curl -LsSf https://astral.sh/uv/install.sh | INSTALLER_NO_MODIFY_PATH=1 sh
            export PATH=$UV_INSTALL_DIR:$PATH

    .. group-tab:: macOS

        .. code-block:: bash

            export UV_INSTALL_DIR=$HOME/.local/bin  # default when XDG_BIN_HOME and XDG_DATA_HOME are unset
            curl -LsSf https://astral.sh/uv/install.sh | INSTALLER_NO_MODIFY_PATH=1 sh
            export PATH=$UV_INSTALL_DIR:$PATH

    .. group-tab:: Windows

        .. code-block:: powershell

            $env:UV_INSTALL_DIR = "$env:USERPROFILE\.local\bin"  # default directory
            irm https://astral.sh/uv/install.ps1 | iex
            $env:PATH = "$env:UV_INSTALL_DIR;$env:PATH"

Producer side
-------------

A :term:`workflow` with requirements comes from one of two sources.

Download the demo workflow
++++++++++++++++++++++++++

Download the demo :term:`workflow` of this documentation

.. tabs::

    .. group-tab:: Linux

        .. code-block:: bash

            curl -LsSfO |docs_url|/demo.json

    .. group-tab:: macOS

        .. code-block:: bash

            curl -LsSfO |docs_url|/demo.json

    .. group-tab:: Windows

        .. code-block:: powershell

            irm |docs_url|/demo.json -OutFile demo.json

Use your own workflow
+++++++++++++++++++++

Create a uv project, add :term:`ewoks` and ``mytasks`` to it and store your :term:`workflow`
with the packages of its environment as its ``requirements``. The ``pyproject.toml`` and
``uv.lock`` of the project are stored as well.

* ``mytasks``: the packages that provide the :term:`tasks <Task>` of your :term:`workflow`.
* ``myworkflow.json``: your :term:`workflow`. See :doc:`how to create a workflow <../create_workflow>`.

.. tabs::

    .. group-tab:: Linux

        .. code-block:: bash

            uv init ewoks_producer
            uv add --project ewoks_producer ewoks mytasks
            uv run --project ewoks_producer ewoks convert myworkflow.json myworkflow_requirements.json

    .. group-tab:: macOS

        .. code-block:: bash

            uv init ewoks_producer
            uv add --project ewoks_producer ewoks mytasks
            uv run --project ewoks_producer ewoks convert myworkflow.json myworkflow_requirements.json

    .. group-tab:: Windows

        .. code-block:: powershell

            uv init ewoks_producer
            uv add --project ewoks_producer ewoks mytasks
            uv run --project ewoks_producer ewoks convert myworkflow.json myworkflow_requirements.json

Re-producer side
----------------

Only ``ewoks`` itself is needed to recreate the python environment of ``demo.json``

.. tabs::

    .. group-tab:: Linux

        .. code-block:: bash

            uv init ewoks_reproducer
            uv add --project ewoks_reproducer ewoks
            uv run --project ewoks_reproducer ewoks install demo.json --yes --env-root /tmp/ewoks_envs

    .. group-tab:: macOS

        .. code-block:: bash

            uv init ewoks_reproducer
            uv add --project ewoks_reproducer ewoks
            uv run --project ewoks_reproducer ewoks install demo.json --yes --env-root /tmp/ewoks_envs

    .. group-tab:: Windows

        .. code-block:: powershell

            uv init ewoks_reproducer
            uv add --project ewoks_reproducer ewoks
            uv run --project ewoks_reproducer ewoks install demo.json --yes --env-root "$env:TEMP\ewoks_envs"

The :term:`workflow environment` is a uv project in ``/tmp/ewoks_envs/demo`` (``$env:TEMP\ewoks_envs\demo`` on Windows) with the
virtual environment in its ``.venv`` directory.

Alternatively, the :ref:`ewoks-install script <install_bootstrap>` recreates the
:term:`workflow environment` without a python environment with :term:`ewoks`

.. tabs::

    .. group-tab:: Linux

        .. code-block:: bash

            curl -LsSf |docs_url|/ewoks-install.sh | sh -s -- demo.json

    .. group-tab:: macOS

        .. code-block:: bash

            curl -LsSf |docs_url|/ewoks-install.sh | sh -s -- demo.json

    .. group-tab:: Windows

        .. code-block:: powershell

            & ([scriptblock]::Create((irm |docs_url|/ewoks-install.ps1))) demo.json

It selects the :term:`package manager` itself and prints the command to execute the
:term:`workflow` in the :term:`workflow environment` it creates.

Execute the workflow
--------------------

.. tabs::

    .. group-tab:: Linux

        .. code-block:: bash

            uv run --project ewoks_reproducer ewoks execute --env /tmp/ewoks_envs/demo demo.json --outputs=all

    .. group-tab:: macOS

        .. code-block:: bash

            uv run --project ewoks_reproducer ewoks execute --env /tmp/ewoks_envs/demo demo.json --outputs=all

    .. group-tab:: Windows

        .. code-block:: powershell

            uv run --project ewoks_reproducer ewoks execute --env "$env:TEMP\ewoks_envs\demo" demo.json --outputs=all

Clean up
--------

.. tabs::

    .. group-tab:: Linux

        .. code-block:: bash

            rm -rf ewoks_producer ewoks_reproducer /tmp/ewoks_envs demo.json

    .. group-tab:: macOS

        .. code-block:: bash

            rm -rf ewoks_producer ewoks_reproducer /tmp/ewoks_envs demo.json

    .. group-tab:: Windows

        .. code-block:: powershell

            Remove-Item -Recurse -Force ewoks_producer, ewoks_reproducer, "$env:TEMP\ewoks_envs", demo.json
