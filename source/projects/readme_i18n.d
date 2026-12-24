/// README internationalization standard (`README.<locale>.<ext>`) discovery,
/// BCP 47 locale matching, native endonym lookup, RTL detection, and block parsing.
///
/// Specification: https://docs.devcentr.org/general-knowledge/reference/readme-internationalization/
module projects.readme_i18n;

import std.algorithm : canFind, sort, startsWith;
import std.array : array, join;
import std.ascii : isAlpha, isDigit;
import std.file : DirEntry, SpanMode, dirEntries, exists, isDir, isFile, readText;
import std.path : baseName, buildPath;
import std.string : indexOf, lineSplitter, strip;

version (Windows)
{
    pragma(lib, "kernel32");
    private extern (Windows) int GetUserDefaultLocaleName(wchar* lpLocaleName, int cchLocaleName) nothrow @nogc;
}

/// Priority order of supported README extensions (earliest wins within the same directory + locale).
immutable string[] readmeExtensions = [
    "md", "markdown", "adoc", "asciidoc", "cmk", "rst", "txt",
];

/// Closed ISO 639-1 2-letter primary language registry (excluding `kr`, commonly misused for Korean `ko`).
private immutable string[] iso639_1 = [
    "aa", "ab", "ae", "af", "ak", "am", "an", "ar", "as", "av", "ay", "az",
    "ba", "be", "bg", "bh", "bi", "bm", "bn", "bo", "br", "bs",
    "ca", "ce", "ch", "co", "cr", "cs", "cu", "cv", "cy",
    "da", "de", "dv", "dz",
    "ee", "el", "en", "eo", "es", "et", "eu",
    "fa", "ff", "fi", "fj", "fo", "fr", "fy",
    "ga", "gd", "gl", "gn", "gu", "gv",
    "ha", "he", "hi", "ho", "hr", "ht", "hu", "hy", "hz",
    "ia", "id", "ie", "ig", "ii", "ik", "io", "is", "it", "iu",
    "ja", "jv",
    "ka", "kg", "ki", "kj", "kk", "kl", "km", "kn", "ko", "ks", "ku", "kv", "kw", "ky",
    "la", "lb", "lg", "li", "ln", "lo", "lt", "lu", "lv",
    "mg", "mh", "mi", "mk", "ml", "mn", "mr", "ms", "mt", "my",
    "na", "nb", "nd", "ne", "ng", "nl", "nn", "no", "nr", "nv", "ny",
    "oc", "oj", "om", "or", "os",
    "pa", "pi", "pl", "ps", "pt",
    "qu",
    "rm", "rn", "ro", "ru", "rw",
    "sa", "sc", "sd", "se", "sg", "si", "sk", "sl", "sm", "sn", "so", "sq", "sr", "ss", "st", "su", "sv", "sw",
    "ta", "te", "tg", "th", "ti", "tk", "tl", "tn", "to", "tr", "ts", "tt", "tw", "ty",
    "ug", "uk", "ur", "uz",
    "ve", "vi", "vo",
    "wa", "wo",
    "xh",
    "yi", "yo",
    "za", "zh", "zu",
];

/// Curated ISO 639-2/3 allowlist for widely translated languages without a 2-letter code.
private immutable string[] iso639_3Allowlist = [
    "ast", "ceb", "ckb", "fil", "haw", "jbo", "kab", "kok",
    "mai", "mni", "nds", "pap", "scn", "tok", "wuu", "yue",
];

/// RTL primary language subtags.
private immutable string[] rtlPrimaryTags = [
    "ar", "ckb", "dv", "fa", "he", "iw", "ps", "sd", "ug", "ur", "yi",
];

/// RTL ISO 15924 script subtags.
private immutable string[] rtlScriptTags = [
    "Arab", "Hebr", "Syrc", "Thaa",
];

/// Native endonym table for common locales.
private struct EndonymEntry
{
    string tag;
    string name;
}

private immutable EndonymEntry[] endonyms = [
    EndonymEntry("af", "Afrikaans"),
    EndonymEntry("ar", "العربية"),
    EndonymEntry("ast", "Asturianu"),
    EndonymEntry("bg", "Български"),
    EndonymEntry("bn", "বাংলা"),
    EndonymEntry("ca", "Català"),
    EndonymEntry("ceb", "Cebuano"),
    EndonymEntry("ckb", "کوردیی ناوەندی"),
    EndonymEntry("cs", "Čeština"),
    EndonymEntry("cy", "Cymraeg"),
    EndonymEntry("da", "Dansk"),
    EndonymEntry("de", "Deutsch"),
    EndonymEntry("el", "Ελληνικά"),
    EndonymEntry("en", "English"),
    EndonymEntry("en-GB", "English (UK)"),
    EndonymEntry("en-US", "English (US)"),
    EndonymEntry("es", "Español"),
    EndonymEntry("es-419", "Español (Latinoamérica)"),
    EndonymEntry("et", "Eesti"),
    EndonymEntry("eu", "Euskara"),
    EndonymEntry("fa", "فارسی"),
    EndonymEntry("fi", "Suomi"),
    EndonymEntry("fil", "Filipino"),
    EndonymEntry("fr", "Français"),
    EndonymEntry("ga", "Gaeilge"),
    EndonymEntry("gl", "Galego"),
    EndonymEntry("he", "עברית"),
    EndonymEntry("hi", "हिन्दी"),
    EndonymEntry("hr", "Hrvatski"),
    EndonymEntry("hu", "Magyar"),
    EndonymEntry("id", "Bahasa Indonesia"),
    EndonymEntry("is", "Íslenska"),
    EndonymEntry("it", "Italiano"),
    EndonymEntry("ja", "日本語"),
    EndonymEntry("ko", "한국어"),
    EndonymEntry("lt", "Lietuvių"),
    EndonymEntry("lv", "Latviešu"),
    EndonymEntry("ms", "Bahasa Melayu"),
    EndonymEntry("nb", "Norsk bokmål"),
    EndonymEntry("nds", "Plattdüütsch"),
    EndonymEntry("nl", "Nederlands"),
    EndonymEntry("no", "Norsk"),
    EndonymEntry("pl", "Polski"),
    EndonymEntry("pt", "Português"),
    EndonymEntry("pt-BR", "Português (Brasil)"),
    EndonymEntry("pt-PT", "Português (Portugal)"),
    EndonymEntry("ro", "Română"),
    EndonymEntry("ru", "Русский"),
    EndonymEntry("sk", "Slovenčina"),
    EndonymEntry("sl", "Slovenščina"),
    EndonymEntry("sr", "Српски"),
    EndonymEntry("sv", "Svenska"),
    EndonymEntry("sw", "Kiswahili"),
    EndonymEntry("ta", "தமிழ்"),
    EndonymEntry("te", "తెలుగు"),
    EndonymEntry("th", "ไทย"),
    EndonymEntry("tr", "Türkçe"),
    EndonymEntry("uk", "Українська"),
    EndonymEntry("ur", "اردو"),
    EndonymEntry("vi", "Tiếng Việt"),
    EndonymEntry("wuu", "吴语"),
    EndonymEntry("yue", "粵語"),
    EndonymEntry("zh", "中文"),
    EndonymEntry("zh-CN", "简体中文"),
    EndonymEntry("zh-HK", "繁體中文 (香港)"),
    EndonymEntry("zh-Hans", "简体中文"),
    EndonymEntry("zh-Hans-CN", "简体中文"),
    EndonymEntry("zh-Hant", "繁體中文"),
    EndonymEntry("zh-Hant-TW", "繁體中文"),
    EndonymEntry("zh-TW", "繁體中文"),
];

/// One discovered README variant in a repository.
struct ReadmeVariant
{
    string locale;         /// Canonical BCP 47 locale from filename ("" for default README.<ext>).
    string declaredLocale; /// Optional BCP 47 locale declared inside default README header.
    string displayName;    /// Native endonym (or "Default", or "<Endonym> (Default)").
    string relPath;        /// Path relative to repo root using `/` separators (e.g. "readme/README.en.md").
    string fullPath;       /// Absolute filesystem path.
    string ext;            /// Lowercase canonical extension (e.g. "md", "adoc", "cmk").
    bool isDefault;        /// True for root unlocalized README.<ext>.
    bool isRtl;            /// True when effective locale is right-to-left.

    /// Effective BCP 47 tag participating in locale matching.
    string effectiveLocale() const @safe pure nothrow @nogc
    {
        return locale.length ? locale : declaredLocale;
    }
}

/// All README variants discovered for a single repository.
struct ReadmeSet
{
    ReadmeVariant[] variants;
    size_t defaultIndex;

    bool empty() const @safe pure nothrow @nogc
    {
        return variants.length == 0;
    }

    bool hasTranslations() const @safe pure nothrow @nogc
    {
        return variants.length > 1;
    }
}

/// Structured content block for native desktop rendering.
enum ReadmeBlockKind : ubyte
{
    heading1,
    heading2,
    heading3,
    paragraph,
    listItem,
    codeBlock,
    separator,
}

struct ReadmeBlock
{
    ReadmeBlockKind kind;
    string text;
}

private bool isAsciiAlphaString(string s) @safe pure nothrow @nogc
{
    if (s.length == 0)
        return false;
    foreach (c; s)
        if (!((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')))
            return false;
    return true;
}

private bool isAsciiDigitString(string s) @safe pure nothrow @nogc
{
    if (s.length == 0)
        return false;
    foreach (c; s)
        if (c < '0' || c > '9')
            return false;
    return true;
}

private char asciiLowerChar(char c) @safe pure nothrow @nogc
{
    return (c >= 'A' && c <= 'Z') ? cast(char)(c + 32) : c;
}

private string asciiLower(string s) @safe pure
{
    char[] buf = new char[](s.length);
    foreach (i, c; s)
        buf[i] = (c >= 'A' && c <= 'Z') ? cast(char)(c + 32) : c;
    return buf.idup;
}

private string asciiUpper(string s) @safe pure
{
    char[] buf = new char[](s.length);
    foreach (i, c; s)
        buf[i] = (c >= 'a' && c <= 'z') ? cast(char)(c - 32) : c;
    return buf.idup;
}

private string asciiTitle(string s) @safe pure
{
    if (s.length == 0)
        return s;
    char[] buf = new char[](s.length);
    foreach (i, c; s)
    {
        if (i == 0)
            buf[i] = (c >= 'a' && c <= 'z') ? cast(char)(c - 32) : c;
        else
            buf[i] = (c >= 'A' && c <= 'Z') ? cast(char)(c + 32) : c;
    }
    return buf.idup;
}

private bool isKnownPrimarySubtag(string lowerLang) @safe pure nothrow @nogc
{
    if (lowerLang.length == 2)
    {
        foreach (code; iso639_1)
            if (code == lowerLang)
                return true;
        return false;
    }
    if (lowerLang.length == 3)
    {
        foreach (code; iso639_3Allowlist)
            if (code == lowerLang)
                return true;
        return false;
    }
    return false;
}

/// Validate and canonicalize a BCP 47 locale tag matching
/// `^[a-z]{2,3}(?:-[a-z]{4})?(?:-(?:[a-z]{2}|[0-9]{3}))?$` with ISO 639 validation.
bool isValidBcp47Locale(string raw, out string normalized) @safe pure
{
    normalized = "";
    const s = strip(raw);
    if (s.length < 2 || s.length > 15)
        return false;

    string[] parts;
    size_t start = 0;
    foreach (i, c; s)
    {
        if (c == '-')
        {
            if (i == start)
                return false;
            parts ~= s[start .. i];
            start = i + 1;
        }
    }
    if (start >= s.length)
        return false;
    parts ~= s[start .. $];

    if (parts.length < 1 || parts.length > 3)
        return false;

    const p0 = parts[0];
    if ((p0.length != 2 && p0.length != 3) || !isAsciiAlphaString(p0))
        return false;
    const lang = asciiLower(p0);
    if (!isKnownPrimarySubtag(lang))
        return false;

    if (parts.length == 1)
    {
        normalized = lang;
        return true;
    }

    if (parts.length == 2)
    {
        const p1 = parts[1];
        if (p1.length == 4 && isAsciiAlphaString(p1))
        {
            normalized = lang ~ "-" ~ asciiTitle(p1);
            return true;
        }
        if (p1.length == 2 && isAsciiAlphaString(p1))
        {
            normalized = lang ~ "-" ~ asciiUpper(p1);
            return true;
        }
        if (p1.length == 3 && isAsciiDigitString(p1))
        {
            normalized = lang ~ "-" ~ p1;
            return true;
        }
        return false;
    }

    // parts.length == 3: language-Script-REGION
    const script = parts[1];
    const region = parts[2];
    if (script.length != 4 || !isAsciiAlphaString(script))
        return false;
    if (!((region.length == 2 && isAsciiAlphaString(region))
        || (region.length == 3 && isAsciiDigitString(region))))
        return false;

    const normRegion = isAsciiAlphaString(region) ? asciiUpper(region) : region;
    normalized = lang ~ "-" ~ asciiTitle(script) ~ "-" ~ normRegion;
    return true;
}

/// Normalize POSIX/OS locale strings (e.g. `en_US.UTF-8`, `zh_CN.UTF-8@euro`) to BCP 47.
string normalizeEnvLocale(string raw) @safe pure
{
    auto s = strip(raw);
    if (s.length == 0)
        return "";
    // Strip codeset (.UTF-8) and modifier (@euro)
    const dot = s.indexOf('.');
    if (dot >= 0)
        s = s[0 .. dot];
    const at = s.indexOf('@');
    if (at >= 0)
        s = s[0 .. at];
    const low = asciiLower(s);
    if (low == "c" || low == "posix")
        return "";
    char[] replaced = new char[](s.length);
    foreach (i, c; s)
        replaced[i] = (c == '_') ? '-' : c;
    string norm;
    if (isValidBcp47Locale(replaced.idup, norm))
        return norm;
    return "";
}

/// Detect the current user's preferred locale from env overrides or OS APIs.
string detectSystemLocale() @trusted
{
    import std.process : environment;

    foreach (varName; ["DEVCENTR_README_LOCALE", "LC_ALL", "LC_MESSAGES", "LANG"])
    {
        const val = environment.get(varName, "");
        if (val.length)
        {
            const norm = normalizeEnvLocale(val);
            if (norm.length)
                return norm;
        }
    }

    version (Windows)
    {
        wchar[85] buf;
        const len = GetUserDefaultLocaleName(buf.ptr, cast(int) buf.length);
        if (len > 1)
        {
            import std.conv : to;
            try
            {
                const raw = to!string(buf[0 .. len - 1]);
                const norm = normalizeEnvLocale(raw);
                if (norm.length)
                    return norm;
            }
            catch (Exception)
            {
            }
        }
    }

    return "en";
}

/// Return the native endonym for a locale, or the normalized tag if unknown.
string nativeLocaleName(string locale) @safe pure
{
    string norm;
    if (!isValidBcp47Locale(locale, norm))
        return locale;
    foreach (entry; endonyms)
        if (asciiLower(entry.tag) == asciiLower(norm))
            return entry.name;
    // Try primary subtag fallback only? Per spec, fall back to normalized BCP 47 tag.
    return norm;
}

/// True when the locale uses a right-to-left script.
bool isRtlLocale(string locale) @safe pure nothrow @nogc
{
    if (locale.length < 2)
        return false;
    size_t pos = 0;
    size_t segIdx = 0;
    while (pos <= locale.length)
    {
        size_t end = pos;
        while (end < locale.length && locale[end] != '-')
            end++;
        const seg = locale[pos .. end];
        if (segIdx == 0)
        {
            foreach (p; rtlPrimaryTags)
            {
                if (seg.length == p.length)
                {
                    bool eq = true;
                    foreach (i; 0 .. seg.length)
                        if (asciiLowerChar(seg[i]) != asciiLowerChar(p[i]))
                        {
                            eq = false;
                            break;
                        }
                    if (eq)
                        return true;
                }
            }
        }
        else if (seg.length == 4)
        {
            foreach (sc; rtlScriptTags)
            {
                if (seg.length == sc.length)
                {
                    bool eq = true;
                    foreach (i; 0 .. seg.length)
                        if (asciiLowerChar(seg[i]) != asciiLowerChar(sc[i]))
                        {
                            eq = false;
                            break;
                        }
                    if (eq)
                        return true;
                }
            }
        }
        segIdx++;
        if (end >= locale.length)
            break;
        pos = end + 1;
    }
    return false;
}

/// Extension priority index (smaller = higher priority; -1 if not a README extension).
int readmeExtPriority(string ext) @safe pure nothrow @nogc
{
    foreach (i, candidate; readmeExtensions)
    {
        if (ext.length == candidate.length)
        {
            bool eq = true;
            foreach (j; 0 .. ext.length)
                if (asciiLowerChar(ext[j]) != candidate[j])
                {
                    eq = false;
                    break;
                }
            if (eq)
                return cast(int) i;
        }
    }
    return -1;
}

/// Parse a filename such as `README.md`, `README.pt-BR.md`, or `readme.zh-Hans.adoc`.
bool parseReadmeName(string fileName, out bool isDefault, out string locale, out string ext) @safe pure
{
    isDefault = false;
    locale = "";
    ext = "";

    const dotLast = lastIndexOfChar(fileName, '.');
    if (dotLast <= 0 || dotLast + 1 >= fileName.length)
        return false;

    const rawExt = asciiLower(fileName[dotLast + 1 .. $]);
    if (readmeExtPriority(rawExt) < 0)
        return false;

    const stemPart = fileName[0 .. dotLast];
    if (asciiLower(stemPart) == "readme")
    {
        isDefault = true;
        ext = rawExt;
        return true;
    }

    const dotFirst = stemPart.indexOf('.');
    if (dotFirst <= 0 || dotFirst + 1 >= stemPart.length)
        return false;

    if (asciiLower(stemPart[0 .. dotFirst]) != "readme")
        return false;

    const rawLocale = stemPart[dotFirst + 1 .. $];
    // Reject extra dots (e.g. README.foo.bar.md)
    if (rawLocale.indexOf('.') >= 0)
        return false;

    string norm;
    if (!isValidBcp47Locale(rawLocale, norm))
        return false;

    isDefault = false;
    locale = norm;
    ext = rawExt;
    return true;
}

private ptrdiff_t lastIndexOfChar(string s, char ch) @safe pure nothrow @nogc
{
    for (ptrdiff_t i = cast(ptrdiff_t) s.length - 1; i >= 0; i--)
        if (s[i] == ch)
            return i;
    return -1;
}

/// Inspect the first 25 lines of a default README for an optional declared locale.
string detectDeclaredLocale(string content, string ext) @safe pure
{
    const isAdoc = (ext == "adoc" || ext == "asciidoc");
    size_t lineCount = 0;
    foreach (rawLine; content.lineSplitter)
    {
        if (lineCount++ >= 25)
            break;
        const line = strip(rawLine);
        if (line.length == 0)
            continue;

        // HTML comment: <!-- readme-locale: <bcp47> -->
        if (line.startsWith("<!--") && line.length >= 9)
        {
            const closeIdx = line.indexOf("-->");
            if (closeIdx > 4)
            {
                const inner = strip(line[4 .. closeIdx]);
                const colon = inner.indexOf(':');
                if (colon > 0 && asciiLower(strip(inner[0 .. colon])) == "readme-locale")
                {
                    string norm;
                    if (isValidBcp47Locale(strip(inner[colon + 1 .. $]), norm))
                        return norm;
                }
            }
        }

        if (isAdoc)
        {
            // AsciiDoc attribute: :lang: <bcp47>
            if (line.startsWith(":") && line.length > 7)
            {
                const low = asciiLower(line);
                if (low.startsWith(":lang:"))
                {
                    string norm;
                    if (isValidBcp47Locale(strip(line[6 .. $]), norm))
                        return norm;
                }
            }
            // AsciiDoc comment: // readme-locale: <bcp47>
            if (line.startsWith("//"))
            {
                const inner = strip(line[2 .. $]);
                const colon = inner.indexOf(':');
                if (colon > 0 && asciiLower(strip(inner[0 .. colon])) == "readme-locale")
                {
                    string norm;
                    if (isValidBcp47Locale(strip(inner[colon + 1 .. $]), norm))
                        return norm;
                }
            }
        }
    }
    return "";
}

private string readHead(string path, size_t maxBytes = 4096) @trusted
{
    try
    {
        import std.file : read;
        auto data = cast(const(char)[]) read(path, maxBytes);
        return data.idup;
    }
    catch (Exception)
        return "";
}

private string formatDisplayName(const ReadmeVariant v) @safe pure
{
    if (v.isDefault)
    {
        if (v.declaredLocale.length)
            return nativeLocaleName(v.declaredLocale) ~ " (Default)";
        return "Default";
    }
    return nativeLocaleName(v.locale);
}

/// Discover root `README.<ext>`, root `README.<locale>.<ext>`, and `readme/README.<locale>.<ext>`.
/// Precedence: root overrides `readme/` for the same normalized locale; earlier extension in
/// `readmeExtensions` wins within the same directory.
ReadmeSet discoverReadmes(string repoPath) @trusted
{
    ReadmeSet result;
    if (!exists(repoPath) || !isDir(repoPath))
        return result;

    ReadmeVariant defaultVar;
    bool hasDefault = false;
    int defaultPrio = int.max;

    // Track localized variants by lowercase locale.
    struct LocEntry
    {
        ReadmeVariant v;
        bool fromRoot;
        int extPrio;
    }
    LocEntry[string] localized;

    void considerFile(string fullPath, string fileName, string relDir, bool fromRoot)
    {
        bool isDef;
        string loc, ext;
        if (!parseReadmeName(fileName, isDef, loc, ext))
            return;
        const prio = readmeExtPriority(ext);
        if (prio < 0)
            return;
        const relPath = relDir.length ? (relDir ~ "/" ~ fileName) : fileName;

        if (isDef)
        {
            if (!fromRoot)
                return; // Only root README.<ext> is the unlocalized default.
            if (!hasDefault || prio < defaultPrio)
            {
                hasDefault = true;
                defaultPrio = prio;
                defaultVar = ReadmeVariant("", "", "", relPath, fullPath, ext, true, false);
            }
            return;
        }

        const key = asciiLower(loc);
        if (auto existing = key in localized)
        {
            // Root always beats readme/; same directory compares extension priority.
            if (existing.fromRoot && !fromRoot)
                return;
            if (existing.fromRoot == fromRoot && prio >= existing.extPrio)
                return;
        }
        localized[key] = LocEntry(
            ReadmeVariant(loc, "", "", relPath, fullPath, ext, false, isRtlLocale(loc)),
            fromRoot,
            prio
        );
    }

    string readmeSubDirPath;
    string readmeSubDirName;
    try
    {
        foreach (DirEntry e; dirEntries(repoPath, SpanMode.shallow, false))
        {
            const n = baseName(e.name);
            if (e.isFile)
                considerFile(e.name, n, "", true);
            else if (e.isDir && asciiLower(n) == "readme")
            {
                // Prefer exact lowercase "readme" if both somehow exist on case-sensitive FS.
                if (readmeSubDirPath.length == 0 || n == "readme")
                {
                    readmeSubDirPath = e.name;
                    readmeSubDirName = n;
                }
            }
        }
    }
    catch (Exception)
    {
    }

    if (readmeSubDirPath.length)
    {
        try
        {
            foreach (DirEntry e; dirEntries(readmeSubDirPath, SpanMode.shallow, false))
            {
                if (e.isFile)
                    considerFile(e.name, baseName(e.name), readmeSubDirName, false);
            }
        }
        catch (Exception)
        {
        }
    }

    if (hasDefault)
    {
        defaultVar.declaredLocale = detectDeclaredLocale(readHead(defaultVar.fullPath), defaultVar.ext);
        defaultVar.isRtl = isRtlLocale(defaultVar.effectiveLocale);
        defaultVar.displayName = formatDisplayName(defaultVar);
        result.variants ~= defaultVar;
        result.defaultIndex = 0;
    }

    ReadmeVariant[] locs;
    foreach (entry; localized.byValue)
    {
        auto v = entry.v;
        v.displayName = formatDisplayName(v);
        locs ~= v;
    }
    locs.sort!((a, b) => asciiLower(a.locale) < asciiLower(b.locale));
    result.variants ~= locs;

    if (!hasDefault && result.variants.length > 0)
    {
        // Fallback default index when only localized files exist: prefer `en`, else `en-*`, else 0.
        size_t fallbackIdx = 0;
        bool foundEn = false;
        foreach (i, v; result.variants)
        {
            const low = asciiLower(v.locale);
            if (low == "en")
            {
                fallbackIdx = i;
                break;
            }
            if (!foundEn && low.startsWith("en-"))
            {
                fallbackIdx = i;
                foundEn = true;
            }
        }
        result.defaultIndex = fallbackIdx;
    }

    return result;
}

private string primarySubtag(string lowerTag) @safe pure nothrow @nogc
{
    const dash = lowerTag.indexOf('-');
    return dash >= 0 ? lowerTag[0 .. dash] : lowerTag;
}

private bool isZhHans(string lowerTag) @safe pure nothrow @nogc
{
    return lowerTag == "zh-hans" || lowerTag == "zh-hans-cn" || lowerTag == "zh-cn"
        || lowerTag == "zh-sg" || lowerTag == "zh-hans-sg";
}

private bool isZhHant(string lowerTag) @safe pure nothrow @nogc
{
    return lowerTag == "zh-hant" || lowerTag == "zh-hant-tw" || lowerTag == "zh-tw"
        || lowerTag == "zh-hk" || lowerTag == "zh-mo" || lowerTag == "zh-hant-hk";
}

private ptrdiff_t findExactLocale(const ReadmeSet set, string lowerWant) @safe pure nothrow @nogc
{
    foreach (i, ref v; set.variants)
    {
        const eff = v.effectiveLocale;
        if (eff.length && asciiLowerEqual(eff, lowerWant))
            return cast(ptrdiff_t) i;
    }
    return -1;
}

private bool asciiLowerEqual(string a, string b) @safe pure nothrow @nogc
{
    if (a.length != b.length)
        return false;
    foreach (i; 0 .. a.length)
        if (asciiLowerChar(a[i]) != asciiLowerChar(b[i]))
            return false;
    return true;
}

/// Resolve the best README index for an ordered list of preferred locales.
/// Implements the exact 5-step deterministic fallback chain in the specification.
size_t resolveReadmeIndex(const ReadmeSet set, const(string)[] preferredLocales) @safe pure
{
    if (set.variants.length == 0)
        return 0;

    foreach (rawPref; preferredLocales)
    {
        const trimmed = asciiLower(strip(rawPref));
        if (trimmed.length == 0)
            continue;
        if (trimmed == "default")
            return set.defaultIndex;

        const norm = normalizeEnvLocale(rawPref);
        if (norm.length == 0)
            continue;
        const low = asciiLower(norm);

        // 1. Exact match
        const exact = findExactLocale(set, low);
        if (exact >= 0)
            return cast(size_t) exact;

        // 2. Chinese script/region equivalence
        if (isZhHans(low))
        {
            foreach (cand; ["zh-cn", "zh-hans", "zh-hans-cn"])
            {
                const hit = findExactLocale(set, cand);
                if (hit >= 0)
                    return cast(size_t) hit;
            }
        }
        else if (isZhHant(low))
        {
            foreach (cand; ["zh-tw", "zh-hant", "zh-hant-tw", "zh-hk"])
            {
                const hit = findExactLocale(set, cand);
                if (hit >= 0)
                    return cast(size_t) hit;
            }
        }

        // 3. Prefix stripping (e.g. zh-Hans-CN -> zh-Hans -> zh, pt-BR -> pt)
        string prefix = low;
        while (true)
        {
            const dash = lastIndexOfChar(prefix, '-');
            if (dash < 0)
                break;
            prefix = prefix[0 .. dash];
            const hit = findExactLocale(set, prefix);
            if (hit >= 0)
                return cast(size_t) hit;
        }

        // 4. Primary-language sibling (do not cross Simplified <-> Traditional Chinese
        //    when the request explicitly named a script/region, unless only one zh-* exists).
        const wantPrimary = primarySubtag(low);
        const wantHans = isZhHans(low);
        const wantHant = isZhHant(low);

        if (wantHans || wantHant)
        {
            size_t zhCount = 0;
            size_t onlyZhIdx = 0;
            foreach (i, ref v; set.variants)
            {
                const effLow = asciiLower(v.effectiveLocale);
                if (effLow.length && primarySubtag(effLow) == "zh")
                {
                    zhCount++;
                    onlyZhIdx = i;
                }
            }
            if (zhCount == 1)
                return onlyZhIdx;
        }
        else
        {
            foreach (i, ref v; set.variants)
            {
                const effLow = asciiLower(v.effectiveLocale);
                if (effLow.length && primarySubtag(effLow) == wantPrimary)
                    return i;
            }
        }
    }

    // 5. Default fallback (root default, or en/en-*/0 computed during discovery).
    return set.defaultIndex;
}

/// Strip bounded manual forge language-switcher comment blocks:
///   <!-- readme-i18n:start ... --> ... <!-- readme-i18n:end -->
///   <!-- languages:start ... --> ... <!-- languages:end -->
string stripManualLangBar(string content) @safe pure
{
    string cur = content;
    foreach (pair; [
        ["readme-i18n:start", "readme-i18n:end"],
        ["languages:start", "languages:end"],
    ])
    {
        while (true)
        {
            const low = asciiLower(cur);
            const startTag = findCommentMarker(low, pair[0]);
            if (startTag < 0)
                break;
            const endTag = findCommentMarker(low, pair[1], cast(size_t) startTag);
            if (endTag < 0)
                break;
            const closeEnd = cur.indexOf("-->", cast(size_t) endTag);
            if (closeEnd < 0)
                break;
            size_t cutEnd = cast(size_t) closeEnd + 3;
            while (cutEnd < cur.length && (cur[cutEnd] == '\r' || cur[cutEnd] == '\n'))
                cutEnd++;
            cur = cur[0 .. cast(size_t) startTag] ~ cur[cutEnd .. $];
        }
    }
    return cur;
}

private ptrdiff_t findCommentMarker(string lowerContent, string marker, size_t fromIdx = 0) @safe pure
{
    size_t pos = fromIdx;
    while (pos < lowerContent.length)
    {
        const openRel = lowerContent[pos .. $].indexOf("<!--");
        if (openRel < 0)
            return -1;
        const openIdx = pos + cast(size_t) openRel;
        const closeRel = lowerContent[openIdx + 4 .. $].indexOf("-->");
        if (closeRel < 0)
            return -1;
        const closeIdx = openIdx + 4 + cast(size_t) closeRel;
        const inner = strip(lowerContent[openIdx + 4 .. closeIdx]);
        if (inner.startsWith(marker))
            return cast(ptrdiff_t) openIdx;
        pos = closeIdx + 3;
    }
    return -1;
}

/// Remove HTML comments from a single line or block.
private string stripHtmlComments(string s) @safe pure
{
    string cur = s;
    while (true)
    {
        const a = cur.indexOf("<!--");
        if (a < 0)
            break;
        const b = cur[a + 4 .. $].indexOf("-->");
        if (b < 0)
        {
            cur = cur[0 .. a];
            break;
        }
        cur = cur[0 .. a] ~ cur[a + 4 + b + 3 .. $];
    }
    return cur;
}

/// Extract readable plain text from inline HTML/Markdown fragments for desktop label rendering.
private string cleanInlineText(string s) @safe pure
{
    string cur = stripHtmlComments(s);

    // Replace <img ... alt="Foo" ...> with empty (badges/logos) unless meaningful alt? Skip noise cleanly.
    char[] outBuf;
    size_t i = 0;
    while (i < cur.length)
    {
        if (cur[i] == '<')
        {
            const close = cur[i .. $].indexOf('>');
            if (close >= 0)
            {
                const tag = asciiLower(strip(cur[i + 1 .. i + close]));
                if (tag == "br" || tag == "br/" || tag == "br /")
                    outBuf ~= ' ';
                i += close + 1;
                continue;
            }
        }
        outBuf ~= cur[i];
        i++;
    }
    string t = outBuf.idup;

    // Strip Markdown images ![alt](url) -> alt (or drop empty)
    while (true)
    {
        const imgStart = t.indexOf("![");
        if (imgStart < 0)
            break;
        const mid = t[imgStart + 2 .. $].indexOf("](");
        if (mid < 0)
            break;
        const urlStart = imgStart + 2 + mid + 2;
        const urlEnd = t[urlStart .. $].indexOf(')');
        if (urlEnd < 0)
            break;
        const alt = t[imgStart + 2 .. imgStart + 2 + mid];
        t = t[0 .. imgStart] ~ (alt.length ? "[" ~ alt ~ "]" : "") ~ t[urlStart + urlEnd + 1 .. $];
    }

    // Strip Markdown links [label](url) -> label
    while (true)
    {
        const a = t.indexOf('[');
        if (a < 0)
            break;
        const mid = t[a + 1 .. $].indexOf("](");
        if (mid < 0)
            break;
        const urlStart = a + 1 + mid + 2;
        const urlEnd = t[urlStart .. $].indexOf(')');
        if (urlEnd < 0)
            break;
        const label = t[a + 1 .. a + 1 + mid];
        t = t[0 .. a] ~ label ~ t[urlStart + urlEnd + 1 .. $];
    }

    // Replace common HTML entities and inline emphasis markers
    import std.array : replace;
    t = t.replace("&middot;", "·")
         .replace("&amp;", "&")
         .replace("&lt;", "<")
         .replace("&gt;", ">")
         .replace("&quot;", "\"")
         .replace("&#39;", "'")
         .replace("**", "")
         .replace("__", "")
         .replace("`", "");

    return strip(t);
}

private string cleanAdocInline(string s) @safe pure
{
    import std.array : replace;
    string t = s;
    // link:url[label] -> label
    while (true)
    {
        const p = t.indexOf("link:");
        if (p < 0)
            break;
        const ob = t[p + 5 .. $].indexOf('[');
        if (ob < 0)
            break;
        const cb = t[p + 5 + ob + 1 .. $].indexOf(']');
        if (cb < 0)
            break;
        const label = t[p + 5 + ob + 1 .. p + 5 + ob + 1 + cb];
        const fallback = t[p + 5 .. p + 5 + ob];
        t = t[0 .. p] ~ (label.length ? label : fallback) ~ t[p + 5 + ob + 1 + cb + 1 .. $];
    }
    t = t.replace("`", "").replace("*", "");
    return strip(t);
}

/// Parse README content into structured blocks for desktop rendering.
ReadmeBlock[] parseReadmeBlocks(string content, string ext, size_t maxBlocks = 160) @safe
{
    ReadmeBlock[] blocks;
    const isAdoc = (ext == "adoc" || ext == "asciidoc");
    const isPlain = (ext == "txt" || ext == "rst");

    void push(ReadmeBlockKind kind, string text)
    {
        if (blocks.length >= maxBlocks)
            return;
        blocks ~= ReadmeBlock(kind, text);
    }

    if (isPlain)
    {
        push(ReadmeBlockKind.codeBlock, strip(content));
        return blocks;
    }

    bool inCode = false;
    string codeFence;
    string[] codeLines;
    string[] paraLines;
    bool inAdocPassthrough = false;
    bool inHtmlComment = false;
    bool skipAdocIfdef = false;

    void flushPara()
    {
        if (paraLines.length == 0)
            return;
        const joined = strip(paraLines.join(" "));
        paraLines = null;
        if (joined.length)
            push(ReadmeBlockKind.paragraph, joined);
    }

    void flushCode()
    {
        if (codeLines.length == 0)
            return;
        push(ReadmeBlockKind.codeBlock, codeLines.join("\n"));
        codeLines = null;
    }

    bool truncated = false;
    foreach (rawLine; content.lineSplitter)
    {
        if (blocks.length >= maxBlocks)
        {
            truncated = true;
            break;
        }
        const trimmed = strip(rawLine);

        if (isAdoc)
        {
            if (trimmed == "++++")
            {
                inAdocPassthrough = !inAdocPassthrough;
                continue;
            }
            if (inAdocPassthrough)
                continue;
            if (trimmed.startsWith("ifdef::") || trimmed.startsWith("ifndef::"))
            {
                skipAdocIfdef = true;
                continue;
            }
            if (trimmed == "endif::[]")
            {
                skipAdocIfdef = false;
                continue;
            }
            if (skipAdocIfdef)
                continue;
            if (trimmed == "----" || trimmed == "....")
            {
                if (inCode)
                {
                    inCode = false;
                    flushCode();
                }
                else
                {
                    flushPara();
                    inCode = true;
                }
                continue;
            }
            if (inCode)
            {
                codeLines ~= rawLine;
                continue;
            }
            if (trimmed.length == 0)
            {
                flushPara();
                continue;
            }
            // Skip AsciiDoc attributes, source headers, macros, and comment lines
            if (trimmed.startsWith(":") || trimmed.startsWith("[source") || trimmed.startsWith("//")
                || trimmed.startsWith("toc::") || trimmed.startsWith("image::"))
                continue;
            if (trimmed.startsWith("=== "))
            {
                flushPara();
                push(ReadmeBlockKind.heading3, cleanAdocInline(trimmed[4 .. $]));
                continue;
            }
            if (trimmed.startsWith("== "))
            {
                flushPara();
                push(ReadmeBlockKind.heading2, cleanAdocInline(trimmed[3 .. $]));
                continue;
            }
            if (trimmed.startsWith("= "))
            {
                flushPara();
                push(ReadmeBlockKind.heading1, cleanAdocInline(trimmed[2 .. $]));
                continue;
            }
            if (trimmed.startsWith("* ") || trimmed.startsWith("** ") || trimmed.startsWith("- ") || trimmed.startsWith(". "))
            {
                flushPara();
                const sp = trimmed.indexOf(' ');
                push(ReadmeBlockKind.listItem, cleanAdocInline(trimmed[sp + 1 .. $]));
                continue;
            }
            const clean = cleanAdocInline(trimmed);
            if (clean.length)
                paraLines ~= clean;
            continue;
        }

        // Markdown / CentrMark
        if (inCode)
        {
            if (trimmed.startsWith(codeFence))
            {
                inCode = false;
                flushCode();
            }
            else
                codeLines ~= rawLine;
            continue;
        }

        if (trimmed.startsWith("```") || trimmed.startsWith("~~~"))
        {
            flushPara();
            inCode = true;
            codeFence = trimmed[0 .. 3];
            continue;
        }

        if (inHtmlComment)
        {
            if (trimmed.indexOf("-->") >= 0)
                inHtmlComment = false;
            continue;
        }
        if (trimmed.startsWith("<!--"))
        {
            if (trimmed.indexOf("-->") < 0)
                inHtmlComment = true;
            continue;
        }

        if (trimmed.length == 0)
        {
            flushPara();
            continue;
        }

        if (trimmed == "---" || trimmed == "***" || trimmed == "___")
        {
            flushPara();
            push(ReadmeBlockKind.separator, "");
            continue;
        }

        if (trimmed.startsWith("### "))
        {
            flushPara();
            push(ReadmeBlockKind.heading3, cleanInlineText(trimmed[4 .. $]));
            continue;
        }
        if (trimmed.startsWith("## "))
        {
            flushPara();
            push(ReadmeBlockKind.heading2, cleanInlineText(trimmed[3 .. $]));
            continue;
        }
        if (trimmed.startsWith("# "))
        {
            flushPara();
            push(ReadmeBlockKind.heading1, cleanInlineText(trimmed[2 .. $]));
            continue;
        }
        if (trimmed.startsWith("- ") || trimmed.startsWith("* ") || trimmed.startsWith("+ "))
        {
            flushPara();
            push(ReadmeBlockKind.listItem, cleanInlineText(trimmed[2 .. $]));
            continue;
        }
        if (trimmed.startsWith("> "))
        {
            flushPara();
            push(ReadmeBlockKind.paragraph, cleanInlineText(trimmed[2 .. $]));
            continue;
        }

        const clean = cleanInlineText(trimmed);
        if (clean.length)
            paraLines ~= clean;
    }

    if (inCode)
        flushCode();
    flushPara();

    if (truncated)
        blocks ~= ReadmeBlock(ReadmeBlockKind.paragraph, "\u2026 (truncated; open the file to view the rest)");

    return blocks;
}

version (unittest)
{
    import std.file : mkdirRecurse, rmdirRecurse, tempDir, write;
    import std.uuid : randomUUID;

    unittest
    {
        string norm;
        assert(isValidBcp47Locale("en", norm) && norm == "en");
        assert(isValidBcp47Locale("pt-br", norm) && norm == "pt-BR");
        assert(isValidBcp47Locale("zh-hans-cn", norm) && norm == "zh-Hans-CN");
        assert(isValidBcp47Locale("es-419", norm) && norm == "es-419");
        assert(isValidBcp47Locale("yue", norm) && norm == "yue");
        assert(isValidBcp47Locale("zh-hant", norm) && norm == "zh-Hant");

        // False-positive guard: non-locale 2/3-letter words MUST be rejected.
        foreach (bad; ["dev", "old", "bak", "tmp", "api", "cli", "win", "mac", "v2", "jp", "kr", "en_US", "en-US-foo"])
            assert(!isValidBcp47Locale(bad, norm), "expected invalid locale: " ~ bad);
    }

    unittest
    {
        assert(normalizeEnvLocale("en_US.UTF-8") == "en-US");
        assert(normalizeEnvLocale("zh_CN.UTF-8@euro") == "zh-CN");
        assert(normalizeEnvLocale("C.UTF-8") == "");
        assert(normalizeEnvLocale("POSIX") == "");
        assert(isRtlLocale("ar"));
        assert(isRtlLocale("he-IL"));
        assert(isRtlLocale("zh-Arab"));
        assert(!isRtlLocale("en"));
        assert(!isRtlLocale("zh-CN"));
        assert(nativeLocaleName("zh-CN") == "简体中文");
        assert(nativeLocaleName("pt-BR") == "Português (Brasil)");
        assert(nativeLocaleName("ar") == "العربية");
    }

    unittest
    {
        bool isDef;
        string loc, ext;
        assert(parseReadmeName("README.md", isDef, loc, ext) && isDef && loc == "" && ext == "md");
        assert(parseReadmeName("readme.adoc", isDef, loc, ext) && isDef && ext == "adoc");
        assert(parseReadmeName("README.pt-BR.md", isDef, loc, ext) && !isDef && loc == "pt-BR" && ext == "md");
        assert(parseReadmeName("README.zh-tw.MD", isDef, loc, ext) && !isDef && loc == "zh-TW" && ext == "md");
        assert(!parseReadmeName("README.dev.md", isDef, loc, ext));
        assert(!parseReadmeName("README.old.md", isDef, loc, ext));
        assert(!parseReadmeName("README.bak.md", isDef, loc, ext));
        assert(!parseReadmeName("README.api.md", isDef, loc, ext));
        assert(!parseReadmeName("README.jp.md", isDef, loc, ext));
        assert(!parseReadmeName("README.kr.md", isDef, loc, ext));
        assert(!parseReadmeName("OTHER.en.md", isDef, loc, ext));
    }

    unittest
    {
        assert(detectDeclaredLocale("<!-- readme-locale: zh-CN -->\n# Argus\n", "md") == "zh-CN");
        assert(detectDeclaredLocale(":lang: ja\n= Title\n", "adoc") == "ja");
        assert(detectDeclaredLocale("// readme-locale: fr\n= Title\n", "adoc") == "fr");
        assert(detectDeclaredLocale("# No locale header\n", "md") == "");
    }

    unittest
    {
        const argus = "# Argus\n<!-- languages:start · node scripts/lang-bar.mjs -->\n<p><a href=\"README.en.md\">English</a></p>\n<!-- languages:end -->\n\nBody text\n";
        const stripped = stripManualLangBar(argus);
        assert(stripped.indexOf("languages:start") < 0);
        assert(stripped.indexOf("Body text") >= 0);

        const stdBar = "# App\n<!-- readme-i18n:start -->\nlinks\n<!-- readme-i18n:end -->\nHello\n";
        assert(stripManualLangBar(stdBar).indexOf("readme-i18n:start") < 0);
        assert(stripManualLangBar(stdBar).indexOf("Hello") >= 0);
    }

    unittest
    {
        const dir = buildPath(tempDir(), "readme-i18n-test-" ~ randomUUID().toString());
        scope (exit)
            rmdirRecurse(dir);
        mkdirRecurse(buildPath(dir, "readme"));
        write(buildPath(dir, "README.md"), "<!-- readme-locale: zh-CN -->\n# Argus\n");
        write(buildPath(dir, "README.old.md"), "ignored\n");
        write(buildPath(dir, "README.dev.md"), "ignored\n");
        write(buildPath(dir, "README.en.adoc"), "= English root adoc\n"); // root overrides readme/
        write(buildPath(dir, "readme", "README.en.md"), "# English subdir md\n");
        write(buildPath(dir, "readme", "README.ja.md"), "# 日本語\n");
        write(buildPath(dir, "readme", "README.ja.txt"), "Japanese txt\n"); // md beats txt
        write(buildPath(dir, "readme", "README.pt-BR.md"), "# Português\n");
        write(buildPath(dir, "readme", "README.zh-TW.md"), "# 繁體中文\n");
        write(buildPath(dir, "readme", "README.ar.md"), "# العربية\n");

        auto set = discoverReadmes(dir);
        assert(!set.empty && set.hasTranslations);
        // default + ar, en, ja, pt-BR, zh-TW = 6
        assert(set.variants.length == 6);
        assert(set.variants[0].isDefault && set.variants[0].declaredLocale == "zh-CN");
        assert(set.variants[0].displayName == "简体中文 (Default)");

        // Root overrides readme/ for `en`, even though readme/ had `.md` and root had `.adoc`.
        const enIdx = resolveReadmeIndex(set, ["en-US"]);
        assert(set.variants[enIdx].relPath == "README.en.adoc");

        // Format priority: md beats txt for `ja`.
        const jaIdx = resolveReadmeIndex(set, ["ja-JP"]);
        assert(set.variants[jaIdx].relPath == "readme/README.ja.md");

        // Chinese script/region equivalence.
        assert(set.variants[resolveReadmeIndex(set, ["zh-Hans-SG"])].isDefault);
        assert(set.variants[resolveReadmeIndex(set, ["zh-HK"])].locale == "zh-TW");

        // Primary-language sibling.
        assert(set.variants[resolveReadmeIndex(set, ["pt"])].locale == "pt-BR");

        // RTL flag.
        assert(set.variants[resolveReadmeIndex(set, ["ar"])].isRtl);

        // Explicit default bypasses preference.
        assert(set.variants[resolveReadmeIndex(set, ["default"])].isDefault);

        // Unknown locale falls back to root default.
        assert(set.variants[resolveReadmeIndex(set, ["de-AT"])].isDefault);
    }

    unittest
    {
        const md = "# Title\n\nHello **world** with [link](https://example.com).\n\n- item one\n\n```d\nwriteln(1);\n```\n";
        auto blocks = parseReadmeBlocks(md, "md");
        assert(blocks.length == 4);
        assert(blocks[0].kind == ReadmeBlockKind.heading1 && blocks[0].text == "Title");
        assert(blocks[1].kind == ReadmeBlockKind.paragraph && blocks[1].text == "Hello world with link.");
        assert(blocks[2].kind == ReadmeBlockKind.listItem && blocks[2].text == "item one");
        assert(blocks[3].kind == ReadmeBlockKind.codeBlock && blocks[3].text == "writeln(1);");
    }
}
