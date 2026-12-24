/// Declarative DUI + Dew UI for DevCentr Projects: navigation tree, project content, context sidebar.
module projects.ui;

import std.conv : to;
import std.format : format;

import dew;
import dew.layout;
import dui;

import projects.actions;
import projects.info;
import projects.model;
import projects.readme_i18n;
import projects.session;

void bindProjectsStates(ref DuiApp app, ProjectsSession s) @trusted
{
    app.bind(s.tick);
    app.bind(s.query);
    app.bind(s.leftWidth);
    app.bind(s.rightWidth);
    app.bind(s.selectedReadmeIdx);
    app.bind(s.readmeDropdownOpen);
}

private string trunc(string t, size_t n) @safe
{
    if (t.length <= n || n < 4)
        return t;
    return t[0 .. n - 1] ~ "\u2026";
}

private const(IconGlyph)* kindIcon(NavKind k) @trusted
{
    final switch (k)
    {
    case NavKind.host: return lucideGlobe();
    case NavKind.owner: return lucideFolder();
    case NavKind.repo: return lucideBookOpen();
    case NavKind.worktreeGroup: return lucideLayers();
    case NavKind.worktree: return lucideCode();
    }
}

private int leafCount(const(NavNode)[] nodes) @safe
{
    int n;
    foreach (ref c; nodes)
    {
        if (c.kind == NavKind.repo || c.kind == NavKind.worktree)
            n++;
        n += leafCount(c.children);
    }
    return n;
}

/// Map the model's navigation nodes onto DUI tree nodes.
TreeNode[] toTreeNodes(const(NavNode)[] nodes) @trusted
{
    TreeNode[] outNodes;
    foreach (ref n; nodes)
    {
        string badge;
        if (n.kind != NavKind.repo && n.kind != NavKind.worktree)
            badge = leafCount(n.children).to!string;
        outNodes ~= TreeNode(n.id, n.label, kindIcon(n.kind), badge, toTreeNodes(n.children));
    }
    return outNodes;
}

private Widget card(string title, Widget[] kids) @trusted
{
    Widget[] all = [Label(title, LabelStyle.headline).height(22)];
    all ~= kids;
    return hintSurface(
        VStack(all).spacing(8).padding(14).width(Length.percent(100)).alignItems(AlignItems.Stretch),
        SurfaceRole.card, true, 8f).clipContent(true);
}

private Widget keyValue(string key, string value) @trusted
{
    return HStack(
        Label(key, LabelStyle.secondary).width(84).height(20),
        Label(value.length ? value : "-", LabelStyle.body).flexGrow(1).minWidth(0).clipContent(true).wrap(false).height(20)
    ).spacing(8).width(Length.percent(100)).alignItems(AlignItems.Center);
}

private Widget tagRow(string[] items, string empty) @trusted
{
    if (items.length == 0)
        return Label(empty, LabelStyle.caption).height(18);
    TagCloudItem[] tags;
    foreach (i; items)
        tags ~= TagCloudItem(i);
    return TagCloud(tags, null);
}

private Widget link(string label, void delegate() @safe cb) @trusted
{
    return Hyperlink(label, () @trusted { cb(); });
}

// --- left column: search + navigation tree ---------------------------------

private Widget buildLeft(ProjectsSession s) @trusted
{
    auto head = VStack(
        HStack(
            Label("PROJECTS", LabelStyle.title3).flexGrow(1).height(26),
            GhostIconButton(lucideRefreshCw(), () @trusted { s.rescan(); }, false).width(28).height(28)
        ).spacing(6).alignItems(AlignItems.Center).width(Length.percent(100)),
        Label(format("%s repositories", s.index.repoCount), LabelStyle.caption).height(16),
        SearchField(s.query, "Search projects\u2026").height(32)
    ).spacing(6).padding(12).width(Length.percent(100)).alignItems(AlignItems.Stretch);

    Widget body;
    if (s.tree.length == 0)
        body = Label(s.query.value.length ? "No projects match." : "No repositories found under the code root.",
            LabelStyle.secondary).padding(14);
    else
        body = TreeView(toTreeNodes(s.tree), s.selectedId,
            (string id) @safe => s.isExpanded(id),
            (string id) @safe { s.toggle(id); },
            (string id) @safe { s.select(id); });

    auto tree = ScrollView(VStack(body).padding(6).width(Length.percent(100)).alignItems(AlignItems.Stretch))
        .width(Length.percent(100)).flexGrow(1).anchorId("projects:tree");

    return hintSurface(
        VStack(head, Separator(), tree).width(Length.percent(100)).height(Length.percent(100))
            .alignItems(AlignItems.Stretch),
        SurfaceRole.sidebar);
}

// --- center column: the selected project, owner or the code root ------------

private Widget buildReadmeCard(ProjectsSession s) @trusted
{
    auto active = s.activeReadme();
    if (active is null)
        return Container().height(0);

    Widget[] headerParts = [
        Label("README", LabelStyle.headline),
        Badge(active.relPath, BadgeVariant.secondary),
    ];
    const eff = active.effectiveLocale;
    if (eff.length)
        headerParts ~= Badge(eff, BadgeVariant.accent);
    if (active.isRtl)
        headerParts ~= Badge("RTL", BadgeVariant.outline);
    headerParts ~= Spacer();
    if (s.analysis.readmes.hasTranslations)
    {
        headerParts ~= SelectBox(
            s.readmeOptionLabels(),
            s.selectedReadmeIdx.value,
            s.readmeDropdownOpen,
            (size_t idx) @safe { s.selectReadme(idx, true); }
        ).width(220);
    }
    const openPath = active.fullPath;
    headerParts ~= StyledButton("Open file", ButtonVariant.plain, () @trusted {
        s.status = openFile(openPath) ? "Opened " ~ openPath : "Could not open " ~ openPath;
        s.bump();
    }).height(28);

    Widget[] kids = [
        HStack(headerParts).spacing(8).width(Length.percent(100)).alignItems(AlignItems.Center),
        Separator(),
    ];

    if (s.activeReadmeBlocks.length == 0)
    {
        kids ~= Label("(Empty README)", LabelStyle.caption);
    }
    else
    {
        foreach (b; s.activeReadmeBlocks)
        {
            final switch (b.kind)
            {
            case ReadmeBlockKind.heading1:
                kids ~= Label(b.text, LabelStyle.title2).wrap(true).width(Length.percent(100));
                break;
            case ReadmeBlockKind.heading2:
                kids ~= Label(b.text, LabelStyle.title3).wrap(true).width(Length.percent(100));
                break;
            case ReadmeBlockKind.heading3:
                kids ~= Label(b.text, LabelStyle.headline).wrap(true).width(Length.percent(100));
                break;
            case ReadmeBlockKind.paragraph:
                kids ~= Label(b.text, LabelStyle.body).wrap(true).width(Length.percent(100));
                break;
            case ReadmeBlockKind.listItem:
                kids ~= Label("\u2022 " ~ b.text, LabelStyle.body).wrap(true).width(Length.percent(100)).paddingXY(10, 0);
                break;
            case ReadmeBlockKind.codeBlock:
                kids ~= hintSurface(
                    Label(b.text, LabelStyle.secondary).wrap(true).width(Length.percent(100)).padding(8),
                    SurfaceRole.muted, true, 6f);
                break;
            case ReadmeBlockKind.separator:
                kids ~= Separator();
                break;
            }
        }
    }

    return hintSurface(
        VStack(kids).spacing(8).padding(14).width(Length.percent(100)).alignItems(AlignItems.Stretch),
        SurfaceRole.card, true, 8f).clipContent(true);
}

private Widget buildProjectContent(ProjectsSession s) @trusted
{
    auto a = s.analysis;
    Widget[] header = [Label(a.name, LabelStyle.title2).height(32)];
    Widget[] badges;
    if (a.branch.length)
        badges ~= Badge("branch: " ~ a.branch, BadgeVariant.accent);
    if (a.isWorktree)
        badges ~= Badge("worktree", BadgeVariant.secondary);
    if (!a.isGitRepo)
        badges ~= Badge("not a git repository", BadgeVariant.outline);
    if (badges.length)
        header ~= HStack(badges).spacing(6).alignItems(AlignItems.Center).height(24);
    header ~= Label(a.path, LabelStyle.caption).wrap(false).clipContent(true).width(Length.percent(100)).height(16);

    Widget[] rows = [VStack(header).spacing(4).width(Length.percent(100)).alignItems(AlignItems.Stretch)];

    Widget[] overview = [
        keyValue("Branch", a.branch),
        keyValue("Remote", a.remoteUrl),
        keyValue("Folder", a.path),
    ];
    rows ~= card("Overview", overview);

    if (!a.readmes.empty)
        rows ~= buildReadmeCard(s);

    enum size_t maxEntries = 60;
    Widget[] listing;
    foreach (i, e; a.entries)
    {
        if (i == maxEntries)
        {
            listing ~= Label(format("\u2026 and %s more", a.entries.length - maxEntries), LabelStyle.caption).height(18);
            break;
        }
        listing ~= Label(e, LabelStyle.body).wrap(false).clipContent(true).width(Length.percent(100)).height(20);
    }
    if (listing.length == 0)
        listing ~= Label("This folder is empty.", LabelStyle.secondary).height(20);
    rows ~= card(format("Contents (%s)", a.entries.length), listing);

    return VStack(rows).spacing(12).padding(16).width(Length.percent(100)).alignItems(AlignItems.Stretch);
}

private Widget buildOwnerContent(ProjectsSession s, const(NavNode)* n) @trusted
{
    Widget[] rows = [
        Label(n.label, LabelStyle.title2).height(32),
        Label(n.kind == NavKind.host ? "Host" : "Owner", LabelStyle.caption).height(16),
    ];
    Widget[] items;
    void collect(const(NavNode)[] nodes) @trusted
    {
        foreach (ref c; nodes)
        {
            if (c.kind == NavKind.repo || c.kind == NavKind.worktree)
            {
                const id = c.id;
                items ~= HStack(
                    link(c.label, () @safe { s.select(id); }),
                    Label(c.kind == NavKind.worktree ? "worktree" : "", LabelStyle.caption).height(18)
                ).spacing(8).alignItems(AlignItems.Center).width(Length.percent(100));
            }
            collect(c.children);
        }
    }
    collect(n.children);
    rows ~= card(format("Projects (%s)", items.length), items);
    return VStack(rows).spacing(12).padding(16).width(Length.percent(100)).alignItems(AlignItems.Stretch);
}

private Widget buildRootContent(ProjectsSession s) @trusted
{
    Widget[] stats = [
        MetricStatCard("Owners", s.index.ownerCount.to!string, null).flexGrow(1).minWidth(0).clipContent(true),
        MetricStatCard("Repositories", s.index.repoCount.to!string, null).flexGrow(1).minWidth(0).clipContent(true),
        MetricStatCard("Worktrees", s.index.worktreeCount.to!string, null).flexGrow(1).minWidth(0).clipContent(true),
    ];
    return VStack(
        PageHeader("Projects", "Pick a repository or worktree in the tree. Its analysis appears here and in the sidebar at once."),
        HStack(stats).spacing(12).width(Length.percent(100)),
        card("Code root", [keyValue("Folder", s.root), keyValue("Search", "Type in the box above the tree.")])
    ).spacing(12).padding(16).width(Length.percent(100)).alignItems(AlignItems.Stretch);
}

private Widget buildCenter(ProjectsSession s) @trusted
{
    Widget content;
    if (s.hasAnalysis)
        content = buildProjectContent(s);
    else if (auto n = s.selectedNode())
        content = buildOwnerContent(s, n);
    else
        content = buildRootContent(s);
    return hintSurface(
        ScrollView(content).width(Length.percent(100)).height(Length.percent(100)).anchorId("projects:center"),
        SurfaceRole.window);
}

// --- right column: context actions and details ------------------------------

private Widget actionButton(string label, void delegate() @safe cb) @trusted
{
    return StyledButton(label, ButtonVariant.bordered, () @trusted { cb(); }).height(32).width(Length.percent(100));
}

private Widget buildRight(ProjectsSession s) @trusted
{
    Widget[] rows = [Label("CONTEXT", LabelStyle.title3).height(26)];
    if (!s.hasAnalysis)
    {
        rows ~= Label("Select a repository or worktree to see its details and actions here.", LabelStyle.secondary);
        return hintSurface(
            VStack(rows).spacing(10).padding(14).width(Length.percent(100)).height(Length.percent(100))
                .alignItems(AlignItems.Stretch),
            SurfaceRole.muted);
    }
    auto a = s.analysis;
    const path = a.path;
    const web = remoteToWebUrl(a.remoteUrl);

    Widget[] actions = [
        actionButton("Open in File Explorer", () @trusted {
            s.status = openFolder(path) ? "Opened " ~ path : "Could not open " ~ path;
            s.bump();
        }),
        actionButton("Copy path", () @trusted {
            s.status = copyText(path) ? "Copied " ~ path : "Could not copy the path";
            s.bump();
        }),
    ];
    if (web.length)
        actions ~= actionButton("Open on the web", () @trusted {
            s.status = openUrl(web) ? "Opened " ~ web : "Could not open " ~ web;
            s.bump();
        });
    rows ~= card("Actions", actions);
    rows ~= card("Git", [
        keyValue("Branch", a.branch),
        keyValue("Kind", a.isWorktree ? "linked worktree" : (a.isGitRepo ? "repository" : "folder")),
        keyValue("Origin", trunc(a.remoteUrl, 60)),
    ]);
    rows ~= card("Detected stacks", [tagRow(a.stacks, "None detected")]);
    rows ~= card("Attached tools", [tagRow(a.tools, "None detected")]);
    Widget[] docItems = [tagRow(a.docs, "No README or AGENTS.md")];
    if (a.readmes.hasTranslations)
    {
        string[] langTags;
        foreach (ref v; a.readmes.variants)
        {
            const eff = v.effectiveLocale;
            langTags ~= v.isDefault
                ? (eff.length ? eff ~ " (default)" : "Default")
                : v.locale;
        }
        docItems ~= Label("README languages", LabelStyle.caption).height(16);
        docItems ~= tagRow(langTags, "");
    }
    rows ~= card("Documents", docItems);
    return hintSurface(
        ScrollView(VStack(rows).spacing(10).padding(14).width(Length.percent(100)).alignItems(AlignItems.Stretch))
            .width(Length.percent(100)).height(Length.percent(100)).anchorId("projects:right"),
        SurfaceRole.muted);
}

Widget buildProjectsRoot(ProjectsSession s) @trusted
{
    s.syncQuery();
    auto shell = ThreePane("projects-shell", buildLeft(s), buildCenter(s), buildRight(s), s.leftWidth, s.rightWidth,
        200f, 480f, 240f, 520f, 320f);
    auto status = hintSurface(
        HStack(
            Label(trunc(s.status, 160), LabelStyle.caption).height(16),
            Spacer(),
            Label(projectsName ~ " " ~ projectsVersion, LabelStyle.caption).height(16)
        ).padding(6).width(Length.percent(100)).height(28).alignItems(AlignItems.Center),
        SurfaceRole.muted);
    return hintSurface(
        VStack(shell, status).width(Length.percent(100)).height(Length.percent(100)).alignItems(AlignItems.Stretch),
        SurfaceRole.window);
}

void renderProjectsFrame(ref DuiApp app) @trusted
{
    if (app.needsRebuild)
        app.rebuild();
    if (app.dew.scaleSource !is null)
        app.dew.contentScale = app.dew.scaleSource.contentScale();

    layoutTree(app.dew.ui.store, app.dew.root, app.dew.width, app.dew.height);
    app.dew.list.clear();

    auto interaction = PaintInteractionState(app.dew.focused, app.hoveredNode, app.pressedNode);
    paintThemedTree(app.dew.ui.store, app.dew.root, app.dew.list, app.theme.current, app.paintHints, interaction);

    app.dew.list.applyContentScale(app.dew.contentScale);
    if (app.dew.backend !is null)
        app.dew.backend.present(app.dew.list, cast(uint) app.dew.physicalWidth, cast(uint) app.dew.physicalHeight);
}
