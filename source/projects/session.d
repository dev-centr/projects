/// UI state for the Projects window: selection, expansion, search, pane widths.
module projects.session;

import std.string : strip;

import dui.state : State;

import projects.model;

final class ProjectsSession
{
    string root;
    CodeIndex index;
    NavNode[] tree; /// Filtered by the search text.
    State!string query = State!string("");
    State!float leftWidth = State!float(280f);
    State!float rightWidth = State!float(300f);
    State!int tick = State!int(0);
    string selectedId;
    ProjectAnalysis analysis;
    bool hasAnalysis;
    string status;
    void* hwnd; /// Native window handle (Windows), for dialogs.

    private bool[string] expanded;
    private string lastQuery;

    this(string root) @trusted
    {
        this.root = root;
        rescan();
        // Hosts and owners start open; "Worktrees" groups start closed.
        foreach (ref h; tree)
        {
            expanded[h.id] = true;
            foreach (ref o; h.children)
                expanded[o.id] = true;
        }
    }

    /// Re-read the code root from disk and keep the selection when it still exists.
    void rescan() @trusted
    {
        index = scanCodeRoot(root);
        lastQuery = query.value;
        tree = buildNavTree(index, query.value);
        status = describeIndex();
        if (selectedId.length)
        {
            auto n = findNode(tree, selectedId);
            if (n is null)
                clearSelection();
            else
                analyzeSelected(*n);
        }
        bump();
    }

    string describeIndex() const @safe
    {
        import std.format : format;
        return format("%s: %s owners, %s repositories, %s worktrees", root, index.ownerCount, index.repoCount,
            index.worktreeCount);
    }

    /// Call at the start of every UI build: re-filters the tree when the search text changed.
    void syncQuery() @trusted
    {
        if (query.value == lastQuery)
            return;
        lastQuery = query.value;
        tree = buildNavTree(index, query.value);
    }

    /// While searching, every branch is open so matches are visible.
    bool isExpanded(string id) const @safe
    {
        if (strip(query.value).length)
            return true;
        if (auto p = id in expanded)
            return *p;
        return false;
    }

    void toggle(string id) @safe
    {
        expanded[id] = !isExpanded(id);
        bump();
    }

    void select(string id) @trusted
    {
        selectedId = id;
        if (auto n = findNode(tree, id))
            analyzeSelected(*n);
        else
            clearSelection();
        bump();
    }

    /// Select the project at `path` (for `--project`), opening the branches above it.
    /// Returns false when the folder is not in the index.
    bool selectPath(string path) @trusted
    {
        auto n = findNodeByPath(tree, path);
        if (n is null)
            return false;
        foreach (a; ancestorIds(tree, n.id))
            expanded[a] = true;
        select(n.id);
        return true;
    }

    void clearSelection() @safe
    {
        selectedId = "";
        hasAnalysis = false;
        analysis = ProjectAnalysis.init;
    }

    const(NavNode)* selectedNode() @trusted
    {
        return selectedId.length ? findNode(tree, selectedId) : null;
    }

    void bump() @safe
    {
        tick = tick.value + 1;
    }

    private void analyzeSelected(ref const NavNode n) @trusted
    {
        if (n.kind == NavKind.repo || n.kind == NavKind.worktree)
        {
            // Core analyses run automatically on selection; there is no separate analysis page.
            analysis = analyzeProject(n.path);
            hasAnalysis = true;
        }
        else
        {
            hasAnalysis = false;
            analysis = ProjectAnalysis.init;
        }
    }
}

version (unittest)
{
    import std.file : mkdirRecurse, rmdirRecurse, tempDir, write;
    import std.path : buildPath;
    import std.uuid : randomUUID;

    private string makeRoot() @trusted
    {
        const root = buildPath(tempDir(), "projects-session-" ~ randomUUID().toString());
        const host = buildPath(root, "github.com");
        foreach (repo; ["acme/alpha", "acme/beta", "zed/tool"])
            mkdirRecurse(buildPath(host, repo, ".git"));
        write(buildPath(host, "acme", "alpha", ".git", "HEAD"), "ref: refs/heads/main\n");
        write(buildPath(host, "acme", "alpha", "dub.sdl"), "name \"alpha\"\n");
        return root;
    }

    unittest
    {
        const root = makeRoot();
        scope (exit)
            rmdirRecurse(root);
        auto s = new ProjectsSession(root);
        assert(s.tree.length == 1);
        // Hosts and owners start open, repos have no children.
        assert(s.isExpanded("host:github.com") && s.isExpanded("owner:github.com/acme"));
        assert(!s.isExpanded("repo:whatever"));
        s.toggle("owner:github.com/acme");
        assert(!s.isExpanded("owner:github.com/acme"));
        s.toggle("owner:github.com/acme");
        assert(s.isExpanded("owner:github.com/acme"));

        // Selecting a repository runs the core analysis at once.
        const alpha = buildPath(root, "github.com", "acme", "alpha");
        assert(!s.hasAnalysis);
        s.select("repo:" ~ alpha);
        assert(s.hasAnalysis && s.analysis.branch == "main" && s.analysis.stacks == ["D (dub)"]);
        // Selecting an owner shows no analysis.
        s.select("owner:github.com/zed");
        assert(!s.hasAnalysis && s.selectedNode().kind == NavKind.owner);
        s.select("does-not-exist");
        assert(s.selectedId.length == 0 && !s.hasAnalysis);
    }

    unittest
    {
        const root = makeRoot();
        scope (exit)
            rmdirRecurse(root);
        auto s = new ProjectsSession(root);
        // Searching opens every branch and narrows the tree.
        s.query = "beta";
        s.syncQuery();
        assert(s.tree.length == 1 && s.tree[0].children.length == 1);
        assert(s.tree[0].children[0].children.length == 1);
        assert(s.isExpanded("owner:github.com/never-toggled"));
        s.query = "";
        s.syncQuery();
        assert(s.tree[0].children.length == 2);

        // selectPath finds a project by folder and opens the branches above it.
        s.toggle("owner:github.com/zed");
        assert(!s.isExpanded("owner:github.com/zed"));
        assert(s.selectPath(buildPath(root, "github.com", "zed", "tool")));
        assert(s.isExpanded("owner:github.com/zed"));
        assert(s.selectedId == "repo:" ~ buildPath(root, "github.com", "zed", "tool"));
        assert(!s.selectPath(buildPath(root, "nowhere")));
    }

    unittest
    {
        const root = makeRoot();
        scope (exit)
            rmdirRecurse(root);
        auto s = new ProjectsSession(root);
        s.select("repo:" ~ buildPath(root, "github.com", "acme", "beta"));
        // A repository added later shows up on rescan, and the selection survives it.
        mkdirRecurse(buildPath(root, "github.com", "acme", "gamma", ".git"));
        s.rescan();
        assert(s.index.repoCount == 4);
        assert(s.hasAnalysis && s.analysis.name == "beta");
        // A selection that disappears is cleared.
        rmdirRecurse(buildPath(root, "github.com", "acme", "beta"));
        s.rescan();
        assert(s.selectedId.length == 0 && !s.hasAnalysis);
    }
}
