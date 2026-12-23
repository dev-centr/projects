<img src="assets/icons/projects-mark.png" alt="DevCentr Projects icon" width="64" align="right">

# DevCentr Projects

Browse your repositories and worktrees in three columns: a navigation tree (host, owner, repository), the selected
project in the middle, and a context sidebar with actions and details on the right. Selecting a project runs the core
analyses at once (branch, remote, detected stacks, attached tools, documents). There is no separate analysis page.

DevCentr Home launches this app. It is written in D with DUI/Dew and tgc.

## Run

```powershell
DevCentrProjects                         # code root from CODE_ROOT, else ~/code
DevCentrProjects --root Z:\code          # choose the code root
DevCentrProjects --project Z:\code\github.com\dev-centr\projects   # start with a project selected
DevCentrProjects --headless --screenshot out.png [--theme light|dark]  # no window; software render to PNG
```

The code root holds host folders (`github.com`), which hold owners, which hold repositories. Linked worktrees are read
from `<owner>/.worktrees/*`.

## Build and test

```powershell
dub test --compiler=ldc2                       # unit tests (model, session, UI render checks)
$env:VELLO_BRIDGE_DIR = "<folder with vello_bridge.lib>"
dub build -c windowed --compiler=ldc2 --build=release
pwsh scripts\build-windows-installer.ps1       # per-user MSI in dist\ (needs WiX and the Windows SDK rc.exe)
```

`dub.selections.json` points DUI at the local `dui-wish-components` worktree, which holds the `TreeView` and
`ThreePane` components this app uses. Switch it back to a registry version once those ship in a DUI release.

## Icon

`assets/icons/projects-mark.svg` is the source. `projects.ico` is linked into the exe through
`assets/windows/projects.rc`, set as the window icon at start-up, and used by the installer and the Start menu shortcut.

## License

See [LICENSE](LICENSE).
