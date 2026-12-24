/// Unit tests for the Projects model, run against a throwaway folder tree.
module projects.tests;

version (unittest)
{
    import std.algorithm : canFind, equal;
    import std.file : mkdirRecurse, rmdirRecurse, tempDir, write;
    import std.path : buildPath;
    import std.uuid : randomUUID;

    import projects.model;

    /// Creates a code root with two owners, repos, one linked worktree, and removes it afterwards.
    private struct Fixture
    {
        string root;

        this(int) @trusted
        {
            root = buildPath(tempDir(), "projects-test-" ~ randomUUID().toString());
            const host = buildPath(root, "github.com");
            // acme/alpha: a normal repo with a D stack and an origin remote.
            const alpha = buildPath(host, "acme", "alpha");
            mkdirRecurse(buildPath(alpha, ".git"));
            mkdirRecurse(buildPath(alpha, ".github", "workflows"));
            mkdirRecurse(buildPath(alpha, "source"));
            write(buildPath(alpha, ".git", "HEAD"), "ref: refs/heads/main\n");
            write(buildPath(alpha, ".git", "config"),
                "[remote \"origin\"]\n\turl = https://github.com/acme/alpha.git\n");
            write(buildPath(alpha, "dub.sdl"), "name \"alpha\"\n");
            write(buildPath(alpha, "README.md"), "# alpha\n");
            write(buildPath(alpha, "AGENTS.md"), "x\n");
            // acme/beta: a Node.js repo.
            const beta = buildPath(host, "acme", "beta");
            mkdirRecurse(buildPath(beta, ".git"));
            write(buildPath(beta, ".git", "HEAD"), "ref: refs/heads/dev\n");
            write(buildPath(beta, "package.json"), "{}\n");
            // acme/.worktrees/alpha-feature: linked worktree of alpha.
            const wt = buildPath(host, "acme", ".worktrees", "alpha-feature");
            mkdirRecurse(wt);
            const wtGit = buildPath(alpha, ".git", "worktrees", "alpha-feature");
            mkdirRecurse(wtGit);
            write(buildPath(wtGit, "HEAD"), "ref: refs/heads/agent/feature\n");
            write(buildPath(wtGit, "commondir"), "..\\..\n");
            write(buildPath(wt, ".git"), "gitdir: " ~ wtGit ~ "\n");
            // zed: an owner with one repo, and a folder that is not a repo.
            mkdirRecurse(buildPath(host, "zed", "tool", ".git"));
            mkdirRecurse(buildPath(host, "zed", "not-a-repo"));
            // Something that is not a host.
            mkdirRecurse(buildPath(root, "scratch"));
        }

        ~this() @trusted
        {
            try
                rmdirRecurse(root);
            catch (Exception)
            {
            }
        }

        string host() const @safe { return buildPath(root, "github.com"); }
    }

    unittest
    {
        auto fx = Fixture(0);
        auto idx = scanCodeRoot(fx.root);
        assert(idx.hosts.length == 1, "only github.com is a host");
        assert(idx.hosts[0].name == "github.com");
        assert(idx.ownerCount == 2);
        assert(idx.repoCount == 3);
        assert(idx.worktreeCount == 1);
        assert(idx.hosts[0].owners[0].name == "acme");
        assert(idx.hosts[0].owners[0].repos.length == 2);
        assert(idx.hosts[0].owners[0].repos[0].name == "alpha");
        assert(idx.hosts[0].owners[0].worktrees[0].isWorktree);
    }

    unittest
    {
        // A root that is itself a host folder is accepted.
        auto fx = Fixture(0);
        auto idx = scanCodeRoot(fx.host);
        assert(idx.hosts.length == 1 && idx.repoCount == 3);
        // A missing root gives an empty index and no exception.
        assert(scanCodeRoot(buildPath(fx.root, "nope")).hosts.length == 0);
    }

    unittest
    {
        auto fx = Fixture(0);
        auto idx = scanCodeRoot(fx.root);
        auto tree = buildNavTree(idx);
        assert(tree.length == 1 && tree[0].kind == NavKind.host);
        assert(tree[0].children.length == 2);
        auto acme = tree[0].children[0];
        assert(acme.label == "acme" && acme.kind == NavKind.owner);
        // alpha, beta, then the Worktrees group.
        assert(acme.children.length == 3);
        assert(acme.children[2].kind == NavKind.worktreeGroup);
        assert(acme.children[2].children[0].kind == NavKind.worktree);

        // Filtering by repo name keeps only the matching repo and its owner and host.
        auto only = buildNavTree(idx, "BETA");
        assert(only.length == 1 && only[0].children.length == 1);
        assert(only[0].children[0].children.length == 1);
        assert(only[0].children[0].children[0].label == "beta");
        // An owner match keeps all of that owner's repos.
        assert(buildNavTree(idx, "zed")[0].children[0].children.length == 1);
        // No match gives an empty tree.
        assert(buildNavTree(idx, "nothing-like-this").length == 0);
    }

    unittest
    {
        auto fx = Fixture(0);
        auto tree = buildNavTree(scanCodeRoot(fx.root));
        const alphaId = "repo:" ~ buildPath(fx.host, "acme", "alpha");
        auto n = findNode(tree, alphaId);
        assert(n !is null && n.label == "alpha");
        assert(findNode(tree, "repo:missing") is null);
        auto anc = ancestorIds(tree, alphaId);
        assert(anc == ["host:github.com", "owner:github.com/acme"]);
        assert(ancestorIds(tree, "host:github.com").length == 0);
        assert(ancestorIds(tree, "repo:missing").length == 0);
        assert(branchIds(tree).canFind("owner:github.com/acme"));
    }

    unittest
    {
        auto fx = Fixture(0);
        auto tree = buildNavTree(scanCodeRoot(fx.root));
        // Forward slashes and different case still find the node on Windows.
        const alpha = buildPath(fx.host, "acme", "alpha");
        auto n = findNodeByPath(tree, alpha);
        assert(n !is null && n.kind == NavKind.repo);
        assert(findNodeByPath(tree, buildPath(fx.host, "acme", ".worktrees", "alpha-feature")).kind == NavKind.worktree);
        assert(findNodeByPath(tree, buildPath(fx.root, "missing")) is null);
        assert(findNodeByPath(tree, "") is null);
    }

    unittest
    {
        auto fx = Fixture(0);
        auto a = analyzeProject(buildPath(fx.host, "acme", "alpha"));
        assert(a.valid && a.isGitRepo && !a.isWorktree);
        assert(a.name == "alpha");
        assert(a.branch == "main");
        assert(a.remoteUrl == "https://github.com/acme/alpha.git");
        assert(a.stacks == ["D (dub)"]);
        assert(a.tools == ["GitHub Actions"]);
        assert(a.docs == ["README.md", "AGENTS.md"]);
        // Folders first (sorted), then files (sorted); .git is hidden.
        assert(a.entries == [".github/", "source/", "AGENTS.md", "dub.sdl", "README.md"]);
    }

    unittest
    {
        auto fx = Fixture(0);
        auto b = analyzeProject(buildPath(fx.host, "acme", "beta"));
        assert(b.stacks == ["Node.js"] && b.branch == "dev" && b.remoteUrl.length == 0);

        // A linked worktree resolves its branch and the remote through commondir.
        auto w = analyzeProject(buildPath(fx.host, "acme", ".worktrees", "alpha-feature"));
        assert(w.valid && w.isGitRepo && w.isWorktree);
        assert(w.branch == "agent/feature");
        assert(w.remoteUrl == "https://github.com/acme/alpha.git");

        auto missing = analyzeProject(buildPath(fx.root, "does-not-exist"));
        assert(!missing.valid && missing.stacks.length == 0);
    }

    unittest
    {
        import projects.readme_i18n;
        import projects.session;
        import std.string : indexOf;

        const root = buildPath(tempDir(), "projects-i18n-" ~ randomUUID().toString());
        scope (exit)
            rmdirRecurse(root);
        const host = buildPath(root, "github.com");
        const argus = buildPath(host, "ray-lea", "argus");
        const other = buildPath(host, "ray-lea", "other");
        mkdirRecurse(buildPath(argus, ".git"));
        mkdirRecurse(buildPath(argus, "readme"));
        mkdirRecurse(buildPath(other, ".git"));
        mkdirRecurse(buildPath(other, "readme"));
        write(buildPath(argus, "README.md"),
            "<!-- readme-locale: zh-CN -->\n# Argus\n<!-- languages:start -->\nbar\n<!-- languages:end -->\n默认\n");
        write(buildPath(argus, "README.old.md"), "ignored\n");
        write(buildPath(argus, "readme", "README.en.md"), "# Argus EN\n\nHello English.\n");
        write(buildPath(argus, "readme", "README.ja.md"), "# Argus JA\n\nこんにちは。\n");
        write(buildPath(argus, "readme", "README.pt-BR.md"), "# Argus PT\n\nOlá.\n");
        write(buildPath(argus, "readme", "README.ar.md"), "# أرغوس\n\nمرحبا\n");
        write(buildPath(other, "README.md"), "# Other Default\n");
        write(buildPath(other, "readme", "README.ja.md"), "# Other JA\n");

        auto a = analyzeProject(argus);
        assert(a.readmes.variants.length == 5);
        assert(a.docs == ["README.md"]);

        auto s = new ProjectsSession(root, ["en-US"]);
        assert(s.selectPath(argus));
        assert(s.activeReadme() !is null && s.activeReadme().locale == "en");
        assert(s.activeReadmeContent.indexOf("Hello English.") >= 0);

        // Switch to Japanese and verify locale pin persists when switching repos.
        size_t jaIdx;
        foreach (i, v; s.analysis.readmes.variants)
            if (v.locale == "ja")
                jaIdx = i;
        s.selectReadme(jaIdx, true);
        assert(s.activeReadme().locale == "ja");
        assert(s.userPinnedLocale == "ja");

        assert(s.selectPath(other));
        assert(s.activeReadme().locale == "ja");

        // Switch to Arabic (RTL) and back to default (strips manual lang bar).
        assert(s.selectPath(argus));
        size_t arIdx;
        foreach (i, v; s.analysis.readmes.variants)
            if (v.locale == "ar")
                arIdx = i;
        s.selectReadme(arIdx, true);
        assert(s.activeReadme().isRtl);
        s.selectReadme(0, true);
        assert(s.activeReadme().isDefault);
        assert(s.activeReadmeContent.indexOf("languages:start") < 0);
    }
}
