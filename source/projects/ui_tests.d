/// Render tests for the Projects window, using the software backend (no GPU, no window).
module projects.ui_tests;

version (unittest)
{
    import std.file : mkdirRecurse, rmdirRecurse, tempDir, write;
    import std.path : buildPath;
    import std.uuid : randomUUID;

    import dew;
    import dui;

    import projects.model;
    import projects.session;
    import projects.ui;

    private enum uint W = 1280;
    private enum uint H = 800;

    private string makeRoot() @trusted
    {
        const root = buildPath(tempDir(), "projects-ui-" ~ randomUUID().toString());
        const host = buildPath(root, "github.com");
        foreach (repo; ["acme/alpha", "acme/beta", "zed/tool"])
            mkdirRecurse(buildPath(host, repo, ".git"));
        write(buildPath(host, "acme", "alpha", ".git", "HEAD"), "ref: refs/heads/main\n");
        write(buildPath(host, "acme", "alpha", "dub.sdl"), "name \"alpha\"\n");
        write(buildPath(host, "acme", "alpha", "README.md"), "# alpha\n");
        return root;
    }

    /// Render one frame and return the RGBA pixels.
    private ubyte[] render(ProjectsSession s, ref uint w, ref uint h) @trusted
    {
        auto backend = new SoftwareBackend(W, H);
        DuiApp app;
        app.theme.reset(ThemeMode.dark);
        bindProjectsStates(app, s);
        app.init((ref UiBuilder ui) { return buildProjectsRoot(s); }, backend);
        app.theme.reset(ThemeMode.dark);
        app.dew.resize(W, H);
        renderProjectsFrame(app);
        assert(app.dew.list.cmds.length > 0, "the frame must contain draw commands");
        ubyte[] rgba;
        assert(backend.captureRgba(rgba, w, h));
        return rgba;
    }

    private uint pixel(const(ubyte)[] rgba, uint w, uint x, uint y) @safe
    {
        const i = (y * w + x) * 4;
        return (cast(uint) rgba[i] << 24) | (cast(uint) rgba[i + 1] << 16) | (cast(uint) rgba[i + 2] << 8) | rgba[i + 3];
    }

    unittest
    {
        // Three columns: left sidebar, center window, right muted sidebar are three different surfaces,
        // and each pane's background is the same near the top and near the bottom (full-height columns).
        const root = makeRoot();
        scope (exit)
            rmdirRecurse(root);
        auto s = new ProjectsSession(root);
        uint w, h;
        auto px = render(s, w, h);
        assert(w == W && h == H);
        // x = 3 is inside the left pane (280 wide), left of the row padding; x = W - 3 inside the right pane
        // (300 wide); x = 640 in the center. y = 700 and 740 are above the 28 px status bar.
        const left = pixel(px, w, 3, 700);
        const center = pixel(px, w, 640, 700);
        const right = pixel(px, w, W - 3, 700);
        assert(left != center, "left and center columns must differ");
        assert(right != center, "right and center columns must differ");
        assert(pixel(px, w, 3, 740) == left);
        assert(pixel(px, w, 640, 740) == center);
        assert(pixel(px, w, W - 3, 740) == right);
    }

    unittest
    {
        // Every kind of selection renders: code root, owner, repository, and an empty search result.
        const root = makeRoot();
        scope (exit)
            rmdirRecurse(root);
        auto s = new ProjectsSession(root);
        uint w, h;
        render(s, w, h);
        s.select("owner:github.com/acme");
        render(s, w, h);
        s.select("repo:" ~ buildPath(root, "github.com", "acme", "alpha"));
        assert(s.hasAnalysis);
        render(s, w, h);
        s.query = "no-such-project";
        render(s, w, h);
        assert(s.tree.length == 0);
    }

    unittest
    {
        // The tree mapping keeps ids, labels, nesting and leaf-count badges.
        const root = makeRoot();
        scope (exit)
            rmdirRecurse(root);
        auto s = new ProjectsSession(root);
        auto nodes = toTreeNodes(s.tree);
        assert(nodes.length == 1 && nodes[0].id == "host:github.com" && nodes[0].badge == "3");
        assert(nodes[0].children[0].label == "acme" && nodes[0].children[0].badge == "2");
        assert(nodes[0].children[0].children[0].badge.length == 0, "repos carry no badge");
        auto rows = flattenTree(nodes, (string id) @safe => s.isExpanded(id));
        // host, acme, alpha, beta, zed, tool
        assert(rows.length == 6);
    }

    unittest
    {
        // Multi-locale README project renders cleanly and switches language in software renderer.
        const root = makeRoot();
        scope (exit)
            rmdirRecurse(root);
        const alpha = buildPath(root, "github.com", "acme", "alpha");
        mkdirRecurse(buildPath(alpha, "readme"));
        write(buildPath(alpha, "README.md"),
            "<!-- readme-locale: zh-CN -->\n# Alpha\n<!-- readme-i18n:start -->\nbar\n<!-- readme-i18n:end -->\n默认说明\n");
        write(buildPath(alpha, "readme", "README.en.md"), "# Alpha English\n\nWelcome.\n");
        write(buildPath(alpha, "readme", "README.ar.md"), "# ألفا\n\nمرحبا.\n");

        auto s = new ProjectsSession(root, ["en-US"]);
        assert(s.selectPath(alpha));
        assert(s.analysis.readmes.variants.length == 3);
        assert(s.activeReadme().locale == "en");

        uint w, h;
        render(s, w, h);
        s.selectReadme(1, true); // ar
        render(s, w, h);
        assert(s.activeReadme().isRtl);
    }
}
