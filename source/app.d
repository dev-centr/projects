/// DevCentr Projects entry point (D + DUI/Dew + tgc).
module app;

import std.conv : to;
import std.path : buildPath, buildNormalizedPath;
import std.process : environment;
import std.stdio : stderr, writeln;
import std.string : startsWith;

import tgc.gcobj;

import projects.host;
import projects.info;
import projects.model;
import projects.session;
import dui.cli_launch : CliLaunchSpec;
import dui.window.cli_launch_window : cliLaunchNoticeFlag, runCliWithLaunchWindow;

int main(string[] args)
{
    // The notice relaunches this same binary. Handle that before the Projects window.
    if (args.length > 1 && args[1] == cliLaunchNoticeFlag)
    {
        CliLaunchSpec spec;
        spec.toolName = "DevCentr Projects";
        spec.designatedGuiTitle = "DevCentr Projects";
        return runCliWithLaunchWindow(spec, () => 0);
    }

    bool cliLaunch = false;
    foreach (a; args[1 .. $])
    {
        if (a == "--headless" || a == "--version" || a == "--help" || a == "-h" || a == "help" || a == "?")
            cliLaunch = true;
    }
    if (cliLaunch)
    {
        CliLaunchSpec spec;
        spec.toolName = "DevCentr Projects";
        spec.designatedGuiTitle = "DevCentr Projects";
        return runCliWithLaunchWindow(spec, () => runProjects(args));
    }
    return runProjects(args);
}

int runProjects(string[] args)
{
    bool headless = false;
    bool darkTheme = true;
    string screenshot;
    string root;
    string project;
    string locale;
    int settleMs = 2500;

    for (size_t i = 1; i < args.length; i++)
    {
        auto a = args[i];
        if (a == "--headless")
            headless = true;
        else if (a == "--screenshot" && i + 1 < args.length)
            screenshot = args[++i];
        else if (a == "--root" && i + 1 < args.length)
            root = args[++i];
        else if (a.startsWith("--root="))
            root = a["--root=".length .. $];
        else if (a == "--project" && i + 1 < args.length)
            project = args[++i];
        else if (a.startsWith("--project="))
            project = a["--project=".length .. $];
        else if (a == "--locale" && i + 1 < args.length)
            locale = args[++i];
        else if (a.startsWith("--locale="))
            locale = a["--locale=".length .. $];
        else if (a == "--theme" && i + 1 < args.length)
            darkTheme = args[++i] != "light";
        else if (a == "--settle-ms" && i + 1 < args.length)
            settleMs = to!int(args[++i]);
        else if (a == "--version")
        {
            writeln(projectsName, " ", projectsVersion);
            return 0;
        }
        else if (a == "--help" || a == "-h" || a == "help" || a == "?")
        {
            writeln(projectsName, " ", projectsVersion, " - browse your projects, with analysis and context actions");
            writeln("Usage: DevCentrProjects [--root <code root>] [--project <folder>] [--locale <tag>]");
            writeln("       DevCentrProjects --headless [--screenshot out.png] [--theme light|dark]");
            writeln("       DevCentrProjects --screenshot out.png [--settle-ms 2500]   (opens, captures, exits)");
            writeln("The code root defaults to CODE_ROOT, then ~/code. --project selects a folder at start.");
            writeln("--locale overrides the system locale used to select README.<locale>.<ext> variants.");
            return 0;
        }
        else
        {
            stderr.writeln("Unknown option: ", a);
            return 2;
        }
    }

    if (root.length == 0)
        root = defaultCodeRoot(environment.get("CODE_ROOT", ""), environment.get("USERPROFILE", environment.get("HOME", "")));

    auto session = new ProjectsSession(root, locale.length ? [locale] : null);
    if (project.length && !session.selectPath(project))
        stderr.writeln("Folder is not in the code root index: ", project);

    if (headless)
        return runHeadless(session, screenshot, darkTheme);
    return runWindowedApp(session, screenshot, settleMs, darkTheme);
}
