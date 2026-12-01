.. _install_tutorial:

Install and execute a workflow
==============================

A :term:`workflow` needs the python packages of its :term:`tasks <Task>` to be installed.
:term:`Ewoks` can store the python environment in which a :term:`workflow` was created inside
the :term:`workflow` itself and recreate that environment later, on another machine or at
another time.

Reproducing an environment has two sides:

* the *producer* creates the :term:`workflow` and stores its environment,
* the *re-producer* receives the :term:`workflow`, recreates that environment and executes the :term:`workflow` in it.

Both sides use a :term:`package manager`. They do not need the same one: the stored environment
contains the installed python packages, which any :term:`package manager` can install. See
:ref:`the how-to guide on reproducing a workflow environment <requirements>` to select a
:term:`package manager`.

The sections below explain each side in more detail. See the :ref:`CLI reference <cli>` for all arguments.

Producer side
-------------

The producer stores the current python environment in the :term:`workflow` file with ``ewoks convert``:

.. code-block:: bash

    ewoks convert demo demo.json --test

In ``demo.json``, the environment is in the ``requirements`` field of the ``graph`` field. The field looks like this, with the packages and versions of your own environment:

.. literalinclude:: ../_snippets/requirements.json
    :language: json

* ``bootstrap`` contains the versions of :term:`ewoks` and of the engine that saved the
  :term:`workflow`: ``ewokscore`` for a ``.json`` or ``.yaml`` file and ``ewoksorange`` for an
  ``.ows`` file.
* ``python`` is the python interpreter: its version, implementation, compiler and build.
* ``system`` is the operating system and the hardware: its name, release, version, machine
  and processor.
* ``distributions`` lists the installed python packages. Any :term:`package manager` can
  recreate the environment from this list.
* ``manager`` is the :term:`package manager` that generated the requirements. Its ``files``
  are what the package manager needs to recreate the environment exactly. pip-venv and
  conda store what the environment reports (``pip freeze``, ``conda env export``). uv,
  poetry and pixi store the project files of the environment, for example a
  ``pyproject.toml`` and a lock file, and store nothing when there are none. Without
  ``files``, the ``distributions`` list describes the environment.

Use ``ewoks convert --exclude-requirements`` to store nothing.

Re-producer side
----------------

The re-producer installs the environment, executes the :term:`workflow` in it and removes the environment when it is not needed anymore.

Install with ewoks
++++++++++++++++++

``ewoks install`` creates a python environment for the :term:`workflow`.

.. code-block:: bash

    ewoks install demo.json --yes --env-root /tmp/ewoks_envs

Without ``--yes``, ``ewoks install`` lists the packages it will install and asks you to confirm the installation. ``--env-root`` creates the environment in the given directory. Without it, ``ewoks install`` creates the environment where the :term:`package manager` creates named environments.

When the installation is done, three commands are printed: one to start the python interpreter of the new environment, one to execute the :term:`workflow` in it and one to remove the environment.

.. code-block:: text

    Installed requirements for demo.json
      Python : /tmp/ewoks_envs/demo/bin/python
      Execute: /tmp/ewoks_envs/demo/bin/python -m ewoks execute /home/user/demo.json
      Remove : rm -rf /tmp/ewoks_envs/demo

Install without ewoks
+++++++++++++++++++++

``ewoks install`` needs a python environment with :term:`ewoks`. On a machine that has a :term:`package manager` but no :term:`ewoks`, the :ref:`ewoks-install script <install_bootstrap>` creates the environment of the :term:`workflow` instead. For example:

.. code-block:: bash

    curl -LsSf |docs_url|/ewoks-install.sh | sh -s -- demo.json --yes --env-root /tmp/ewoks_envs

Execute the workflow
++++++++++++++++++++

``ewoks execute --env`` executes the :term:`workflow` with the python interpreter of the
environment that ``ewoks install`` created, instead of the current one.

.. code-block:: bash

    ewoks execute --env /tmp/ewoks_envs/demo demo.json --outputs=all

To execute the :term:`workflow`, the environment needs :term:`ewoks`. The environment contains :term:`ewoks` when the :term:`workflow` was converted in an environment with :term:`ewoks`. Otherwise, ``ewoks install`` prints ``the environment has no ewoks`` instead of the command to execute the :term:`workflow`. In that case, run ``ewoks install`` again with ``--with-ewoks`` to add :term:`ewoks` to the environment of the :term:`workflow`.

The versions stored in the :term:`workflow` are kept, except when they come from project files that allow other versions: a warning then lists the versions that changed.

Remove the environment
++++++++++++++++++++++

The environment is a normal directory, so removing it is enough. ``ewoks install`` prints the command to remove it:

.. code-block:: bash

    rm -rf /tmp/ewoks_envs/demo

Walk-through per package manager
--------------------------------

Each walk-through goes through both sides with one :term:`package manager`, with tabs for Linux, macOS and Windows.

.. toctree::
    :maxdepth: 1

    install/pip_venv
    install/uv
    install/poetry
    install/conda
    install/pixi

Limitations and caveats
-----------------------

Recreating the environment does not guarantee that the :term:`workflow` can be installed or executed. See :ref:`Limitations and caveats <install_troubleshooting>`.

.. toctree::
    :hidden:

    install/bootstrap
    install/troubleshooting
