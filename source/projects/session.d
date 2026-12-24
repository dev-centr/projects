/// UI state for the Projects window: selection, expansion, search, pane widths.
module projects.session;

import std.file : readText;
import std.string : strip;

import dui.state : State;

import projects.model;
import projects.readme_i18n;

final class ProjectsSession
{
    string root;
    CodeIndex index;
    NavNode[] tree; /// Filtered by the search text.
    State!string query = State!string("");
    State!float leftWidth = State!float(280f);
    State!float rightWidth = State!float(300f);
    State!int tick = State!int(0);
    string[] preferredLocales;
    string userPinnedLocale;
    State!size_t selectedReadmeIdx = State!size_t(0);
    State!bool readmeDropdownOpen = State!bool(false);
    string activeReadmeContent;
    ReadmeBlock[] activeReadmeBlocks;
    string selectedId;
    ProjectAnalysis analysis;
    bool hasAnalysis;
    string status;
    void* hwnd; /// Native window handle (Windows), for dialogs.

    private bool[string] expanded;
    private string lastQuery;

    this(string root, string[] localesOverride = null) @trusted
    {
        this.root = root;
        if (localesOverride.length)
            this.preferredLocales = localesOverride.dup;
        else
            this.preferredLocales = [detectSystemLocale()];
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
        activeReadmeContent = "";
        activeReadmeBlocks = null;
        selectedReadmeIdx = 0;
        readmeDropdownOpen = false;
    }

    /// Currently active README variant, or null if the selected project has no README.
    const(ReadmeVariant)* activeReadme() const @trusted
    {
        if (!hasAnalysis || analysis.readmes.empty)
            return null;
        const idx = selectedReadmeIdx.value < analysis.readmes.variants.length
            ? selectedReadmeIdx.value
            : analysis.readmes.defaultIndex;
        return &analysis.readmes.variants[idx];
    }

    /// Switch the displayed README variant by index. When `pinLocale` is true, remembers the
    /// choice across subsequent project selections in this session.
    void selectReadme(size_t idx, bool pinLocale = true) @trusted
    {
        readmeDropdownOpen = false;
        if (!hasAnalysis || idx >= analysis.readmes.variants.length)
            return;
        loadActiveReadme(idx);
        if (pinLocale)
        {
            const v = analysis.readmes.variants[idx];
            userPinnedLocale = v.effectiveLocale.length ? v.effectiveLocale : (v.isDefault ? "default" : "");
        }
        bump();
    }

    /// Dropdown option labels for the active project's README variants.
    const(char)[][] readmeOptionLabels() const @safe
    {
        const(char)[][] labels;
        if (!hasAnalysis)
            return labels;
        labels.reserve(analysis.readmes.variants.length);
        foreach (ref v; analysis.readmes.variants)
        {
            const eff = v.effectiveLocale;
            if (v.isDefault)
                labels ~= eff.length ? (v.displayName ~ " \u00b7 " ~ eff) : ("Default (" ~ v.relPath ~ ")");
            else
                labels ~= v.displayName ~ " (" ~ v.locale ~ ")";
        }
        return labels;
    }

    private void loadActiveReadme(size_t idx) @trusted
    {
        selectedReadmeIdx = idx;
        if (!hasAnalysis || idx >= analysis.readmes.variants.length)
        {
            activeReadmeContent = "";
            activeReadmeBlocks = null;
            return;
        }
        const v = analysis.readmes.variants[idx];
        string raw;
        try
            raw = readText(v.fullPath);
        catch (Exception)
            raw = "";
        activeReadmeContent = analysis.readmes.hasTranslations ? stripManualLangBar(raw) : raw;
        activeReadmeBlocks = parseReadmeBlocks(activeReadmeContent, v.ext);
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
        readmeDropdownOpen = false;
        if (n.kind == NavKind.repo || n.kind == NavKind.worktree)
        {
            // Core analyses run automatically on selection; there is no separate analysis page.
            analysis = analyzeProject(n.path);
            hasAnalysis = true;
            if (!analysis.readmes.empty)
            {
                string[] prefs;
                if (userPinnedLocale.length)
                    prefs ~= userPinnedLocale;
                prefs ~= preferredLocales;
                loadActiveReadme(resolveReadmeIndex(analysis.readmes, prefs));
            }
            else
            {
                selectedReadmeIdx = 0;
                activeReadmeContent = "";
                activeReadmeBlocks = null;
            }
        }
        else
        {
            hasAnalysis = false;
            analysis = ProjectAnalysis.init;
            selectedReadmeIdx = 0;
            activeReadmeContent = "";
            activeReadmeBlocks = null;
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
