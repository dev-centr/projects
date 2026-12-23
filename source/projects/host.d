/// Headless (tests, screenshots) and GPU windowed (GLFW + Vello) host for DevCentr Projects.
module projects.host;

import core.time : msecs;
import std.file : exists, mkdirRecurse, write;
import std.path : dirName;
import std.stdio : stderr, writeln;

import dew;
import dui;

import projects.info;
import projects.session;
import projects.ui;

version (Windows)
{
    import core.sys.windows.windows;
}

/// Render the UI with the software backend, optionally write a PNG. Used by tests, CI and docs screenshots.
int runHeadless(ProjectsSession session, string screenshotPath, bool darkTheme, uint w = 1280, uint h = 800) @trusted
{
    auto backend = new SoftwareBackend(w, h);
    DuiApp app;
    app.theme.reset(darkTheme ? ThemeMode.dark : ThemeMode.light);
    bindProjectsStates(app, session);
    app.init((ref UiBuilder ui) { return buildProjectsRoot(session); }, backend);
    app.theme.reset(darkTheme ? ThemeMode.dark : ThemeMode.light);
    app.dew.resize(w, h);
    renderProjectsFrame(app);

    if (screenshotPath.length)
    {
        ubyte[] rgba;
        uint cw, ch;
        if (!backend.captureRgba(rgba, cw, ch))
        {
            stderr.writeln("screenshot capture failed");
            return 1;
        }
        auto png = encodeRgbaToPng(rgba, cw, ch);
        auto d = dirName(screenshotPath);
        if (d.length && d != "." && !exists(d))
            mkdirRecurse(d);
        write(screenshotPath, png);
        writeln("wrote ", screenshotPath);
    }
    writeln("headless OK; cmds=", app.dew.list.cmds.length, " ", session.status);
    return 0;
}

version (ProjectsWindowed)
{
    import glfw3.api;

    version (Windows)
    {
        extern (C) HWND glfwGetWin32Window(GLFWwindow* window);
    }

    private __gshared string[] gPendingText;
    private __gshared KeyEvent[] gPendingKeys;
    private __gshared float gWheel;

    private extern (C) void charThunk(GLFWwindow* win, uint codepoint) nothrow
    {
        try
        {
            import std.utf : encode;
            if (codepoint < 32 || codepoint == 127)
                return;
            char[4] buf;
            const n = encode(buf, cast(dchar) codepoint);
            gPendingText ~= buf[0 .. n].idup;
        }
        catch (Throwable)
        {
        }
    }

    private string glfwKeyName(int key) @trusted nothrow
    {
        switch (key)
        {
        case GLFW_KEY_BACKSPACE: return "Backspace";
        case GLFW_KEY_DELETE: return "Delete";
        case GLFW_KEY_ENTER: case GLFW_KEY_KP_ENTER: return "Enter";
        case GLFW_KEY_TAB: return "Tab";
        case GLFW_KEY_ESCAPE: return "Escape";
        case GLFW_KEY_LEFT: return "ArrowLeft";
        case GLFW_KEY_RIGHT: return "ArrowRight";
        case GLFW_KEY_UP: return "ArrowUp";
        case GLFW_KEY_DOWN: return "ArrowDown";
        case GLFW_KEY_HOME: return "Home";
        case GLFW_KEY_END: return "End";
        case GLFW_KEY_PAGE_UP: return "PageUp";
        case GLFW_KEY_PAGE_DOWN: return "PageDown";
        default: return "";
        }
    }

    private extern (C) void keyThunk(GLFWwindow* win, int key, int scancode, int action, int mods) nothrow
    {
        try
        {
            if (action != GLFW_PRESS && action != GLFW_REPEAT)
                return;
            auto name = glfwKeyName(key);
            if (name.length == 0)
            {
                // Ctrl shortcuts (select all, copy, paste, undo) arrive as control keys.
                if ((mods & GLFW_MOD_CONTROL) && key >= GLFW_KEY_A && key <= GLFW_KEY_Z)
                    name = [cast(char) ('a' + (key - GLFW_KEY_A))];
                else
                    return;
            }
            KeyEvent ev;
            ev.phase = KeyPhase.Down;
            ev.key = name;
            ev.shift = (mods & GLFW_MOD_SHIFT) != 0;
            ev.ctrl = (mods & GLFW_MOD_CONTROL) != 0;
            ev.alt = (mods & GLFW_MOD_ALT) != 0;
            gPendingKeys ~= ev;
        }
        catch (Throwable)
        {
        }
    }

    private extern (C) void scrollThunk(GLFWwindow* win, double dx, double dy) nothrow
    {
        gWheel -= cast(float) dy * 40f;
    }

    private bool attachVelloBackend(VelloRenderBackend gpu, GLFWwindow* window, uint w, uint h) @trusted
    {
        version (Windows)
        {
            HWND hwnd = glfwGetWin32Window(window);
            HINSTANCE hinstance = GetModuleHandleA(null);
            gpu.attach(cast(void*) hwnd, cast(void*) hinstance, w, h);
            return gpu.attached;
        }
        else
            return false;
    }

    /// Give the window the icon that is linked into the exe (resource id 1, see assets/windows/projects.rc),
    /// for the title bar, Alt+Tab and the taskbar.
    private void setWindowIconFromResource(GLFWwindow* window) @trusted
    {
        version (Windows)
        {
            HWND hwnd = glfwGetWin32Window(window);
            HINSTANCE inst = GetModuleHandleW(null);
            const bigW = GetSystemMetrics(SM_CXICON);
            const smallW = GetSystemMetrics(SM_CXSMICON);
            auto big = LoadImageW(inst, cast(const(wchar)*) cast(size_t) 1, IMAGE_ICON, bigW, bigW, LR_DEFAULTCOLOR);
            auto small = LoadImageW(inst, cast(const(wchar)*) cast(size_t) 1, IMAGE_ICON, smallW, smallW, LR_DEFAULTCOLOR);
            if (big !is null)
                SendMessageW(hwnd, WM_SETICON, ICON_BIG, cast(LPARAM) big);
            if (small !is null)
                SendMessageW(hwnd, WM_SETICON, ICON_SMALL, cast(LPARAM) small);
        }
    }

    /// Run the window. When screenshotPath is set, capture the GPU frame after settleMs and exit.
    int runWindowedApp(ProjectsSession session, string screenshotPath, int settleMs, bool darkTheme) @trusted
    {
        if (!glfwInit())
        {
            stderr.writeln("glfwInit failed");
            return 1;
        }
        scope (exit)
            glfwTerminate();

        glfwWindowHint(GLFW_CLIENT_API, GLFW_NO_API);
        enum int winW = 1280;
        enum int winH = 800;
        auto window = glfwCreateWindow(winW, winH, "DevCentr Projects", null, null);
        if (window is null)
        {
            stderr.writeln("glfwCreateWindow failed");
            return 1;
        }
        scope (exit)
            glfwDestroyWindow(window);
        setWindowIconFromResource(window);

        auto gpu = new VelloRenderBackend();
        if (!attachVelloBackend(gpu, window, winW, winH))
        {
            stderr.writeln("Vello GPU surface attach failed on this platform.");
            return 1;
        }
        scope (exit)
            gpu.shutdown();
        version (Windows)
            session.hwnd = cast(void*) glfwGetWin32Window(window);

        glfwSetCharCallback(window, cast(GLFWcharfun) &charThunk);
        glfwSetKeyCallback(window, cast(GLFWkeyfun) &keyThunk);
        glfwSetScrollCallback(window, cast(GLFWscrollfun) &scrollThunk);

        DuiApp app;
        app.theme.reset(darkTheme ? ThemeMode.dark : ThemeMode.light);
        bindProjectsStates(app, session);
        app.init((ref UiBuilder ui) { return buildProjectsRoot(session); }, gpu);
        app.theme.reset(darkTheme ? ThemeMode.dark : ThemeMode.light);

        {
            int fbW, fbH;
            glfwGetFramebufferSize(window, &fbW, &fbH);
            float sx, sy;
            glfwGetWindowContentScale(window, &sx, &sy);
            app.dew.syncFromFramebuffer(fbW, fbH, ScaleFactor(sx, sy));
        }
        renderProjectsFrame(app);

        import std.datetime.stopwatch : StopWatch, AutoStart;
        auto clock = StopWatch(AutoStart.yes);
        bool captured = false;
        int exitCode = 0;

        bool mouseWasDown;
        double lastMx = -1, lastMy = -1;
        while (!glfwWindowShouldClose(window))
        {
            glfwWaitEventsTimeout(0.033);

            foreach (k; gPendingKeys)
                app.key(k);
            gPendingKeys = null;
            foreach (t; gPendingText)
            {
                TextInputEvent ev;
                ev.text = t;
                app.textInput(ev);
            }
            gPendingText = null;
            if (gWheel != 0)
            {
                WheelEvent we;
                we.dy = gWheel;
                app.wheel(we);
                gWheel = 0;
                app.requestRebuild();
            }

            int fbW, fbH;
            glfwGetFramebufferSize(window, &fbW, &fbH);
            if (fbW <= 0 || fbH <= 0)
                continue;
            float sx, sy;
            glfwGetWindowContentScale(window, &sx, &sy);
            app.dew.syncFromFramebuffer(fbW, fbH, ScaleFactor(sx, sy));

            double mx, my;
            glfwGetCursorPos(window, &mx, &my);
            const down = glfwGetMouseButton(window, GLFW_MOUSE_BUTTON_LEFT) == GLFW_PRESS;
            if (down != mouseWasDown || mx != lastMx || my != lastMy)
            {
                PointerEvent ev;
                ev.x = cast(float) mx;
                ev.y = cast(float) my;
                ev.kind = PointerKind.Mouse;
                ev.phase = (down != mouseWasDown)
                    ? (down ? PointerPhase.Down : PointerPhase.Up)
                    : PointerPhase.Move;
                ev.button = PointerButton.Left;
                ev.pressed = down;
                ev.primary = true;
                app.pointer(ev);
                if (down != mouseWasDown)
                    app.requestRebuild();
            }
            mouseWasDown = down;
            lastMx = mx;
            lastMy = my;

            app.frame(33);
            renderProjectsFrame(app);

            if (screenshotPath.length && !captured && clock.peek.total!"msecs" >= settleMs)
            {
                captured = true;
                ubyte[] rgba;
                uint w, h;
                if (gpu.captureRgba(rgba, w, h))
                {
                    auto png = encodeRgbaToPng(rgba, w, h);
                    auto d = dirName(screenshotPath);
                    if (d.length && d != "." && !exists(d))
                        mkdirRecurse(d);
                    write(screenshotPath, png);
                    writeln("wrote ", screenshotPath, " (", w, "x", h, ")");
                }
                else
                {
                    stderr.writeln("GPU screenshot readback failed");
                    exitCode = 1;
                }
                break;
            }
        }
        return exitCode;
    }
}
else
{
    int runWindowedApp(ProjectsSession session, string screenshotPath, int settleMs, bool darkTheme) @trusted
    {
        stderr.writeln("Built without GPU windowing (use dub build -c windowed). Running headless check.");
        return runHeadless(session, screenshotPath, darkTheme);
    }
}
