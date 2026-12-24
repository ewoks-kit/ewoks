.. _requirements:

Reproduce a workflow environment
================================

A :term:`workflow` stores the python environment it was created in as the ``requirements``
field of its ``graph`` field. ``ewoks install`` recreates that python environment in a
:term:`workflow environment`, and ``ewoks execute --env`` runs the :term:`workflow` in it. See
:ref:`Install and execute a workflow <install_tutorial>` for a step-by-step example.

What is stored
--------------

``ewoks convert`` and ``ewoks execute -o convert_destination=...`` store the
``requirements`` field of the ``graph`` field. It looks like this

.. literalinclude:: ../_snippets/requirements.json
    :language: json

Its fields are

.. include:: ../_snippets/requirements_fields.rst

Use ``--exclude-requirements`` to store nothing.

.. note::

    A :term:`workflow` that stores a list of requirements instead of the structure above is
    still supported: the list is parsed as a ``requirements.txt`` file.

Select a package manager
------------------------

``ewoks convert`` uses the :term:`package manager` of the current python environment. It is
detected from the environment variables and files that package managers leave behind, and
from the tool that installed most of the packages. Use ``--package-manager-name`` to select
one explicitly

.. code-block:: bash

    ewoks convert demo demo.json --test --package-manager-name uv

``ewoks install`` uses the :term:`package manager` that generated the requirements, unless it
is not installed on the machine. It installs the stored files of that :term:`package manager`.
When the requirements do not contain them, or installing them fails, it generates its own
files from the ``distributions`` list and installs those instead. Both installations are
confirmed separately unless ``--yes`` is provided

.. code-block:: bash

    ewoks install demo.json --yes --package-manager-name uv

``--package-manager-command`` provides the command that invokes the tool, for example when it
is not on the ``PATH`` or when a faster implementation should be used

.. code-block:: bash

    ewoks install demo.json --yes --package-manager-name conda \
        --package-manager-command micromamba

Choose the workflow environment
-------------------------------

.. code-block:: bash

    # a root directory of your choice instead of ~/.ewoks/envs
    ewoks install demo.json --yes --env-root /tmp/ewoks_envs

    # the directories of the package manager instead of ~/.ewoks/envs
    ewoks install demo.json --yes --native-dirs

    # a name of your choice instead of the workflow identifier
    ewoks install demo.json --yes --env-name demo-env

    # remove the workflow environment when it already exists
    ewoks install demo.json --yes --clean

    # another python version than the one stored in the requirements
    ewoks install demo.json --yes --python-version 3.12

    # add ewoks itself when the requirements do not contain it
    ewoks install demo.json --yes --with-ewoks

    # install in the current python environment instead of creating a workflow environment
    ewoks install demo.json --yes --in-place

The default name is the identifier of the :term:`workflow`, which is the ``id`` field of its
``graph`` field. A :term:`workflow` without an identifier gets a name derived from its
content.

When the :term:`workflow environment` already exists, ``ewoks install`` adds the requirements to
the packages in it. Use ``--clean`` to remove it first. Only a directory that contains a python
environment is removed.

.. _insecure_package_managers:

Insecure package managers
-------------------------

``ewoks install`` checks whether the :term:`package manager` trusts
`compromised certificates <https://discuss.python.org/t/109576>`_. When it does, an attacker on
the network can replace the packages that it downloads.

* pip before 26.2.2 and pixi before 0.82.1 trust these certificates.
* conda, mamba, micromamba and poetry read their certificates from a file. ``ewoks install``
  asks them for the path of that file, and checks the file. When they do not report a path, it
  prints a warning and continues.
* poetry before 2.3 does not report a path: upgrade it.
* mamba and micromamba report a path only when ``ssl_verify`` is set to a certificate file in
  their configuration. Otherwise you get the warning: upgrade ``ca-certificates`` and the
  certificates of the operating system yourself.
* uv does not trust these certificates.

``ewoks install`` upgrades an old pip in a :term:`workflow environment` before it uses it. It
stops in the other cases:

* There is no secure pip for Python 3.8 and 3.9. Use uv instead:

  .. code-block:: bash

      ewoks install demo.json --yes --package-manager-name uv

* Upgrade pixi, or the pip of the current python environment (``--in-place``), yourself.
* For conda, mamba, micromamba and poetry, the message gives the file with the compromised
  certificates. Upgrade the package that provides it: ``certifi``, ``ca-certificates`` or the
  certificates of the operating system.

With ``--allow-insecure``, ``ewoks install`` prints a warning in these cases and continues. It
still upgrades an old pip when that is possible:

.. code-block:: bash

    ewoks install demo.json --yes --allow-insecure

.. _install_directories:

Install directories
-------------------

``~`` is the home directory (``%USERPROFILE%`` on Windows). By default, ``ewoks install`` and
the :ref:`ewoks-install script <install_bootstrap>` install in ``~/.ewoks``. With
``--native-dirs``, the :term:`package manager` decides where the environments are, like when
you create them with the :term:`package manager` yourself. In both cases, the
:term:`package manager` keeps its caches and the python versions it downloads (uv) in its own
directories, for example ``~/.cache`` and ``~/.local/share/uv``. A :term:`workflow environment` can use a python
version from these directories.

.. list-table::
    :header-rows: 1
    :widths: 30 35 35

    * - What
      - Default
      - With ``--native-dirs``
    * - :term:`Workflow environment`
      - ``~/.ewoks/envs/<env name>``
      - see below
    * - Bootstrap environment (script only)
      - ``~/.ewoks/bootstrap/<package manager>/<bootstrap name>``
      - see below
    * - :term:`Package manager` that ``--install-package-manager`` installs (script only)
      - ``~/.ewoks/bootstrap/package-managers/<package manager>``
      - ``~/.ewoks/bootstrap/package-managers/<package manager>``

With ``--native-dirs``, the environments are

* pip-venv, uv and pixi: ``<name>`` in the directory in which you run the command, like
  ``python -m venv <name>``.
* conda: the named environment ``<name>``, in the environment directory of conda
  (``conda config --show envs_dirs``). ``conda activate <name>`` finds it.
* poetry: the project ``<name>`` in the directory in which you run the command. Poetry decides
  where the python environment of the project is: in ``poetry config virtualenvs.path``, or in
  ``<name>/.venv`` with ``poetry config virtualenvs.in-project true``.

``<name>`` is ``<env name>`` or ``<bootstrap name>``:

* ``<env name>``: the identifier of the :term:`workflow`, or the value of ``--env-name``.
* ``<bootstrap name>``: the versions of the bootstrap packages and of python, for example
  ``ewoks=7.0.0@ewokscore=5.1.0@python=3.12``. A package without a version in the
  :term:`workflow` gets ``latest``, for example ``ewoks=latest``. With
  ``--bootstrap-requirement``, the name is ``custom=<checksum>@python=<version>``.
* ``<package manager>``: ``pip-venv``, ``uv``, ``pixi``, ``conda`` or ``poetry``.

These options replace the directories above, also with ``--native-dirs``:

* ``--env-root DIR``: the :term:`workflow environment` is ``DIR/<env name>``.
* ``--bootstrap-dir DIR``: the bootstrap environment is
  ``DIR/<package manager>/<bootstrap name>``. The script installs the :term:`package manager`
  in ``DIR/package-managers/<package manager>``.

``ewoks install`` prints the ``ewoks execute --env`` command with the :term:`location` of the
:term:`workflow environment`. Do not give the python interpreter to ``--env``.

* pip-venv and conda: the location is the :term:`prefix` of the python environment.
* uv and poetry: the location is the project directory. The prefix is its ``.venv``
  directory. With ``--native-dirs``, poetry can put the prefix in a subdirectory of the
  directory that ``poetry config virtualenvs.path`` shows.
* pixi: the location is the workspace directory. The prefix is its
  ``.pixi/envs/<pixi environment>`` directory.

``ewoks install`` prints the command that removes the workflow environment.

Limitations
-----------

* ``--in-place`` is only supported by pip-venv and uv. The other package managers only install
  in an environment they created themselves.
* ``--python-version`` is a request: uv can provide any python version, conda and pixi provide
  the patch versions built by their channel, and pip-venv and poetry can only use the version of
  the python interpreter that creates the environment. A warning is emitted when the version
  cannot be provided.
* The stored requirements contain the files of a uv or poetry project only when the
  :term:`workflow` is saved with the python environment in the ``.venv`` directory of that
  project. Poetry creates its python environments in a different directory, unless
  ``poetry config virtualenvs.in-project true`` is set.
* The stored lock file is not compared with the installed python packages: packages that were
  added or removed after locking are not reflected in the stored files.
* A lock file is only read by a :term:`package manager` that understands its format version, so
  reproducing an environment can require a version of the tool that is at least as recent as
  the one that generated the requirements.
* poetry 1.8 or later is required. Older versions are reported as not available.
* A package installed from a local directory cannot be recreated elsewhere. This is reported as
  a warning when the requirements are generated.
