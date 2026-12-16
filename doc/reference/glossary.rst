Glossary
--------

.. glossary:: 
    :sorted:

    Ewoks
        Ewoks is an extensible meta :term:`workflow` system which supports executing :term:`workflows <Workflow>` on different :term:`execution engines <Execution engine>`. Ewoks can be extended to support new :term:`execution engines <Execution engine>`. Ewoks currently supports 4 :term:`workflow` :term:`execution engines <Execution engine>`.

    Ewoksweb
        Ewoksweb is a web application for editing and executing :term:`Ewoks` :term:`workflows <Workflow>` in a web browser.

    Links
        Links are unidirectional relationships between two :term:`Nodes` to be able to sequence their execution and pass data between the nodes.

    Nodes
        Nodes are the representation of :term:`tasks <Task>` in :term:`Ewoks` :term:`workflows <Workflow>`. They can have 1 or more input and output parameters. Input and output parameters can be required or optional.

    Task
        Tasks implement :term:`Nodes`. Tasks can be impemented in a variety of ways e.g. as a python function, jupyter notebook, or script.

    Worker
        A worker is an implementation of a process capable of executing :term:`Ewoks` :term:`workflows <Workflow>`, either locally or remotely by submitting them to a batch scheduler.

    Workflow
        A workflow is a sequence of high level steps for processing data or controlling hardware. Workflows are presented as a graph of :term:`Nodes` and :term:`Links`.

    Execution engine
        An execution engine is the underlying software used to execute the :term:`workflow`. :term:`Ewoks` supports multiple execution engines: pypushflow, orange, dask and the ewoks internal excution engine.

    Package manager
        A package manager creates python environments and installs packages in them. :term:`Ewoks` supports pip with venv, uv, poetry, conda and pixi. Ewoks uses a package manager to describe the python environment in which you created a :term:`workflow`. Ewoks also uses a package manager to recreate this python environment as a :term:`workflow environment`.

    Python environment
        A python environment is a python interpreter and the python packages that are installed for it. Examples are a virtual environment (``python -m venv``) and a conda environment.

    Prefix
        The prefix is the root directory of a :term:`python environment`. It contains the python interpreter and the installed packages. On Linux and macOS, the python interpreter is in ``bin``. On Windows, the python interpreter of a virtual environment is in ``Scripts``. The python interpreter of other python environments on Windows is in the prefix. In a running python interpreter, ``sys.prefix`` gives the prefix.

    Workflow environment
        A workflow environment is a :term:`python environment` for a :term:`workflow`. For uv, poetry and pixi, it also includes the files of the :term:`package manager` that describe the python environment. ``ewoks install`` creates a workflow environment. ``ewoks execute --env <location>`` executes a :term:`workflow` in the workflow environment at this :term:`location`. The content of a workflow environment depends on the package manager:

        * pip with venv and conda: only the python environment.
        * uv and poetry: a project with its python environment. The project contains ``pyproject.toml`` and a lock file.
        * pixi: a workspace with one of its python environments. The workspace contains ``pixi.toml`` and ``pixi.lock``.

    Location
        The location of a :term:`workflow environment` is one of these directories:

        * uv and poetry: the project directory, with the files of the :term:`package manager`.
        * pixi: the workspace directory, with the files of the package manager.
        * pip with venv and conda: the :term:`prefix`.

        For uv and poetry, the prefix is the ``.venv`` directory in the location. For pixi, the prefix is the ``.pixi/envs/<name>`` directory in the location. Poetry can also put the prefix in a subdirectory of the directory that ``poetry config virtualenvs.path`` shows.

    blissdata
        `Blissdata <https://bliss.gitlab-pages.esrf.fr/blissdata>`_ is an API for accessing data from BLISS in memory.
