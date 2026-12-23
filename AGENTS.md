# Agent notes - DevCentr Projects

- D app using DUI/Dew and tgc (`versions "Tgc_default"`). Reusable widgets belong in DUI (`dlang-supplemental/dui`), not here.
- `source/projects/model.d` and `session.d` hold the logic and have no window code; keep them testable with plain unit tests.
- The window lives in `ui.d` (widgets) and `host.d` (GLFW + Vello, or the software backend for `--headless`).
- Run `dub test --compiler=ldc2` before committing. Tests render the UI with the software backend, so no window opens.
- GUI runs: one instance at a time, note its PID, kill it afterwards. Prefer `--headless --screenshot`.
- Do not reformat code. Write UTF-8 files with a UTF-8-aware tool, not PowerShell 5.1 `Set-Content` or `>`.
- The icon (`assets/icons/projects.ico`) is part of the app: exe resource, window icon, shortcut and installer all use it.
