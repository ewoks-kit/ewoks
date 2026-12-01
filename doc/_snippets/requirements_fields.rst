* ``bootstrap``: the versions of :term:`ewoks` and of the engine that saved the
  :term:`workflow`: ``ewokscore`` for a ``.json`` or ``.yaml`` file and ``ewoksorange`` for an
  ``.ows`` file. The :ref:`ewoks-install script <install_bootstrap>` installs them to run
  ``ewoks install``.
* ``python``: the version, implementation, compiler and build of the python interpreter.
* ``system``: the name, release and version of the operating system, and the machine and
  processor of the hardware.
* ``distributions``: every installed python package with its version and, when it was not
  installed from the python package index, the git commit or the archive it came from. Any
  :term:`package manager` can recreate the environment from this list.
* ``manager``: the :term:`package manager` that generated the requirements, with the content
  of the files it needs to recreate the environment. pip-venv and conda store what the
  environment reports: ``requirements.txt`` (``pip freeze``) and ``environment.yml``
  (``conda env export``). uv, poetry and pixi store the project files of the environment
  when it has them: ``pyproject.toml`` and ``uv.lock`` for uv, ``pyproject.toml`` and
  ``poetry.lock`` for poetry, ``pixi.toml`` (or ``pyproject.toml``) and ``pixi.lock`` for
  pixi. Otherwise they store no files. Without files, the ``distributions`` list describes
  the environment.
