# Changelog

## 0.1.0 (unreleased)

* Bumped the DUI pin to `0.8.20` so app borders stay untinted by default.

* A Projects command started from a file manager shows a notice window with the command output. The notice names the window `DevCentr Projects` and does not open it.

* Bumped the DUB pins to `dui ~>0.8.15` and `dew ~>0.1.31`.

* Support the `README.<locale>.<ext>` internationalization standard: discovers root and `readme/` variants with ISO 639/BCP 47 validation, auto-selects from `--locale` or the OS locale, renders an inline README card with a native language switcher (`SelectBox`), RTL badge, manual link-bar stripping, session-pinned locale preference, and sidebar language coverage tags.
* Scaffold: three-column Projects window (navigation tree, project content, context sidebar) built with DUI `TreeView` and `ThreePane`.
* Scans `<code root>/<host>/<owner>/<repo>` and `<owner>/.worktrees/*`; selecting a project analyses it automatically (branch, origin, stacks, tools, documents).
* Actions: open in File Explorer, copy path, open the origin on the web.
* App icon in the exe resource, window icon, Start menu shortcut and the WiX installer.
