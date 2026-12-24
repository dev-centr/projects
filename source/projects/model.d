/// Scans a code root for projects and analyses one selected project.
///
/// This module has no UI dependency, so it is covered by plain unit tests.
module projects.model;

import std.algorithm : canFind, endsWith, map, sort, startsWith;
import std.array : array, split;
import std.file : DirEntry, SpanMode, dirEntries, exists, isDir, isFile, readText;
import std.path : baseName, buildNormalizedPath, buildPath, dirName, isAbsolute;
import std.string : indexOf, strip, toLower;

import projects.readme_i18n;

/// What a node in the navigation tree stands for.
enum NavKind : ubyte
{
    host,
    owner,
    repo,
    worktreeGroup,
    worktree,
}

/// One row of the navigation tree. Ids are stable across rescans.
struct NavNode
{
    string id;
    string label;
    string path; /// Folder on disk ("" for groups).
    NavKind kind;
    NavNode[] children;
}

/// A repository (or linked worktree) found under an owner folder.
struct RepoEntry
{
    string name;
    string path;
    bool isWorktree;
}

struct OwnerEntry
{
    string name;
    string path;
    RepoEntry[] repos;
    RepoEntry[] worktrees; /// From `<owner>/.worktrees/*`.
}

struct HostEntry
{
    string name;
    string path;
    OwnerEntry[] owners;
}

struct CodeIndex
{
    string root;
    HostEntry[] hosts;

    size_t repoCount() const @safe pure nothrow @nogc
    {
        size_t n;
        foreach (ref h; hosts)
            foreach (ref o; h.owners)
                n += o.repos.length;
        return n;
    }

    size_t worktreeCount() const @safe pure nothrow @nogc
    {
        size_t n;
        foreach (ref h; hosts)
            foreach (ref o; h.owners)
                n += o.worktrees.length;
        return n;
    }

    size_t ownerCount() const @safe pure nothrow @nogc
    {
        size_t n;
        foreach (ref h; hosts)
            n += h.owners.length;
        return n;
    }
}

/// Results of the automatic analyses that run when a project is selected.
struct ProjectAnalysis
{
    string path;
    string name;
    bool valid; /// The folder exists.
    bool isGitRepo;
    bool isWorktree; /// `.git` is a file pointing at the main repository.
    string branch; /// Branch name, or a short commit id when HEAD is detached.
    string remoteUrl; /// `origin` url, if any.
    string[] stacks; /// For example "D (dub)", "Node.js".
    string[] tools; /// For example "GitHub Actions", "DevCentr".
    string[] docs; /// README, AGENTS.md, CHANGELOG, LICENSE that exist.
    ReadmeSet readmes; /// Discovered localized README variants (`README.<locale>.<ext>`).
    string[] entries; /// Top-level entries, folders first, "/" suffix on folders.
}

/// Marker files and folders that identify a technology stack.
private struct Marker
{
    string file;
    string label;
}

private immutable Marker[] stackMarkers = [
    Marker("dub.sdl", "D (dub)"),
    Marker("dub.json", "D (dub)"),
    Marker("package.json", "Node.js"),
    Marker("pnpm-lock.yaml", "pnpm"),
    Marker("Cargo.toml", "Rust"),
    Marker("go.mod", "Go"),
    Marker("pyproject.toml", "Python"),
    Marker("requirements.txt", "Python"),
    Marker("pubspec.yaml", "Dart / Flutter"),
    Marker("CMakeLists.txt", "C / C++ (CMake)"),
    Marker("Gemfile", "Ruby"),
    Marker("pom.xml", "Java (Maven)"),
    Marker("build.gradle", "Java (Gradle)"),
    Marker("antora-playbook.yml", "Antora"),
    Marker("antora.yml", "Antora"),
    Marker("main.tf", "OpenTofu / Terraform"),
];

private immutable Marker[] toolMarkers = [
    Marker(".github/workflows", "GitHub Actions"),
    Marker(".github/dependabot.yml", "Dependabot"),
    Marker(".devcentr.kdl", "DevCentr"),
    Marker(".cursor", "Cursor rules"),
    Marker(".vscode", "VS Code settings"),
    Marker("Dockerfile", "Docker"),
    Marker(".editorconfig", "EditorConfig"),
];

private immutable string[] docNames = [
    "README.md", "README.adoc", "AGENTS.md", "CHANGELOG.md", "CHANGELOG.adoc", "CONTRIBUTING.md", "LICENSE",
];

/// Default code root: `CODE_ROOT` when set, otherwise `~/code`.
string defaultCodeRoot(string codeRootEnv, string homeDir) @safe
{
    if (codeRootEnv.length)
        return codeRootEnv;
    if (homeDir.length)
        return buildPath(homeDir, "code");
    return ".";
}

private bool isGitPath(string dir) @trusted
{
    const g = buildPath(dir, ".git");
    return exists(g);
}

private string[] subDirs(string dir) @trusted
{
    string[] names;
    try
    {
        foreach (DirEntry e; dirEntries(dir, SpanMode.shallow, false))
        {
            if (e.isDir)
                names ~= baseName(e.name);
        }
    }
    catch (Exception)
    {
    }
    names.sort!((a, b) => toLower(a) < toLower(b));
    return names;
}

/// A host folder has a dot in its name, like `github.com`.
bool looksLikeHost(string folderName) @safe pure nothrow @nogc
{
    foreach (c; folderName)
        if (c == '.')
            return folderName.length > 1 && folderName[0] != '.';
    return false;
}

private OwnerEntry scanOwner(string hostPath, string ownerName) @trusted
{
    OwnerEntry o;
    o.name = ownerName;
    o.path = buildPath(hostPath, ownerName);
    foreach (n; subDirs(o.path))
    {
        if (n == ".worktrees")
        {
            foreach (w; subDirs(buildPath(o.path, n)))
            {
                const wp = buildPath(o.path, n, w);
                if (isGitPath(wp))
                    o.worktrees ~= RepoEntry(w, wp, true);
            }
            continue;
        }
        if (n.length && n[0] == '.')
            continue;
        const rp = buildPath(o.path, n);
        if (isGitPath(rp))
            o.repos ~= RepoEntry(n, rp, false);
    }
    return o;
}

/// Index every host/owner/repo under `root`. When `root` itself looks like a host
/// (`.../github.com`) it is treated as the single host.
CodeIndex scanCodeRoot(string root) @trusted
{
    CodeIndex idx;
    idx.root = root;
    if (!exists(root) || !isDir(root))
        return idx;
    string[] hostNames;
    string hostBase = root;
    if (looksLikeHost(baseName(buildNormalizedPath(root))))
    {
        hostBase = dirName(buildNormalizedPath(root));
        hostNames = [baseName(buildNormalizedPath(root))];
    }
    else
    {
        foreach (n; subDirs(root))
            if (looksLikeHost(n))
                hostNames ~= n;
    }
    foreach (hn; hostNames)
    {
        HostEntry h;
        h.name = hn;
        h.path = buildPath(hostBase, hn);
        foreach (on; subDirs(h.path))
        {
            if (on.length && on[0] == '.')
                continue;
            auto o = scanOwner(h.path, on);
            if (o.repos.length || o.worktrees.length)
                h.owners ~= o;
        }
        if (h.owners.length)
            idx.hosts ~= h;
    }
    return idx;
}

private bool matches(string haystack, string needleLower) @safe
{
    return needleLower.length == 0 || toLower(haystack).indexOf(needleLower) >= 0;
}

/// Build the navigation tree, keeping only entries that match `query` (case-insensitive,
/// matched against owner, repository and worktree names). An owner that matches keeps all its repos.
NavNode[] buildNavTree(const CodeIndex idx, string query = "") @safe
{
    const q = toLower(strip(query));
    NavNode[] hosts;
    foreach (ref h; idx.hosts)
    {
        NavNode hn = NavNode("host:" ~ h.name, h.name, h.path, NavKind.host);
        foreach (ref o; h.owners)
        {
            const ownerHit = matches(o.name, q);
            NavNode on = NavNode("owner:" ~ h.name ~ "/" ~ o.name, o.name, o.path, NavKind.owner);
            foreach (ref r; o.repos)
                if (ownerHit || matches(r.name, q))
                    on.children ~= NavNode("repo:" ~ r.path, r.name, r.path, NavKind.repo);
            NavNode group = NavNode("worktrees:" ~ o.path, "Worktrees", "", NavKind.worktreeGroup);
            foreach (ref w; o.worktrees)
                if (ownerHit || matches(w.name, q))
                    group.children ~= NavNode("worktree:" ~ w.path, w.name, w.path, NavKind.worktree);
            if (group.children.length)
                on.children ~= group;
            if (on.children.length)
                hn.children ~= on;
        }
        if (hn.children.length)
            hosts ~= hn;
    }
    return hosts;
}

/// Find a node by id (depth first).
const(NavNode)* findNode(const(NavNode)[] nodes, string id) @trusted
{
    foreach (ref n; nodes)
    {
        if (n.id == id)
            return &n;
        if (auto c = findNode(n.children, id))
            return c;
    }
    return null;
}

/// Find the node whose folder is `path` (compared after normalizing, case-insensitive on Windows).
const(NavNode)* findNodeByPath(const(NavNode)[] nodes, string path) @trusted
{
    if (path.length == 0)
        return null;
    const want = normalizeForCompare(path);
    foreach (ref n; nodes)
    {
        if (n.path.length && normalizeForCompare(n.path) == want)
            return &n;
        if (auto c = findNodeByPath(n.children, path))
            return c;
    }
    return null;
}

private string normalizeForCompare(string p) @safe
{
    version (Windows)
        return toLower(buildNormalizedPath(p));
    else
        return buildNormalizedPath(p);
}

/// Turn a git remote url into a browsable https url: `git@github.com:a/b.git` and
/// `https://github.com/a/b.git` both give `https://github.com/a/b`. Returns "" for anything else.
string remoteToWebUrl(string remote) @safe
{
    auto r = strip(remote);
    if (r.endsWith(".git"))
        r = r[0 .. $ - 4];
    if (r.startsWith("git@"))
    {
        const colon = r.indexOf(':');
        if (colon < 5)
            return "";
        return "https://" ~ r[4 .. colon] ~ "/" ~ r[colon + 1 .. $];
    }
    if (r.startsWith("ssh://git@"))
        return "https://" ~ r["ssh://git@".length .. $];
    if (r.startsWith("https://") || r.startsWith("http://"))
        return r;
    return "";
}

/// Ids of every node that has children, so a tree can start fully or partly open.
string[] branchIds(const(NavNode)[] nodes) @safe
{
    string[] ids;
    foreach (ref n; nodes)
    {
        if (n.children.length)
        {
            ids ~= n.id;
            ids ~= branchIds(n.children);
        }
    }
    return ids;
}

/// Ids of the ancestors of node `id`, outermost first, so a preselected project is visible.
/// Returns an empty array for a root node or an unknown id.
string[] ancestorIds(const(NavNode)[] nodes, string id) @safe
{
    string[] chain;
    collectAncestors(nodes, id, chain);
    return chain;
}

private bool collectAncestors(const(NavNode)[] nodes, string id, ref string[] chain) @safe
{
    foreach (ref n; nodes)
    {
        if (n.id == id)
            return true;
        if (collectAncestors(n.children, id, chain))
        {
            chain = n.id ~ chain;
            return true;
        }
    }
    return false;
}

/// Resolve the real git directory of a checkout. For a linked worktree `.git` is a file
/// containing `gitdir: <path>`.
string resolveGitDir(string projectPath) @trusted
{
    const g = buildPath(projectPath, ".git");
    if (!exists(g))
        return "";
    if (isDir(g))
        return g;
    try
    {
        const t = strip(readText(g));
        enum prefix = "gitdir:";
        if (t.startsWith(prefix))
        {
            auto p = strip(t[prefix.length .. $]);
            if (!isAbsolute(p))
                p = buildNormalizedPath(projectPath, p);
            return p;
        }
    }
    catch (Exception)
    {
    }
    return "";
}

/// Branch name from `HEAD` text: `ref: refs/heads/main` gives "main"; a bare commit id gives its first 7 characters.
string branchFromHead(string headText) @safe
{
    const t = strip(headText);
    enum refPrefix = "ref:";
    if (t.startsWith(refPrefix))
    {
        auto r = strip(t[refPrefix.length .. $]);
        enum heads = "refs/heads/";
        if (r.startsWith(heads))
            return r[heads.length .. $];
        return r;
    }
    return t.length > 7 ? t[0 .. 7] : t;
}

/// The `origin` url from the text of a git config file ("" when there is none).
string originUrlFromConfig(string configText) @safe
{
    import std.string : lineSplitter;
    bool inOrigin;
    foreach (raw; configText.lineSplitter)
    {
        const line = strip(raw);
        if (line.startsWith("["))
        {
            inOrigin = line == "[remote \"origin\"]";
            continue;
        }
        if (inOrigin && line.startsWith("url"))
        {
            const eq = line.indexOf('=');
            if (eq > 0)
                return strip(line[eq + 1 .. $]);
        }
    }
    return "";
}

private string readSmall(string path) @trusted
{
    try
        return readText(path);
    catch (Exception)
        return "";
}

private void addUnique(ref string[] list, string v) @safe
{
    if (!list.canFind(v))
        list ~= v;
}

/// Run the core analyses for one folder. Cheap and synchronous: marker files, `.git` files, a directory listing.
ProjectAnalysis analyzeProject(string path) @trusted
{
    ProjectAnalysis a;
    a.path = path;
    a.name = baseName(buildNormalizedPath(path));
    if (!exists(path) || !isDir(path))
        return a;
    a.valid = true;

    const dotGit = buildPath(path, ".git");
    a.isGitRepo = exists(dotGit);
    a.isWorktree = a.isGitRepo && isFile(dotGit);
    const gitDir = resolveGitDir(path);
    if (gitDir.length)
    {
        a.branch = branchFromHead(readSmall(buildPath(gitDir, "HEAD")));
        string common = gitDir;
        const cd = buildPath(gitDir, "commondir");
        if (exists(cd))
            common = buildNormalizedPath(gitDir, strip(readSmall(cd)));
        a.remoteUrl = originUrlFromConfig(readSmall(buildPath(common, "config")));
    }

    foreach (m; stackMarkers)
        if (exists(buildPath(path, m.file)))
            addUnique(a.stacks, m.label);
    foreach (e; dirEntries(path, SpanMode.shallow, false))
    {
        const n = baseName(e.name);
        if (e.isFile && (n.endsWith(".csproj") || n.endsWith(".sln")))
            addUnique(a.stacks, ".NET");
        if (e.isFile && n.endsWith(".tf"))
            addUnique(a.stacks, "OpenTofu / Terraform");
    }
    foreach (m; toolMarkers)
        if (exists(buildPath(path, m.file)))
            addUnique(a.tools, m.label);
    foreach (d; docNames)
        if (exists(buildPath(path, d)))
            a.docs ~= d;
    a.readmes = discoverReadmes(path);

    string[] dirs, files;
    try
    {
        foreach (DirEntry e; dirEntries(path, SpanMode.shallow, false))
        {
            const n = baseName(e.name);
            if (n == ".git")
                continue;
            if (e.isDir)
                dirs ~= n ~ "/";
            else
                files ~= n;
        }
    }
    catch (Exception)
    {
    }
    dirs.sort!((x, y) => toLower(x) < toLower(y));
    files.sort!((x, y) => toLower(x) < toLower(y));
    a.entries = dirs ~ files;
    return a;
}

unittest
{
    assert(branchFromHead("ref: refs/heads/agent/projects-scaffold\n") == "agent/projects-scaffold");
    assert(branchFromHead("0123456789abcdef\n") == "0123456");
    assert(branchFromHead("ref: refs/tags/v1") == "refs/tags/v1");
    assert(branchFromHead("") == "");
}

unittest
{
    enum cfg = "[core]\n\tbare = false\n[remote \"upstream\"]\n\turl = https://example.com/up.git\n"
        ~ "[remote \"origin\"]\n\turl = https://github.com/dev-centr/projects.git\n\tfetch = +refs/heads/*:refs/remotes/origin/*\n";
    assert(originUrlFromConfig(cfg) == "https://github.com/dev-centr/projects.git");
    assert(originUrlFromConfig("[core]\n\tbare = false\n") == "");
}

unittest
{
    assert(remoteToWebUrl("git@github.com:dev-centr/projects.git") == "https://github.com/dev-centr/projects");
    assert(remoteToWebUrl("https://github.com/a/b.git") == "https://github.com/a/b");
    assert(remoteToWebUrl("ssh://git@gitlab.com/a/b.git") == "https://gitlab.com/a/b");
    assert(remoteToWebUrl("/some/local/path") == "");
    assert(remoteToWebUrl("") == "");
}

unittest
{
    assert(looksLikeHost("github.com"));
    assert(!looksLikeHost(".worktrees"));
    assert(!looksLikeHost("dev-centr"));
    assert(defaultCodeRoot("Z:\\code", "C:\\Users\\x") == "Z:\\code");
    assert(defaultCodeRoot("", "/home/x") == buildPath("/home/x", "code"));
}
