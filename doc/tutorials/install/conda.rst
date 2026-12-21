.. _install_conda:

conda
=====

End-to-end walk-through with `conda <https://docs.conda.io/>`_. Conda installs python itself,
so the :term:`workflow environment` can have another python version than the python that
recreates it.

Install conda
-------------

`Miniforge <https://github.com/conda-forge/miniforge>`_ is a conda installation configured
with the conda-forge channel

.. tabs::

    .. group-tab:: Linux

        .. code-block:: bash

            export CONDA_ROOT=$HOME/miniforge3
            curl -LsSf -o /tmp/miniforge.sh https://github.com/conda-forge/miniforge/releases/latest/download/Miniforge3-Linux-x86_64.sh
            bash /tmp/miniforge.sh -b -p $CONDA_ROOT
            source $CONDA_ROOT/etc/profile.d/conda.sh

    .. group-tab:: macOS

        .. code-block:: bash

            export CONDA_ROOT=$HOME/miniforge3
            curl -LsSf -o /tmp/miniforge.sh https://github.com/conda-forge/miniforge/releases/latest/download/Miniforge3-MacOSX-arm64.sh
            bash /tmp/miniforge.sh -b -p $CONDA_ROOT
            source $CONDA_ROOT/etc/profile.d/conda.sh

    .. group-tab:: Windows

        .. code-block:: powershell

            $env:CONDA_ROOT = "$env:USERPROFILE\miniforge3"
            irm https://github.com/conda-forge/miniforge/releases/latest/download/Miniforge3-Windows-x86_64.exe -OutFile miniforge.exe
            Start-Process -Wait -FilePath .\miniforge.exe -ArgumentList "/S", "/D=$env:CONDA_ROOT"
            & "$env:CONDA_ROOT\shell\condabin\conda-hook.ps1"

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

Create an environment, install :term:`ewoks` and ``mytasks`` in it and store your
:term:`workflow` with the packages of that environment as its ``requirements``

* ``mytasks``: the packages that provide the :term:`tasks <Task>` of your :term:`workflow`.
* ``myworkflow.json``: your :term:`workflow`. See :doc:`how to create a workflow <../create_workflow>`.

.. tabs::

    .. group-tab:: Linux

        .. code-block:: bash

            conda create --yes --prefix ewoks_producer python pip
            conda activate ./ewoks_producer
            pip install ewoks mytasks
            ewoks convert myworkflow.json myworkflow_requirements.json
            conda deactivate

    .. group-tab:: macOS

        .. code-block:: bash

            conda create --yes --prefix ewoks_producer python pip
            conda activate ./ewoks_producer
            pip install ewoks mytasks
            ewoks convert myworkflow.json myworkflow_requirements.json
            conda deactivate

    .. group-tab:: Windows

        .. code-block:: powershell

            conda create --yes --prefix ewoks_producer python pip
            conda activate .\ewoks_producer
            pip install ewoks mytasks
            ewoks convert myworkflow.json myworkflow_requirements.json
            conda deactivate

Re-producer side
----------------

Only ``ewoks`` itself is needed to recreate the python environment of ``demo.json``

.. tabs::

    .. group-tab:: Linux

        .. code-block:: bash

            conda create --yes --prefix ewoks_reproducer python pip
            conda activate ./ewoks_reproducer
            pip install ewoks
            ewoks install demo.json --yes --env-root /tmp/ewoks_envs

    .. group-tab:: macOS

        .. code-block:: bash

            conda create --yes --prefix ewoks_reproducer python pip
            conda activate ./ewoks_reproducer
            pip install ewoks
            ewoks install demo.json --yes --env-root /tmp/ewoks_envs

    .. group-tab:: Windows

        .. code-block:: powershell

            conda create --yes --prefix ewoks_reproducer python pip
            conda activate .\ewoks_reproducer
            pip install ewoks
            ewoks install demo.json --yes --env-root "$env:TEMP\ewoks_envs"

The :term:`workflow environment` is a conda environment in ``/tmp/ewoks_envs/demo`` (``$env:TEMP\ewoks_envs\demo`` on Windows). Without
``--env-root`` it is created in ``~/.ewoks/envs``. Add ``--native-dirs`` to create it in the
first environment directory of conda, where ``conda activate demo`` finds it.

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

            ewoks execute --env /tmp/ewoks_envs/demo demo.json --outputs=all

    .. group-tab:: macOS

        .. code-block:: bash

            ewoks execute --env /tmp/ewoks_envs/demo demo.json --outputs=all

    .. group-tab:: Windows

        .. code-block:: powershell

            ewoks execute --env "$env:TEMP\ewoks_envs\demo" demo.json --outputs=all

Clean up
--------

.. tabs::

    .. group-tab:: Linux

        .. code-block:: bash

            conda deactivate
            rm -rf ewoks_producer ewoks_reproducer /tmp/ewoks_envs demo.json

    .. group-tab:: macOS

        .. code-block:: bash

            conda deactivate
            rm -rf ewoks_producer ewoks_reproducer /tmp/ewoks_envs demo.json

    .. group-tab:: Windows

        .. code-block:: powershell

            conda deactivate
            Remove-Item -Recurse -Force ewoks_producer, ewoks_reproducer, "$env:TEMP\ewoks_envs", demo.json

.. note::

    ``mamba`` and ``micromamba`` are faster implementations of conda. Use
    ``--package-manager-command micromamba`` to let ``ewoks install`` invoke one of them.
