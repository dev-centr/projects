/// Things the Projects app does to the outside world: open a folder, open a web page, copy text.
module projects.actions;

import std.process : Config, spawnProcess;

/// Open a folder in the system file manager. Returns false when it could not be started.
bool openFolder(string path) @trusted
{
    try
    {
        version (Windows)
            spawnProcess(["explorer.exe", path], null, Config.suppressConsole | Config.detached);
        else version (OSX)
            spawnProcess(["open", path], null, Config.detached);
        else
            spawnProcess(["xdg-open", path], null, Config.detached);
        return true;
    }
    catch (Exception)
        return false;
}

/// Open an http(s) url in the default browser. Anything else is refused.
bool openUrl(string url) @trusted
{
    import std.algorithm : startsWith;
    if (!(url.startsWith("https://") || url.startsWith("http://")))
        return false;
    try
    {
        version (Windows)
            spawnProcess(["rundll32.exe", "url.dll,FileProtocolHandler", url], null, Config.suppressConsole | Config.detached);
        else version (OSX)
            spawnProcess(["open", url], null, Config.detached);
        else
            spawnProcess(["xdg-open", url], null, Config.detached);
        return true;
    }
    catch (Exception)
        return false;
}
