* ``created`` is the date and time when the requirements were generated.
* ``system`` contains the name, release and version of the operating system, and the machine
  and processor of the hardware.
* ``python`` contains the version, implementation, compiler and build of the python
  interpreter, and two more fields:

  * ``bootstrap`` contains the versions of :term:`ewoks` and of the engine that saved the
    :term:`workflow` (``ewokscore`` for a ``.json`` or ``.yaml`` file, ``ewoksorange`` for an
    ``.ows`` file). The :ref:`ewoks-install script <install_bootstrap>` installs them to run
    ``ewoks install``.
  * ``distributions`` lists every installed python package with its version and, when it was
    not installed from the python package index, the git commit or the archive it came from.
    Any :term:`package manager` can recreate the environment from this list.

* ``manager`` contains the name and version of the :term:`package manager` that generated
  the requirements, and the files it needs to recreate the environment. These files
  depend on the package manager. pip-venv stores ``requirements.txt`` (from
  ``pip freeze``) and conda stores ``environment.yml`` (from ``conda env export``). uv,
  poetry and pixi store the project files of the environment (``pyproject.toml`` and
  ``uv.lock`` for uv, ``pyproject.toml`` and ``poetry.lock`` for poetry, ``pixi.toml`` or
  ``pyproject.toml`` and ``pixi.lock`` for pixi). When the environment has no project
  files, uv, poetry and pixi store no files, and the ``distributions`` list describes the
  environment.
