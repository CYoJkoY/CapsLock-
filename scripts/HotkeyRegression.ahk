#Requires AutoHotkey v2.0
#SingleInstance Off

; ---------------------------------------------------------------------------
; Headless regression checks for CapsLock Extended.
;
; Run with (AutoHotkey is a GUI program: a plain console launch neither waits
; for it, shows its output nor reports its exit code, so use the wrapper):
;     .\scripts\ci\Invoke-Ahk.ps1 .\scripts\HotkeyRegression.ahk
;
; The script exits with 0 when every check passes and with 1 when at least one
; fails, so it works as a CI gate. It never opens a window, never registers a
; hotkey and never loads CapsLock-.ahk: every check reads and cross-references
; the sources, apart from the quick phrase ranking probe, which calls the
; module's ordering helpers with fixed data.
;
; Checks
;   1. every #Include target resolves to an existing file
;   2. every FileInstall source exists
;   3. lang.csv is well formed: uniform column count, unique non-empty keys
;   4. every literal Lang("KEY") used in the sources exists in lang.csv
;   5. every documented shortcut in Hotkeys\HotkeyReference.ahk has a matching
;      binding in Hotkeys\HotkeyBindings.ahk
;   6. every setting ConfigManager loads is also saved, and vice versa
;   7. every source file under the project folders is #Included somewhere
;   8. mouse control entry timing, speed clamping, and horizontal scrolling
;   9. cloud sync provider fields, credential dialog, and a temp-config round trip
;
; Deliberately not covered
;   * language keys that are composed at run time, for example
;     Lang("MENU_WS_DENSITY_" . StrUpper(mode), mode). They cannot be resolved
;     without executing the code, so they are skipped rather than guessed.
; ---------------------------------------------------------------------------

global gChecks := 0
global gFailures := []

; The application's own source folders. Only these (plus CapsLock-.ahk) are
; scanned: the repository root can also hold test scripts and the AutoHotkey
; runtime unpacked by CI, which are not application modules.
global gSourceFolders := ["Config", "Core", "Hotkeys", "History", "Tray", "UI", "Utils"]

; The ordering module is intentionally free of GUI and Store dependencies, so
; the ranking probe below can include it directly and execute the same helpers
; the application uses.
#Include "..\UI\QuickPhraseOrder.ahk"
#Include "..\Config\Globals.ahk"
#Include "..\Core\ImageTools.ahk"
#Include "..\Core\AppVersion.ahk"
#Include "..\Utils\Json.ahk"
#Include "..\Utils\Hash.ahk"
#Include "..\Utils\Random.ahk"

; MouseControl.ahk is included stand-alone so its pure vector helper can be
; exercised. These minimal stubs stand in for the application modules it
; touches so the include stays loadable outside the full application.
class ApplicationProfiles {
    static IsHotkeysEnabledForActiveWindow() {
        return true
    }

    ; ConfigManager normalizes these two fields while loading and serializes
    ; the group map while saving. The round-trip probe below asserts Cloud Sync
    ; and mouse settings, so empty profile results keep it independent of the
    ; real application rules.
    static NormalizeDisabledExecutables(value) {
        return []
    }

    static NormalizeDisabledGroups(value) {
        return Map()
    }

    static SerializeDisabledGroups(value) {
        return ""
    }
}

class ShiftLayerToast {
    static ShowStatic(*) {
        return true
    }

    static Hide() {
    }
}

DeactivateShiftLayer(*) {
}

class HotkeyRegistry {
    static Serialize() {
        return ""
    }

    static Deserialize(*) {
        return Map()
    }
}

#Include "..\Core\MouseControl.ahk"

; MethodsUtils and the Cloud Sync providers are included for their real
; implementation, but their collaborators live in the full application. These
; empty stand-ins keep the include graph resolvable and the warnings focused on
; code this script actually runs; none of these stubs is called.
class OSD {
}

class ClipboardHelper {
}

class CleanupManager {
}

class HistoryManager {
}

class CloudSyncCoordinator {
}

class CloudSyncCredentials {
    static Get(provider, key, default := "") {
        return "test-token"
    }
}

; CloudSyncSerializer.ExportQuickPhrases() reaches into the phrase store. The
; stub keeps that include resolvable without pulling in the real store.
class QuickPhraseStore {
    static GetAll() {
        return []
    }

    static Load() {
    }
}

; CloudSyncStorage persists the baseline and stages packages. These stand-ins
; cover the application collaborators it touches; none of them does real work.
class CloudSyncState {
    static Get(*) {
        return ""
    }

    static Set(*) {
        return true
    }
}

class Language {
    static Load() {
    }
}

class FileHelper {
    static BuildIgnoreRegexes() {
    }
}

class HttpClient {
    static Request(method, url, headers, body, timeout) {
        global gCloudSyncTestRequestUrl, gCloudSyncTestRequests, gCloudSyncTestStatuses
        global gCloudSyncTestBodies
        gCloudSyncTestRequestUrl := url
        gCloudSyncTestRequests.Push({ method: method, url: url, body: body })
        status := gCloudSyncTestStatuses.Length > 0
            ? gCloudSyncTestStatuses.RemoveAt(1)
            : 200
        responseBody := gCloudSyncTestBodies.Length > 0
            ? gCloudSyncTestBodies.RemoveAt(1)
            : ""
        return { status: status, body: responseBody, headers: "" }
    }

    static IsSuccess(response) {
        return response.status >= 200 && response.status < 300
    }
}

global gCloudSyncTestRequestUrl := ""
global gCloudSyncTestRequests := []
global gCloudSyncTestStatuses := []
global gCloudSyncTestBodies := []

class GoogleOAuth {
}

PasteClipboardPayload(*) {
}

Lang(key, default := "", params*) {
    return default != "" ? default : key
}

UriEncode(text) {
    return String(text)
}

UriEncodePath(text) {
    return String(text)
}

Base64DecodeText(*) {
}

Base64EncodeText(*) {
}

#Include "..\Utils\MethodsUtils.ahk"
#Include "..\Config\ConfigManager.ahk"
#Include "..\Core\CloudSyncProvider.ahk"
#Include "..\Core\CloudSyncSerializer.ahk"
#Include "..\Core\CloudSyncIdentity.ahk"
#Include "..\Core\CloudSyncModel.ahk"
#Include "..\Core\CloudSyncStorage.ahk"
#Include "..\Core\Providers\GitHubGistProvider.ahk"
#Include "..\Core\Providers\GitHubRepositoryProvider.ahk"
#Include "..\Core\Providers\GoogleDriveProvider.ahk"
#Include "..\Core\Providers\WebDavProvider.ahk"

; ---------------------------------------------------------------------------
; Framework
; ---------------------------------------------------------------------------

Check(condition, name, detail := "") {
    global gChecks, gFailures
    gChecks++

    if !condition {
        gFailures.Push({ name: name, detail: detail })
        Say("FAIL  " name . (detail != "" ? "  --  " detail : ""))
    }
}

Say(text) {
    try
        FileAppend(text . "`n", "*", "UTF-8-RAW")
    catch {
        ; stdout is unavailable when the script is launched through /Validate
    }
}

RepoRoot() {
    ; A_ScriptDir is <repo>\scripts when this file runs from the checkout.
    dir := RTrim(A_ScriptDir, "\")
    cut := InStr(dir, "\", , -1)
    return cut ? SubStr(dir, 1, cut - 1) : dir
}

ReadText(path) {
    try
        return FileRead(path, "UTF-8")
    catch
        return ""
}

; Returns an array of { pos, len, groups } for every match in "haystack".
; Callers read groups[1], so every needle needs at least one capture group.
AllMatches(haystack, needle) {
    result := []
    position := 1

    loop {
        found := RegExMatch(haystack, needle, &m, position)
        if !found
            break

        groups := []
        loop m.Count
            groups.Push(m[A_Index])

        result.Push({ pos: m.Pos, len: m.Len, groups: groups })
        ; Always advance: an empty match must not be found again at the same spot.
        position := m.Pos + Max(m.Len, 1)
    }

    return result
}

; Split a logical line on top-level commas, ignoring commas inside quotes and
; inside nested parentheses. Used both for CSV rows and for call arguments.
SplitArguments(text) {
    parts := []
    current := ""
    inQuotes := false
    depth := 0

    for index, ch in StrSplit(text) {
        if ch == '"'
            inQuotes := !inQuotes

        if !inQuotes {
            if ch == "("
                depth++
            else if ch == ")"
                depth--
            else if (ch == "," && depth == 0) {
                parts.Push(Trim(current))
                current := ""
                continue
            }
        }

        current .= ch
    }

    parts.Push(Trim(current))
    return parts
}

Unquote(text) {
    text := Trim(text)
    if (StrLen(text) >= 2 && SubStr(text, 1, 1) == '"' && SubStr(text, -1) == '"')
        text := SubStr(text, 2, StrLen(text) - 2)
    return text
}

JoinList(items) {
    text := ""
    for index, item in items
        text .= (index > 1 ? ", " : "") . item
    return text
}

; Renders the ids of a quick phrase result list for a check diagnostic.
DescribeQuickPhraseIds(phrases) {
    ids := ""
    for phrase in phrases
        ids .= (ids == "" ? "" : ",") . phrase.id
    return "[" . ids . "]"
}

; ---------------------------------------------------------------------------
; 1 + 2: #Include and FileInstall targets
; ---------------------------------------------------------------------------

CheckIncludes(root, files) {
    for path in files {
        relative := StrReplace(path, root "\", "")
        SplitPath(path, , &directory)

        ; Relative #Include paths resolve against the including file's folder.
        for match in AllMatches(ReadText(path), "m)^[ \t]*#Include[ \t]+`"([^`"]+)`"[ \t]*$") {
            target := match.groups[1]
            Check(FileExist(directory "\" target),
            "include resolves: " target,
            "referenced from " relative)
        }
    }
}

CheckFileInstalls(root, files) {
    for path in files {
        relative := StrReplace(path, root "\", "")

        for match in AllMatches(ReadText(path), "FileInstall\([ \t]*`"([^`"]+)`"") {
            target := match.groups[1]
            Check(FileExist(root "\" target),
            "FileInstall source exists: " target,
            "referenced from " relative)
        }
    }
}

; ---------------------------------------------------------------------------
; 3: lang.csv structure
; ---------------------------------------------------------------------------

LoadLanguageKeys(root) {
    csvPath := root "\lang.csv"

    if !FileExist(csvPath) {
        Check(false, "lang.csv exists", csvPath)
        return Map()
    }

    Check(true, "lang.csv exists")

    raw := ReadText(csvPath)
    if (SubStr(raw, 1, 1) == Chr(0xFEFF))
        raw := SubStr(raw, 2)

    lines := StrSplit(raw, "`n", "`r")
    expectedColumns := 0
    keys := Map()
    duplicates := []
    rowNumber := 0

    for index, line in lines {
        if (Trim(line) == "")
            continue

        rowNumber++
        columns := SplitArguments(line)

        if (rowNumber == 1) {
            expectedColumns := columns.Length
            Check(expectedColumns > 1, "lang.csv header declares language columns", line)
            Check(Trim(columns[1]) == "key", "lang.csv first column is 'key'", line)
            continue
        }

        if (columns.Length != expectedColumns) {
            Check(false,
                "lang.csv row has " expectedColumns " columns",
                "line " index " has " columns.Length " -- " SubStr(line, 1, 60))
            continue
        }

        key := Trim(columns[1])

        if key == "MSG_SPOTLIGHT_ACTIVATION_HOLD" || key == "MSG_SPOTLIGHT_ACTIVATION_TOGGLE" {
            loop columns.Length - 1
                Check(InStr(columns[A_Index + 1], "{1}"),
                    "spotlight activation hint uses the current binding", "column " (A_Index + 1) ": " key)
        }

        if (key == "") {
            Check(false, "lang.csv row has an empty key", "line " index)
            continue
        }

        if keys.Has(key) {
            duplicates.Push(key)
            continue
        }

        keys[key] := true
    }

    Check(rowNumber > 1, "lang.csv contains data rows", "rows: " (rowNumber - 1))
    Check(duplicates.Length == 0,
        "lang.csv has no duplicate keys",
        duplicates.Length ? "duplicates: " JoinList(duplicates) : "")

    return keys
}

; ---------------------------------------------------------------------------
; 4: Lang() keys
; ---------------------------------------------------------------------------

CheckLanguageKeys(root, files, languageKeys) {
    if (languageKeys.Count == 0)
        return

    missing := Map()
    padding := Map()

    for path in files {
        source := ReadText(path)
        relative := StrReplace(path, root "\", "")

        ; A key with leading or trailing whitespace never resolves, so Lang()
        ; falls back and the user sees the raw key.
        for match in AllMatches(source, "Lang\([ \t]*`"([ \t]+[A-Z0-9_]*[A-Z][A-Z0-9_]*[ \t]*|[A-Z0-9_]*[A-Z][A-Z0-9_]*[ \t]+)`"")
            padding["'" match.groups[1] "'"] := relative

        for match in AllMatches(source, "Lang\([ \t]*`"([A-Z][A-Z0-9_]*)`"[ \t]*([,)])") {
            key := match.groups[1]
            if !languageKeys.Has(key)
                missing[key] := relative
        }
    }

    missingList := []
    for key, relative in missing
        missingList.Push(key)

    Check(missingList.Length == 0,
        "every Lang() key exists in lang.csv",
        missingList.Length ? "missing: " JoinList(missingList) : "")

    paddingList := []
    for key, relative in padding
        paddingList.Push(key . " (" relative ")")

    Check(paddingList.Length == 0,
        "Lang() keys carry no stray whitespace",
        paddingList.Length ? "padded: " JoinList(paddingList) : "")
}

; ---------------------------------------------------------------------------
; 5: documented shortcuts vs. real bindings
; ---------------------------------------------------------------------------

CheckShortcutBindings(root) {
    bindingsPath := root "\Hotkeys\HotkeyBindings.ahk"
    referencePath := root "\Hotkeys\HotkeyReference.ahk"

    if !FileExist(bindingsPath) {
        Check(false, "Hotkeys\HotkeyBindings.ahk exists")
        return
    }
    if !FileExist(referencePath) {
        Check(false, "Hotkeys\HotkeyReference.ahk exists")
        return
    }

    registry := ReadText(root "\Hotkeys\HotkeyRegistry.ahk")
    reference := ReadText(referencePath)
    Check(InStr(registry, "class HotkeyRegistry") > 0, "hotkey registry exists")
    Check(InStr(registry, "fileDelete") > 0 && InStr(registry, "default: " . Chr(34) . "+d" . Chr(34)) > 0,
        "permanent file deletion is registered as CapsLock+Shift+D")
    Check(InStr(reference, "CHEAT_ACT_DELETE_FILE") > 0, "permanent file deletion is documented")
    Check(InStr(registry, "SetSuffix") > 0 && InStr(registry, "ResetDefaults") > 0,
        "hotkey settings support custom bindings and reset")
}

CheckShortcut(bound, display) {
    text := display
    text := StrReplace(text, "Middle Button", "MButton")
    text := StrReplace(text, "Left Button", "LButton")
    text := StrReplace(text, "Right Button", "RButton")
    text := StrReplace(text, "←", "Left")
    text := StrReplace(text, "→", "Right")
    text := StrReplace(text, "↑", "Up")
    text := StrReplace(text, "↓", "Down")
    text := StrReplace(text, "Num8", "Numpad8")
    text := StrReplace(text, "Num2", "Numpad2")

    matched := false

    for match in AllMatches(text, "([A-Za-z0-9]+)") {
        if bound.Has(NormalizeKeyName(match.groups[1]))
            matched := true
    }

    Check(matched, "documented shortcut is bound: " display)
}

; Strip the modifier prefixes and fold the case: AHK spells the mouse buttons
; MButton / LButton / RButton and key names are case insensitive.
NormalizeKeyName(name) {
    for prefix in ["~", "*", "$", "^", "!", "+", "#"]
        name := StrReplace(name, prefix, "")
    return StrLower(Trim(name))
}

; ---------------------------------------------------------------------------
; 6: ConfigManager read / write symmetry
; ---------------------------------------------------------------------------

CheckConfigRoundTrip(root) {
    path := root "\Config\ConfigManager.ahk"

    if !FileExist(path) {
        Check(false, "Config\ConfigManager.ahk exists")
        return
    }

    source := ReadText(path)
    loadStart := InStr(source, "static Load()")
    saveStart := InStr(source, "static Save(")

    if (!loadStart || !saveStart) {
        Check(false, "ConfigManager defines Load() and Save()")
        return
    }

    loadSection := SubStr(source, loadStart, saveStart - loadStart)
    saveSection := SubStr(source, saveStart)

    read := CollectIniPairs(loadSection, "Read")
    write := CollectIniPairs(saveSection, "Write")

    Check(read.Count > 0, "ConfigManager loads settings", "found " read.Count)
    Check(write.Count > 0, "ConfigManager saves settings", "found " write.Count)

    missing := []
    for pair, _ in read {
        if !write.Has(pair)
            missing.Push(pair)
    }

    Check(missing.Length == 0,
        "every setting that is loaded is also saved",
        missing.Length ? "loaded but never saved: " JoinList(missing) : "")

    extra := []
    for pair, _ in write {
        if !read.Has(pair)
            extra.Push(pair)
    }

    Check(extra.Length == 0,
        "every setting that is saved is also loaded",
        extra.Length ? "saved but never loaded: " JoinList(extra) : "")
}

; Returns a Map of "section|key" -> true for every IniRead / IniWrite call in
; "text". The two functions take their arguments in a different order:
;     IniRead(Filename, Section, Key, Default)
;     IniWrite(Value, Filename, Section, Key)
CollectIniPairs(text, kind) {
    pairs := Map()

    ; Calls can span several lines, so trim and collapse the whitespace that
    ; sits around each argument before comparing the quoted literals.
    for match in AllMatches(text, "(Ini" kind "\s*\()") {
        start := match.pos + match.len
        closing := FindClosingParen(text, start)

        if !closing
            continue

        args := []
        for arg in SplitArguments(SubStr(text, start, closing - start))
            args.Push(RegExReplace(arg, "\s+", " "))

        if (kind == "Read" && args.Length >= 3)
            pairs[Unquote(args[2]) "|" Unquote(args[3])] := true
        else if (kind == "Write" && args.Length >= 4)
            pairs[Unquote(args[3]) "|" Unquote(args[4])] := true
    }

    return pairs
}

; Returns the index just past the ")" that closes the call opened before
; "start", or 0 when the text ends first.
FindClosingParen(text, start) {
    depth := 1
    index := start

    while (index <= StrLen(text)) {
        ch := SubStr(text, index, 1)

        if (ch == "(")
            depth++
        else if (ch == ")") {
            depth--
            if (depth == 0)
                return index
        }

        index++
    }

    return 0
}

; ---------------------------------------------------------------------------
; Focused regressions for the window badge, tray callback, shift-layer toast,
; and theme boundary
; ---------------------------------------------------------------------------

CheckPinIndicatorRegressions(root) {
    pinText := ReadText(root "\UI\PinIndicator.ahk")
    trayText := ReadText(root "\Tray\TrayMenu.ahk")

    Check(
        InStr(trayText, "callback: PinIndicator.MakeUnpinCallback(hwnd)") > 0
            && InStr(pinText, "static MakeUnpinCallback(hwnd)") > 0
            && InStr(pinText, "=> PinIndicator.UnpinFromMenu(hwnd)") > 0,
        "tray unpin callback captures its HWND without relying on event parameters"
    )

    updateStart := InStr(pinText, "static _UpdateBadge(hwnd)")
    minimizedAt := updateStart ? InStr(pinText, "minimized := WinGetMinMax", false, updateStart) : 0
    topmostAt := updateStart ? InStr(pinText, "if !this.IsTopmost(hwnd)", false, updateStart) : 0
    Check(
        updateStart && minimizedAt && topmostAt && minimizedAt < topmostAt,
        "minimized pinned windows remain tracked until restore"
    )
    Check(
        InStr(pinText, "IsWindowVisible") > 0 && InStr(pinText, "NoActivate") > 0,
        "pin badge visibility is reconciled with the native window after restore"
    )
    Check(
        InStr(pinText, "static UpdateInterval := 16") > 0
            && InStr(pinText, "state.wasMinimized := true") > 0
            && InStr(pinText, "static _EnsureBadgeWindow(hwnd, forceRecreate := false)") > 0
            && InStr(pinText, "_EnsureBadgeWindow(hwnd, state.wasMinimized)") > 0
            && InStr(pinText, "+Owner") == 0,
        "pin badge follows rapid movement and cannot be hidden with its owner during restore"
    )

    ; The badge is shortcut feedback, not a mirror of WS_EX_TOPMOST. Only the
    ; CapsLock + T entry point may claim a window, and no discovery path may
    ; adopt a window that is topmost for some other reason.
    Check(
        InStr(pinText, "static OwnedWindows         := Map()") > 0
            && InStr(pinText, "if !this.OwnedWindows.Has(hwnd)") > 0
            && InStr(pinText, "&& this.OwnedWindows.Has(hwnd)") > 0
            && InStr(pinText, "ScanTopmostWindows") == 0,
        "pin badge is limited to windows pinned with CapsLock + T"
    )

    ; Disabling the indicator must keep the owned set so re-enabling it
    ; restores only shortcut-pinned windows, and theme rebuilds must do the same.
    Check(
        InStr(pinText, "static Clear(keepOwnership := false)") > 0
            && InStr(pinText, "this.Clear(true)") > 0
            && InStr(pinText, "this.ReconcileOwnedWindows()") > 0,
        "owned windows survive a disable or theme rebuild and are re-tracked from the owned set"
    )
}

CheckShiftLayerToastRegressions(root) {
    actionText := ReadText(root "\Hotkeys\HotkeyActions.ahk")
    osdText := ReadText(root "\UI\OSD.ahk")
    fileDeleterText := ReadText(root "\Core\FileDeleter.ahk")
    registryText := ReadText(root "\Hotkeys\HotkeyRegistry.ahk")
    bindingsText := ReadText(root "\Hotkeys\HotkeyBindings.ahk")

    Check(
        InStr(actionText, "ShiftLayerToast.Show(duration") > 0
            && InStr(actionText, "ShiftLayerToast.Hide()") > 0
            && InStr(osdText, "class ShiftLayerToast") > 0
            && InStr(osdText, "remainingWidth := Max(1, Round(this.Width * remaining / this.Duration))") > 0,
        "Shift-layer activation shows a timed top-edge progress bar"
    )

    ; The progress bar is only a hint: the Shift shortcuts are real chords that
    ; fire on their own, so CapsLock + Shift + D / W / S work without first
    ; arming a timed layer.
    Check(
        InStr(bindingsText, "~Shift:: ActivateShiftLayer()") > 0,
        "CapsLock + Shift still raises the progress bar"
    )
    Check(
        InStr(registryText, "default: " . Chr(34) . "+w" . Chr(34)) > 0
            && InStr(registryText, "default: " . Chr(34) . "+s" . Chr(34)) > 0
            && InStr(registryText, "default: " . Chr(34) . "+d" . Chr(34)) > 0
            && InStr(registryText, "wildcard: true") == 0
            && InStr(registryText, "WindowWildcard") == 0
            && InStr(registryText, "ToggleMaximizeActive()") > 0
            && InStr(registryText, "MinimizeActive()") > 0,
        "Shift shortcuts are genuine chords, not a sequential wildcard layer"
    )
    Check(
        InStr(fileDeleterText, "IsInteger(focused)") > 0
            && InStr(fileDeleterText, "_IsTextInputClassValue") > 0
            && InStr(fileDeleterText, "InStr(focused, " . Chr(34) . "DirectUIHWND" . Chr(34) . ")") == 0,
        "Explorer delete resolves the focused control instead of comparing an HWND to a class name"
    )
    Check(
        InStr(fileDeleterText, "ExplorerTextInputClasses") > 0
            && InStr(fileDeleterText, "InputSiteWindowClass") > 0,
        "Explorer address bar, search box and rename editor count as text inputs"
    )
}

CheckThemeTokenArchitecture(root) {
    themeText := ReadText(root "\UI\Theme.ahk")
    helperText := ReadText(root "\UI\ThemeHelper.ahk")
    settingsText := ReadText(root "\UI\SettingsGui.ahk")
    stateText := ReadText(root "\Config\Globals.ahk")
    fileDeleterText := ReadText(root "\Core\FileDeleter.ahk")

    Check(
        InStr(themeText, "static Palettes := Map(") > 0
            && InStr(themeText, "PrimaryContainer") > 0
            && InStr(themeText, "TextSecondary") > 0,
        "theme exposes shared semantic surface and text roles"
    )
    Check(
        InStr(settingsText, "ThemeHelper.AddSurfaceCard") > 0
            && InStr(settingsText, "nav-active") > 0
            && InStr(helperText, "CreateRoundRectRgn") > 0,
        "settings pages use shared rounded surfaces and navigation components"
    )
    Check(
        InStr(stateText, "THEME_") == 0,
        "presentation tokens stay out of persisted application state"
    )
    Check(
        InStr(helperText, "static RefreshThemeResources()") > 0
            && InStr(helperText, "for hwnd, data in this._btnData.Clone()") > 0
            && InStr(helperText, "data.parentBgRef := this.RgbToColorRef(data.parentBg)") > 0,
        "theme refresh rebuilds live button draw metadata before redraws"
    )
    Check(
        InStr(helperText, "_InstallHeaderTextColor(ctrl, headerHwnd)") > 0
            && InStr(helperText, "_ThemeHelper_DrawListViewHeader") > 0
            && InStr(helperText, "ThemeHelper.RgbToColorRef(Theme.Text)") > 0,
        "dark ListView headers opt into custom draw with the palette text colour"
    )
    Check(
        InStr(helperText, "if headerHwnd && this.IsDark()") > 0
            && InStr(helperText, "this._InstallHeaderTextColor(ctrl, headerHwnd)") > 0
            && InStr(
                helperText,
                "CallbackCreate(_ThemeHelper_DrawListViewHeader, " . Chr(34) . "Fast" . Chr(34)
                    . ", 6)"
            ) > 0,
        "header colouring is installed only for dark lists with a header control"
    )
    Check(
        InStr(helperText, "try state := ThemeHelper._headerSubclasses[hwnd]") > 0
            && InStr(helperText, "if IsObject(state)") > 0
            && InStr(helperText, "callback := data") > 0
            && InStr(helperText, Chr(34) "uptr" Chr(34) ", callback") > 0,
        "ListView header callbacks tolerate missing subclass state"
    )
    Check(
        InStr(fileDeleterText, "ListBox") > 0
            && InStr(fileDeleterText, "Theme.Text") > 0
            && InStr(fileDeleterText, "Theme.Control") > 0
            && InStr(fileDeleterText, "ThemeHelper.ThemeClass") > 0,
        "file-delete confirmation list uses active theme colours"
    )
}

CheckCloudSyncRegressions(root) {
    guiText := ReadText(root "\UI\CloudSyncGui.ahk")
    Check(
        InStr(guiText, "enabled.Value := AppState.CloudSyncEnabled ? 1 : 0") > 0
            && InStr(guiText, "autoSync.Value := AppState.CloudSyncAutoEnabled ? 1 : 0") > 0,
        "cloud sync dialog restores saved checkbox states"
    )
    Check(
        InStr(guiText, "gistTokenValue := Trim(gistToken.Text)") > 0
            && InStr(guiText, "CloudSyncCredentials.Set(" . Chr(34) . "gist" . Chr(34)) > 0,
        "cloud sync dialog trims the gist token before saving"
    )
    Check(
        InStr(guiText, "gistTarget.Text := AppState.CloudSyncTarget") > 0
            && InStr(guiText, "if (provider.Text == " . Chr(34) . "GitHub Gist" . Chr(34) . ")") > 0,
        "cloud sync dialog refreshes the gist target after synchronization"
    )
    Check(
        InStr(guiText, "errorText .= " . Chr(34) . " " . Chr(34) . " AppState.CloudSyncLastError") > 0,
        "cloud sync connection failures include the provider error"
    )

    ; An empty credential field preserves the stored secret, so the dialog has
    ; to say so, show a mask cue inside the empty password box, and reload the
    ; WebDAV username it can display. The labels and cues are refreshed after
    ; both loading and saving.
    Check(
        InStr(guiText, "webdavUser.Text := CloudSyncCredentials.Get(" . Chr(34) . "webdav" . Chr(34) . ", " . Chr(34) . "username" . Chr(34) . ", " . Chr(34) . Chr(34) . ")") > 0
            && InStr(guiText, "GUI_CLOUD_SYNC_CREDENTIAL_SAVED") > 0
            && InStr(guiText, "GUI_CLOUD_SYNC_CREDENTIAL_HINT") > 0
            && InStr(guiText, "CredentialMask := " . Chr(34) . "********" . Chr(34)) > 0,
        "cloud sync dialog restores the WebDAV username and marks saved secrets"
    )
    Check(
        InStr(guiText, "SetCredentialCue(gistToken, " . Chr(34) . "gist" . Chr(34) . ", " . Chr(34) . "token" . Chr(34) . ")") > 0
            && InStr(guiText, "0x1501") > 0,
        "saved credentials show a mask cue inside the password field"
    )
    loadSection := SectionBetween(guiText, "LoadFields() {", "SaveSettings(*) {")
    saveSection := SectionBetween(guiText, "SaveSettings(*) {", "Connect(*) {")
    Check(
        InStr(loadSection, "RefreshCredentialLabels()") > 0
            && InStr(saveSection, "RefreshCredentialLabels()") > 0,
        "credential labels refresh after loading and saving"
    )

    syncSection := SectionBetween(guiText, "Sync(*) {", "Reset(*) {")
    Check(
        InStr(syncSection, "AppState.CloudSyncLastError") > 0,
        "cloud sync failures include the provider error"
    )
    Check(
        InStr(guiText, "if SaveSettings()") > 0
            && InStr(guiText, "MSG_CLOUD_SYNC_SETTINGS_SAVED") > 0
            && InStr(guiText, "[credentialHint]") > 0,
        "the save button reports success only when saving succeeds"
    )

    saveCall := InStr(saveSection, "ConfigManager.Save(false)")
    tryCall := InStr(saveSection, "try {")
    catchCall := InStr(saveSection, "} catch as err {")
    Check(
        tryCall > 0 && saveCall > tryCall && catchCall > saveCall
            && InStr(saveSection, "MSG_CLOUD_SYNC_SAVE_FAILED") > catchCall
            && InStr(saveSection, "return false", false, catchCall) > catchCall,
        "configuration save failures return false after showing a localized error"
    )

    coordinatorText := ReadText(root "\Core\CloudSyncCoordinator.ahk")
    Check(
        RegExMatch(coordinatorText,
            "s)static Connect\(\*\).*?static ResetProvider",
            &connectMatch) > 0
            && InStr(connectMatch[0], "if !AppState.CloudSyncEnabled") == 0
            && InStr(
                connectMatch[0],
                "this._SetState(AppState.CloudSyncEnabled ? " . Chr(34) . "connected" . Chr(34)
                    . " : " . Chr(34) . "disabled" . Chr(34) . ")"
            ) > 0,
        "cloud sync connection validation does not require the enable switch"
    )

    providerText := ReadText(root "\Core\Providers\GitHubGistProvider.ahk")
    Check(
        InStr(providerText, "token := Trim(CloudSyncCredentials.Get(" . Chr(34) . "gist" . Chr(34)) > 0
            && InStr(providerText, "headers[" . Chr(34) . "Content-Type" . Chr(34) . "] := " . Chr(34) . "application/json" . Chr(34)) > 0
            && InStr(providerText, "GitHubGistProvider.ApiBase " . Chr(34) . "/gists?per_page=1" . Chr(34)) > 0,
        "gist provider trims tokens, sends JSON, and validates gist permissions"
    )

    gistDownload := SectionBetween(providerText, "    Download() {", "    Upload(")
    Check(
        InStr(gistDownload, "rawResponse.body") > 0
            && InStr(gistDownload, "currentRevision != providerRevision") > InStr(gistDownload, "rawResponse.body")
            && InStr(gistDownload, "GitHub Gist changed while it was being downloaded") > 0,
        "truncated Gist downloads verify the ETag again after fetching raw content"
    )

    driveText := ReadText(root "\Core\Providers\GoogleDriveProvider.ahk")
    driveDownload := SectionBetween(driveText, "    Download() {", "    Upload(")
    Check(
        InStr(driveDownload, "metadataBeforeDownload := this._GetMetadata(fileId, true)") > 0
            && InStr(driveDownload, "metadataAfterDownload := this._GetMetadata(fileId, true)") > InStr(driveDownload, "?alt=media")
            && InStr(driveDownload, "metadataBeforeDownload[" . Chr(34) . "version" . Chr(34) . "] != metadataAfterDownload[") > 0,
        "Google Drive downloads verify that the file version stayed stable around the media request"
    )

    oneDriveText := ReadText(root "\Core\Providers\OneDriveProvider.ahk")
    oneDriveDownload := SectionBetween(oneDriveText, "    Download() {", "    Upload(")
    Check(
        InStr(oneDriveDownload, "etag := metadata.Get(" . Chr(34) . "eTag" . Chr(34)) > 0
            && InStr(oneDriveDownload, "metadataAfterDownloadResponse := this._GetMetadata(path)") > InStr(oneDriveDownload, "downloadResponse := HttpClient.Request(")
            && InStr(oneDriveDownload, "currentEtag != etag") > 0,
        "OneDrive downloads verify the file ETag again after retrieving its content"
    )
}

; Returns the text from "startNeedle" up to "endNeedle", or "" when either
; anchor is missing. Used to assert that a call sits in a specific section.
SectionBetween(text, startNeedle, endNeedle) {
    start := InStr(text, startNeedle)
    end := InStr(text, endNeedle)
    if (!start || !end || end <= start)
        return ""
    return SubStr(text, start, end - start)
}

; Provider fields used to be class variables, which AHK v2 does not expose
; through an instance. Instantiating each provider catches that regression
; without any network access.
CheckCloudSyncProviderInstances() {
    global gCloudSyncTestRequestUrl

    gist := GitHubGistProvider()
    repo := GitHubRepositoryProvider()
    drive := GoogleDriveProvider()

    Check(
        gist.Name == "gist"
            && GitHubGistProvider.ApiBase == "https://api.github.com"
            && gist.FileName == "capslock-sync.json"
            && gist.HasProp("FileName"),
        "GitHub Gist provider exposes its static endpoint and instance file name"
    )
    gCloudSyncTestRequestUrl := ""
    Check(
        gist.Connect()
            && gCloudSyncTestRequestUrl == "https://api.github.com/user",
        "GitHub Gist Connect reads the class-qualified ApiBase and builds the authentication request"
    )
    Check(
        repo.Name == "github"
            && repo.ApiBase == "https://api.github.com"
            && repo.FileName == "capslock-sync.json",
        "GitHub repository provider exposes its endpoint and file name on the instance"
    )
    Check(
        drive.Name == "google-drive"
            && drive.FileName == "capslock-sync.json",
        "Google Drive provider exposes its file name on the instance"
    )
}

CheckCloudSyncOAuthTokenValidity() {
    validExpiry := DateAdd(A_NowUTC, 3600, "Seconds")
    nearExpiry := DateAdd(A_NowUTC, 30, "Seconds")
    expired := DateAdd(A_NowUTC, -60, "Seconds")

    Check(
        CloudSyncProvider.IsAccessTokenValid("access-token", validExpiry),
        "OAuth tokens with more than 60 seconds remaining are reused"
    )
    Check(
        !CloudSyncProvider.IsAccessTokenValid("access-token", nearExpiry),
        "OAuth tokens within the 60-second refresh window are refreshed"
    )
    Check(
        !CloudSyncProvider.IsAccessTokenValid("access-token", expired),
        "expired OAuth tokens are refreshed"
    )
    Check(
        !CloudSyncProvider.IsAccessTokenValid("", validExpiry),
        "OAuth tokens without an access token are invalid"
    )
}

CheckCloudSyncTargetPersistence() {
    originalConfig := AppState.ConfigFile
    originalTarget := AppState.CloudSyncTarget
    tempConfig := A_Temp "\capslock-cloud-sync-" A_TickCount ".ini"

    try {
        AppState.ConfigFile := tempConfig
        AppState.CloudSyncTarget := ""
        provider := CloudSyncProvider()
        provider.PersistTarget("persisted-target")

        Check(
            AppState.CloudSyncTarget == "persisted-target"
                && IniRead(tempConfig, "CloudSync", "target", "") == "persisted-target",
            "cloud sync target persistence updates runtime and configuration state"
        )

        AppState.ConfigFile := A_Temp
        AppState.CloudSyncTarget := ""
        persistenceFailed := false
        try provider.PersistTarget("unpersistable-target")
        catch as err
            persistenceFailed := InStr(err.Message, "Could not persist the cloud sync target") > 0

        Check(
            persistenceFailed && AppState.CloudSyncTarget == "unpersistable-target",
            "cloud sync target persistence failures are surfaced while retaining the live target"
        )
    } finally {
        AppState.ConfigFile := originalConfig
        AppState.CloudSyncTarget := originalTarget
        try FileDelete(tempConfig)
    }
}

CheckWebDavParentCollections() {
    global gCloudSyncTestRequests, gCloudSyncTestStatuses
    provider := WebDavProvider()
    originalUrl := AppState.CloudSyncWebDavUrl
    originalPath := AppState.CloudSyncWebDavPath

    try {
        AppState.CloudSyncWebDavUrl := "https://dav.example.test/remote.php/dav/files/user"
        AppState.CloudSyncWebDavPath := "folder/sub/file.json"
        gCloudSyncTestRequests := []
        gCloudSyncTestStatuses := [201, 405]
        provider._EnsureParentCollection()

        Check(
            gCloudSyncTestRequests.Length == 2
                && gCloudSyncTestRequests[1].method == "MKCOL"
                && gCloudSyncTestRequests[1].url == "https://dav.example.test/remote.php/dav/files/user/folder"
                && gCloudSyncTestRequests[2].url == "https://dav.example.test/remote.php/dav/files/user/folder/sub",
            "WebDAV creates nested parent collections in order and accepts existing collections"
        )

        gCloudSyncTestRequests := []
        gCloudSyncTestStatuses := [409]
        failed := false
        try provider._EnsureParentCollection()
        catch as err
            failed := InStr(err.Message, "HTTP 409") > 0

        Check(
            failed && gCloudSyncTestRequests.Length == 1,
            "WebDAV surfaces a failed parent collection creation instead of attempting a doomed PUT"
        )
    } finally {
        AppState.CloudSyncWebDavUrl := originalUrl
        AppState.CloudSyncWebDavPath := originalPath
        gCloudSyncTestStatuses := []
    }
}

; Saves and reloads one unique INI under A_Temp so the real Config.ini and the
; encrypted credential store stay untouched.
CheckConfigCloudSyncRoundTrip() {
    previousConfigFile := AppState.ConfigFile
    fields := Map(
        "CloudSyncGitHubOwner", "owner-196",
        "CloudSyncGitHubRepository", "repository-196",
        "CloudSyncGitHubBranch", "branch-196",
        "CloudSyncGitHubPath", "sync/path-196.json",
        "CloudSyncWebDavUrl", "https://dav.example.test/196",
        "CloudSyncWebDavPath", "dav/path-196.json",
        "CloudSyncGoogleClientId", "google-client-196",
        "CloudSyncOneDriveClientId", "onedrive-client-196",
        "CloudSyncOneDriveTenant", "tenant-196",
        "CloudSyncOneDrivePath", "onedrive/path-196.json"
    )
    previous := Map(
        "CloudSyncTarget", AppState.CloudSyncTarget,
        "CloudSyncProvider", AppState.CloudSyncProvider,
        "MouseControlSpeedPercent", AppState.MouseControlSpeedPercent
    )
    for field in fields {
        previous[field] := AppState.%field%
        Check(
            AppState.HasProp(field),
            "cloud sync state declares " field,
            "missing from Config/Globals.ahk"
        )
    }
    tempPath := A_Temp "\capslock-196-config-" A_TickCount ".ini"

    try {
        if FileExist(tempPath)
            FileDelete(tempPath)

        AppState.ConfigFile := tempPath
        AppState.CloudSyncProvider := "gist"
        AppState.CloudSyncTarget := "gist-round-trip-196"
        for field, value in fields
            AppState.%field% := value
        AppState.MouseControlSpeedPercent := 150
        ConfigManager.Save(false)

        Check(FileExist(tempPath), "temporary config is written", tempPath)

        AppState.CloudSyncTarget := ""
        for field in fields
            AppState.%field% := ""
        AppState.MouseControlSpeedPercent := 20
        ConfigManager.Load()

        IniWrite("broken", tempPath, "General", "maxHistoryItems")
        IniWrite("-1", tempPath, "History", "maxHistory")
        IniWrite("0", tempPath, "Cleanup", "cleanupInterval")
        IniWrite("bad", tempPath, "Cleanup", "deleteDelay")
        IniWrite("9", tempPath, "Cleanup", "deleteMode")
        IniWrite("3", tempPath, "General", "pasteMode")
        ConfigManager.Load()
        Check(AppState.MaxHistoryItems == 500 && AppState.MaxHistory == 10000,
            "invalid history limits fall back without disabling history")
        Check(AppState.CleanupInterval == 30 && AppState.DeleteDelay == 10 && AppState.DeleteMode == 1,
            "invalid cleanup settings use safe defaults")
        Check(AppState.PasteMode == 1, "invalid paste mode uses default")
        IniWrite("0", tempPath, "History", "maxHistory")
        ConfigManager.Load()
        Check(AppState.MaxHistory == 0, "explicitly disabled history remains disabled")
        AppState.MaxHistory := 10000

        Check(
            AppState.CloudSyncTarget == "gist-round-trip-196",
            "cloud sync target survives a save and load round trip",
            "got '" AppState.CloudSyncTarget "'"
        )
        Check(
            AppState.MouseControlSpeedPercent == 150,
            "mouse speed survives a save and load round trip",
            "got " AppState.MouseControlSpeedPercent
        )
        for field, expected in fields {
            actual := AppState.%field%
            Check(
                actual == expected,
                field " survives a save and load round trip",
                "got '" actual "'"
            )
        }
    } finally {
        AppState.ConfigFile := previousConfigFile
        for field, value in previous
            AppState.%field% := value
        if FileExist(tempPath)
            FileDelete(tempPath)
    }
}

; CloudSyncModel builds the upload payload from CloudSyncSerializer.ExportConfig().
; A local variable in that function once shadowed the MouseControl class, so every
; push threw 'This value of type "Map" has no method named
; "NormalizeSpeedPercent"' and cloud sync failed with MSG_CLOUD_SYNC_FAILED.
; ExportConfig only reads AppState, so the real serializer can run here.
CheckCloudSyncExportPayload() {
    previous := Map(
        "MouseControlSpeedPercent", AppState.MouseControlSpeedPercent,
        "WindowHoleAllowedExecutables", AppState.WindowHoleAllowedExecutables,
        "ImageMagickExe", AppState.ImageMagickExe,
        "PandocExe", AppState.PandocExe
    )

    try {
        AppState.MouseControlSpeedPercent := 150
        AppState.WindowHoleAllowedExecutables := ["winword.exe", "excel.exe"]
        AppState.ImageMagickExe := "C:\Tools\magick.exe"
        AppState.PandocExe := "C:\Tools\pandoc.exe"

        config := CloudSyncSerializer.ExportConfig()

        Check(config is Map, "cloud sync export returns a config map")

        mouseSection := config.Has("MouseControl") && (config["MouseControl"] is Map)
            ? config["MouseControl"] : Map()
        Check(
            mouseSection.Has("speedPercent") && mouseSection["speedPercent"] == "150",
            "cloud sync export serializes the mouse control speed",
            "got '" (mouseSection.Has("speedPercent") ? mouseSection["speedPercent"] : "no key") "'"
        )

        windowHole := config.Has("WindowHole") && (config["WindowHole"] is Map)
            ? config["WindowHole"] : Map()
        Check(
            windowHole.Has("diameter") && !windowHole.Has("allowedExecutables"),
            "cloud sync export drops machine-local window hole lists",
            windowHole.Has("allowedExecutables") ? "allowedExecutables leaked" : ""
        )

        imageMagick := config.Has("ImageMagick") && (config["ImageMagick"] is Map)
            ? config["ImageMagick"] : Map()
        Check(
            !imageMagick.Has("Path"),
            "cloud sync export drops the machine-local ImageMagick path",
            imageMagick.Has("Path") ? "Path leaked" : ""
        )

        pandoc := config.Has("Pandoc") && (config["Pandoc"] is Map)
            ? config["Pandoc"] : Map()
        Check(
            !pandoc.Has("Path") && pandoc.Has("OutputFormat"),
            "cloud sync export keeps the portable pandoc settings only",
            pandoc.Has("Path") ? "Path leaked" : ""
        )
    } catch as e {
        Check(false, "cloud sync export payload builds", e.Message)
    } finally {
        for field, value in previous
            AppState.%field% := value
    }
}

; Utils\Json.ahk parses every cloud sync response, every downloaded package and
; the phrase store files. It once never consumed the digits of a positive
; number, so Integer("") threw and any payload holding a number failed to load.
CheckJsonParser() {
    try {
        parsed := Json.Parse(
            '{"int": 1, "negative": -12, "float": 1.5, "exp": 2e3,'
            . ' "nested": {"list": [0, 2, 3.25]}}'
        )
    } catch as e {
        Check(false, "json parser reads a payload with numbers", e.Message)
        return
    }

    Check(parsed is Map, "json parser returns a map for an object")
    Check(
        parsed.Has("int") && parsed["int"] == 1,
        "json parser reads a positive integer",
        "got " (parsed.Has("int") ? parsed["int"] : "nothing")
    )
    Check(
        parsed.Has("negative") && parsed["negative"] == -12,
        "json parser reads a negative integer"
    )
    Check(
        parsed.Has("float") && parsed["float"] == 1.5,
        "json parser reads a decimal"
    )
    Check(
        parsed.Has("exp") && parsed["exp"] == 2000,
        "json parser reads an exponent"
    )
    Check(
        parsed.Has("nested") && parsed["nested"]["list"][2] == 2
            && parsed["nested"]["list"][3] == 3.25,
        "json parser reads numbers inside arrays"
    )

    original := Map(
        "schemaVersion", 1,
        "phrases", [Map("order", 3, "name", "中文")],
        "enabled", false
    )
    restored := Json.Parse(Json.Stringify(original, true))

    Check(
        restored["schemaVersion"] == 1
            && restored["phrases"][1]["order"] == 3
            && restored["phrases"][1]["name"] == "中文"
            && restored["enabled"] == 0,
        "json writer and parser round trip numbers and unicode"
    )

    ; AutoHotkey's false is the number 0, so a wrapped literal is the only way to
    ; reach an API that validates types: GitHub rejects "public": 0.
    Check(
        Json.Stringify(Map("public", Json.Raw("false")), false) == '{"public":false}',
        "json writer emits a wrapped boolean literal"
    )
}

; The Gist API rejected the payload with "Invalid request. Invalid property
; /public: Data type must be one of: boolean, string." Drive the real provider
; against the captured transport and assert the exact bytes it would send.
CheckGitHubGistUploadPayload() {
    global gCloudSyncTestRequests, gCloudSyncTestStatuses, gCloudSyncTestBodies

    provider := GitHubGistProvider()
    originalTarget := AppState.CloudSyncTarget

    try {
        ; Creating a Gist is the branch that carried the bad flag. GitHub answers
        ; with its real validation error, which has to reach the caller.
        AppState.CloudSyncTarget := ""
        gCloudSyncTestRequests := []
        gCloudSyncTestStatuses := [422]
        gCloudSyncTestBodies := [
            '{"message":"Invalid request.\n\nInvalid property /public: '
                . 'Data type must be one of: boolean, string."}'
        ]
        createError := ""
        try provider.Upload("{}", "", "")
        catch as err
            createError := err.Message

        createBody := gCloudSyncTestRequests.Length ? gCloudSyncTestRequests[1].body : ""
        Check(
            gCloudSyncTestRequests.Length == 1
                && gCloudSyncTestRequests[1].method == "POST"
                && gCloudSyncTestRequests[1].url == GitHubGistProvider.ApiBase "/gists"
                && InStr(createBody, Chr(34) . "public" . Chr(34) . ":false") > 0
                && InStr(createBody, Chr(34) . "public" . Chr(34) . ":0") == 0,
            "gist creation sends the public flag as a JSON boolean",
            "body=" createBody
        )
        Check(
            InStr(createError, "Invalid property /public") > 0,
            "gist creation surfaces the GitHub validation message",
            createError
        )

        ; Updating an existing Gist must not resend the flag at all.
        AppState.CloudSyncTarget := "gist-regression"
        gCloudSyncTestRequests := []
        gCloudSyncTestStatuses := [404]
        gCloudSyncTestBodies := ['{"message":"Not Found"}']
        updateError := ""
        try provider.Upload("{}", "", "")
        catch as err
            updateError := err.Message

        updateBody := gCloudSyncTestRequests.Length ? gCloudSyncTestRequests[1].body : ""
        Check(
            gCloudSyncTestRequests.Length == 1
                && gCloudSyncTestRequests[1].method == "PATCH"
                && InStr(updateBody, "capslock-sync.json") > 0
                && InStr(updateBody, Chr(34) . "public" . Chr(34)) == 0,
            "gist update sends only the files payload",
            "body=" updateBody
        )
        Check(
            InStr(updateError, "no longer exists") > 0,
            "gist update reports a missing gist",
            updateError
        )
    } finally {
        AppState.CloudSyncTarget := originalTarget
        gCloudSyncTestRequests := []
        gCloudSyncTestStatuses := []
        gCloudSyncTestBodies := []
    }
}

; Sha256 feeds the device identity, the package content hash and the Google
; OAuth PKCE verifier, so a broken hash silently breaks every provider. The
; BCryptGetProperty call used to omit its dwFlags argument, which made AHK
; treat the trailing type as the return type: the 32-bit build then failed
; with "Parameter list too small" while the 64-bit build called the API with
; an indeterminate dwFlags and only appeared to work.
CheckSha256() {
    vectors := Map(
        "", "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
        "abc", "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
        "The quick brown fox jumps over the lazy dog",
            "d7a8fbb307d7809469ca9abcb0082e4f8d5651e46d3cdb762d02d0bf37c9e592",
        "中文文本", "2dc1ebe5ba15afd5176c844129fa871cde2e0906a5d98027eb074fdead038c70"
    )

    failures := []

    for input, expected in vectors {
        try actual := Sha256(input)
        catch as e {
            failures.Push("input '" input "' threw: " e.Message)
            continue
        }
        if actual != expected
            failures.Push("input '" input "' produced '" actual "'")
    }

    Check(
        failures.Length == 0,
        "sha256 matches known vectors on this architecture",
        JoinList(failures)
    )
}

; The upload package is built from the live state, hashed, written with
; Json.Stringify and read back with Json.Parse. Exercise that whole loop so a
; serializer or parser regression cannot silently break every sync again.
CheckCloudSyncPackageRoundTrip() {
    previous := Map(
        "ConfigFile", AppState.ConfigFile,
        "CloudSyncDir", AppState.CloudSyncDir,
        "CloudSyncStateFile", AppState.CloudSyncStateFile,
        "CloudSyncDeviceName", AppState.CloudSyncDeviceName,
        "MouseControlSpeedPercent", AppState.MouseControlSpeedPercent
    )

    stateDir := A_Temp "\capslock-sync-state-" A_TickCount
    iniPath := A_Temp "\capslock-sync-" A_TickCount ".ini"

    try {
        if FileExist(iniPath)
            FileDelete(iniPath)

        AppState.CloudSyncDir := stateDir
        AppState.CloudSyncStateFile := stateDir "\state.ini"
        AppState.CloudSyncDeviceName := "regression-device"
        AppState.ConfigFile := iniPath
        AppState.MouseControlSpeedPercent := 175

        package := CloudSyncModel.FinalizePackage(CloudSyncModel.BuildPackage())

        Check(
            CloudSyncModel.VerifyPackage(package),
            "cloud sync package verifies after it is built"
        )

        speed := package["payload"]["config"]["MouseControl"]["speedPercent"]
        Check(
            speed == "175",
            "cloud sync package carries the mouse control speed",
            "got '" speed "'"
        )

        text := CloudSyncModel.Serialize(package, true)
        restored := CloudSyncModel.Deserialize(text)

        Check(
            CloudSyncModel.VerifyPackage(restored),
            "cloud sync package survives a serialize and parse round trip",
            "payload: " StrLen(text) " characters"
        )

        Check(
            CloudSyncSerializer.ImportConfig(restored["payload"]["config"]),
            "cloud sync package config imports into the local ini"
        )

        AppState.MouseControlSpeedPercent := 0
        ConfigManager.Load()

        Check(
            AppState.MouseControlSpeedPercent == 175,
            "imported cloud sync config reaches the live state",
            "got " AppState.MouseControlSpeedPercent
        )
    } catch as e {
        Check(false, "cloud sync package round trip", e.Message)
    } finally {
        for field, value in previous
            AppState.%field% := value
        if DirExist(stateDir)
            try DirDelete(stateDir, true)
        if FileExist(iniPath)
            FileDelete(iniPath)
    }
}

; CloudSyncStorage writes the local sync baseline and stages the downloaded
; package before applying it. FileDelete throws on a missing file, so the very
; first sync used to fail while saving its baseline. An empty phrase list also
; skipped creating QuickPhrases.ini, which made the apply step reject the
; package. Both paths are exercised here.
CheckCloudSyncStorage() {
    previous := Map(
        "CloudSyncBaseFile", AppState.CloudSyncBaseFile,
        "CloudSyncDir", AppState.CloudSyncDir
    )

    dir := A_Temp "\capslock-sync-storage-" A_TickCount
    basePath := dir "\base.json"
    stagingDir := dir "\staging\apply-regression"

    try {
        DirCreate(dir)

        AppState.CloudSyncBaseFile := basePath
        AppState.CloudSyncDir := dir

        package := Map(
            "schemaVersion", CloudSyncModel.SchemaVersion,
            "revision", Map("id", "regression-revision"),
            "payload", Map(
                "config", Map("MouseControl", Map("speedPercent", "150")),
                "quickPhrases", []
            )
        )
        CloudSyncModel.FinalizePackage(package)

        Check(
            !FileExist(basePath),
            "cloud sync baseline starts absent"
        )

        Check(
            CloudSyncStorage.WriteBase(package),
            "cloud sync baseline writes when the file is missing"
        )
        Check(
            FileExist(basePath),
            "cloud sync baseline file exists after the first write"
        )

        Check(
            CloudSyncStorage.WriteBase(package),
            "cloud sync baseline overwrites an existing file"
        )

        Check(
            CloudSyncStorage._BuildStaging(package, stagingDir),
            "cloud sync staging accepts an empty phrase list"
        )
        Check(
            FileExist(stagingDir "\QuickPhrases.ini"),
            "cloud sync staging creates QuickPhrases.ini for an empty phrase list"
        )
    } catch as e {
        Check(false, "cloud sync storage regression", e.Message)
    } finally {
        for field, value in previous
            AppState.%field% := value
        if DirExist(dir)
            try DirDelete(dir, true)
    }
}

; A fresh installation has no Config.ini, so Load() returns before assigning
; any field. Save() must still write every declared default without throwing.
CheckConfigFreshInstallSave() {
    previousConfigFile := AppState.ConfigFile
    tempPath := A_Temp "\capslock-196-fresh-" A_TickCount ".ini"

    try {
        if FileExist(tempPath)
            FileDelete(tempPath)

        AppState.ConfigFile := tempPath
        saveError := ""
        try {
            ConfigManager.Load()
            ConfigManager.Save(false)
        } catch as err {
            saveError := err.Message
        }

        Check(
            saveError == "",
            "a fresh install can load defaults and save without throwing",
            saveError
        )
        Check(
            FileExist(tempPath),
            "a fresh install creates its configuration file",
            tempPath
        )
    } finally {
        AppState.ConfigFile := previousConfigFile
        if FileExist(tempPath)
            FileDelete(tempPath)
    }
}

CheckQuickPhraseRegressions(root) {
    phraseText := ReadText(root "\UI\QuickPhraseGui.ahk")
    storeText := ReadText(root "\Core\QuickPhraseStore.ahk")
    orderText := ReadText(root "\UI\QuickPhraseOrder.ahk")
    menuText := ReadText(root "\History\CustomMenu.ahk")
    rootText := ReadText(root "\CapsLock-.ahk")
    darkInputText := ReadText(root "\Utils\DarkInputDialog.ahk")
    profilesText := ReadText(root "\UI\ApplicationProfilesGui.ahk")
    settingsText := ReadText(root "\UI\SettingsGui.ahk")
    traySettingsText := ReadText(root "\Tray\TraySettings.ahk")
    commandPaletteText := ReadText(root "\UI\CommandPaletteGui.ahk")
    osdText := ReadText(root "\UI\OSD.ahk")
    appVersionText := ReadText(root "\Core\AppVersion.ahk")
    cloudModelText := ReadText(root "\Core\CloudSyncModel.ahk")

    Check(
        InStr(phraseText, "groupFilter := myGui.Add(" . Chr(34) . "DropDownList" . Chr(34)) > 0
            && InStr(phraseText, "myGui.GroupFilter := groupFilter") > 0
            && InStr(phraseText, "QuickPhraseGroupFilterChanged(myGui)") > 0,
        "quick phrase selector and manager expose a shared group filter"
    )
    Check(
        InStr(phraseText, "phrasesForView := allPhrases") > 0
            && InStr(phraseText, "QuickPhraseFilterAndSort(phrasesForView") > 0
            && InStr(orderText, "return QuickPhraseSortByCategory(phrases)") > 0
            && InStr(orderText, "return QuickPhraseSortByCategory(allPhrases)") > 0
            && InStr(
                orderText,
                "&& QuickPhraseCompareDefault(entries[child], entries[child + 1]) < 0"
            ) > 0
            && InStr(
                orderText,
                "if QuickPhraseCompareDefault(entries[root], entries[child]) >= 0"
            ) > 0,
        "quick phrase views group empty queries by category and keep search tie-breaking"
    )
    Check(
        InStr(orderText, "QuickPhraseSortRankedPhrases(ranked)") > 0
            && InStr(
                orderText,
                "&& QuickPhraseCompareRanked(entries[child], entries[child + 1]) < 0"
            ) > 0
            && InStr(
                orderText,
                "if QuickPhraseCompareRanked(entries[root], entries[child]) >= 0"
            ) > 0
            && InStr(orderText, "return QuickPhraseComparePhrases(left.phrase, right.phrase)") > 0,
        "ranked search sorts through both comparator calls and ties by phrase order"
    )
    ; The ordering module is included at the top of this script, so these checks
    ; run the same code the application uses. The fixed phrases have unequal
    ; scores and the input lists the lower-scoring content match first, so a
    ; missing sort cannot pass.
    mixed := [
        { id: 11, name: "Send template", category: "", content: "alpha notes", order: 1 },
        { id: 12, name: "Alpha checklist", category: "", content: "steps", order: 2 },
        { id: 13, name: "Release note", category: "alpha", content: "misc", order: 3 }
    ]
    rankedResult := QuickPhraseFilterAndSort(mixed, "alpha", true)
    Check(
        rankedResult.Length == 3
            && rankedResult[1].id == 12
            && rankedResult[2].id == 13
            && rankedResult[3].id == 11,
        "ranked search puts the higher-scoring phrase first",
        DescribeQuickPhraseIds(rankedResult)
    )
    ties := [
        { id: 21, name: "Second entry", category: "", content: "beta", order: 2 },
        { id: 22, name: "First entry", category: "", content: "beta", order: 1 }
    ]
    tiedResult := QuickPhraseFilterAndSort(ties, "beta", true)
    Check(
        tiedResult.Length == 2 && tiedResult[1].id == 22 && tiedResult[2].id == 21,
        "equal ranked scores keep the stored phrase order",
        DescribeQuickPhraseIds(tiedResult)
    )
    unordered := [
        { id: 31, name: "Beta one", category: "beta", content: "", order: 2 },
        { id: 32, name: "Alpha two", category: "Alpha", content: "", order: 1 },
        { id: 33, name: "Raw note", category: "", content: "", order: 3 },
        { id: 34, name: "Alpha one", category: "alpha", content: "", order: 2 }
    ]
    categoryResult := QuickPhraseFilterAndSort(unordered, "")
    Check(
        categoryResult.Length == 4
            && categoryResult[1].id == 32
            && categoryResult[2].id == 34
            && categoryResult[3].id == 31
            && categoryResult[4].id == 33,
        "empty query groups categories in order and keeps stored order within a group",
        DescribeQuickPhraseIds(categoryResult)
    )
    Check(
        unordered[1].id == 31 && unordered[2].id == 32 && unordered[4].id == 34,
        "sorting does not reorder the caller's phrase array"
    )
    Check(
        QuickPhraseGroupMatches({ category: "Work" }, " work ") == true
            && QuickPhraseGroupMatches({ category: "Work" }, "personal") == false
            && QuickPhraseGroupMatches({ category: "" }, "") == true,
        "group filter matches categories case-insensitively and empty selects all"
    )
    Check(
        InStr(rootText, "QuickPhraseStore.SetOnChange(QuickPhraseRefreshOpenViews)") > 0
            && InStr(phraseText, "QuickPhraseRefreshGroupFilter(manager)") > 0
            && InStr(phraseText, "QuickPhraseRefreshGroupFilter(selector)") > 0
            && InStr(phraseText, "selectedIndexBeforeRefresh := groupFilter.Value") > 0
            && InStr(phraseText, "if selectedIndexBeforeRefresh > 1") > 0
            && InStr(phraseText, "Loop myGui.GroupFilterOptionCount") > 0
            && InStr(phraseText, "groupFilter.Add(options)") > 0
            && InStr(phraseText, "try QuickPhraseRefreshManager(manager)") > 0
            && InStr(phraseText, "try QuickPhraseRefreshSelector(selector)") > 0,
        "quick phrase Store changes refresh open lists and group options"
    )
    Check(
        InStr(phraseText, "DarkInputDialog.Confirm(") > 0
            && InStr(phraseText, "myGui") > 0
            && InStr(darkInputText, "static Confirm(prompt, title, owner :=") > 0
            && InStr(darkInputText, "ThemeHelper.ApplyWindowTheme(myGui.Hwnd)") > 0
            && InStr(darkInputText, "+Owner") > 0
            && !InStr(darkInputText, "+AlwaysOnTop")
            && InStr(phraseText, "+Resize +MinSize720x470") > 0,
        "quick phrase confirmations are themed, owned, and manager is not topmost"
    )
    Check(
        InStr(phraseText, "+AlwaysOnTop") == 0
            && InStr(profilesText, "+AlwaysOnTop") == 0
            && InStr(settingsText, "+AlwaysOnTop") == 0
            && InStr(traySettingsText, "+AlwaysOnTop") == 0
            && InStr(commandPaletteText, "+AlwaysOnTop") > 0
            && InStr(osdText, "+AlwaysOnTop") > 0,
        "ordinary management windows are not topmost while intentional overlays remain so"
    )
    Check(
        InStr(appVersionText, "static Current := " . Chr(34) . "1.17.10") > 0
            && InStr(cloudModelText, "return AppVersion.Current") > 0,
        "source application version is explicit for Cloud Sync packages"
    )
    Check(
        InStr(storeText, "static ExportToFile(path)") > 0
            && InStr(storeText, "static ImportFromFile(path)") > 0
            && InStr(storeText, "capslock-quick-phrases") > 0
            && InStr(phraseText, "QuickPhraseExport()") > 0
            && InStr(phraseText, "QuickPhraseImport(myGui)") > 0
            && InStr(phraseText, "CONFIRM_QUICK_PHRASE_IMPORT") > 0,
        "quick phrases support confirmed local JSON export and import"
    )
    Check(
        InStr(menuText, Chr(34) . "x0 y" . Chr(34) . " curY " . Chr(34) . " w" . Chr(34) . " menuW") > 0
            && InStr(menuText, Chr(34) . "x0 y" . Chr(34) . " subCurY " . Chr(34) . " w" . Chr(34) . " subMenuW") > 0
            && InStr(menuText, Chr(34) . "x0 y" . Chr(34) . " curY " . Chr(34) . " w" . Chr(34) . " nestedMenuW") > 0,
        "custom menu hover surfaces cover all three menu row widths"
    )
}

CheckImageToolsHotkeys(root) {
    registry := ReadText(root "\Hotkeys\HotkeyRegistry.ahk")
    Check(
        InStr(registry, 'id: "imageTools"') > 0
            && InStr(registry, 'default: "i"') > 0
            && InStr(registry, 'id: "settings"') > 0
            && InStr(registry, 'default: ","') > 0,
        "CapsLock+I opens image tools and CapsLock+Comma opens settings"
    )
}

CheckImageToolsDefaultOutput(root) {
    Check(
        ImageTools.DefaultOutputDirectory([]) == "",
        "image tools default output is empty for an empty path list"
    )
    Check(
        ImageTools.DefaultOutputDirectory(["C:\Images\a.png"]) == "C:\Images",
        "image tools default output uses the first image directory"
    )
    Check(
        ImageTools.DefaultOutputDirectory(["", 42, "D:\Sets\b.png", "E:\Other\c.png"]) == "D:\Sets",
        "image tools default output skips unusable entries and keeps the first image directory"
    )
    Check(
        ImageTools.DefaultOutputDirectory("C:\Images\a.png") == "",
        "image tools default output rejects a non-array path list"
    )

    guiText := ReadText(root "\UI\ImageToolsGui.ahk")
    Check(
        InStr(guiText, "outputDirectory.OnEvent(" . Chr(34) . "Change" . Chr(34)) > 0
            && InStr(guiText, "this.AutoOutputDirectory := false") > 0
            && InStr(guiText, "this._RefreshAutoOutputDirectory()") > 0,
        "image tools wire automatic output directory selection to manual overrides"
    )
}

CheckImageToolsExtended(root) {
    core := ReadText(root "\Core\ImageTools.ahk")
    guiText := ReadText(root "\UI\ImageToolsGui.ahk")

    for operation in ["compress", "merge", "merge_horizontal", "merge_grid", "convert"]
        Check(
            InStr(core, Chr(34) operation Chr(34)) > 0,
            "image tools core names the " operation " operation"
        )
    Check(
        InStr(guiText, "merge_horizontal") > 0 && InStr(guiText, "merge_grid") > 0,
        "image tools panel offers horizontal and grid merge"
    )

    ; Names keep the file stem and lose everything Windows cannot store.
    Check(
        ImageTools.SanitizeOutputName("  report.png  ") == "report",
        "image tools output name trims spaces and a supported extension"
    )
    Check(
        ImageTools.SanitizeOutputName("a/b:c*d?.JPG") == "abcd",
        "image tools output name removes separators and reserved characters"
    )
    Check(
        ImageTools.SanitizeOutputName(Chr(34) "photo.webp" Chr(34)) == "photo",
        "image tools output name unwraps surrounding quotes"
    )
    Check(
        ImageTools.SanitizeOutputName("   ") == "",
        "image tools output name falls back to the default for blank input"
    )

    Check(
        ImageTools.NormalizeBackground("#00ffff") == "#00FFFF",
        "image tools merge background uppercases a six digit colour"
    )
    Check(
        ImageTools.NormalizeBackground("#00FFFF80") == "#00FFFF80",
        "image tools merge background keeps an eight digit colour"
    )
    Check(
        ImageTools.NormalizeBackground("") == "#FFFFFF",
        "image tools merge background defaults to opaque white"
    )
    Check(
        ImageToolsBackgroundRejected("00FFFF") && ImageToolsBackgroundRejected("#00FFFF80FF")
            && ImageToolsBackgroundRejected("#GGGGGG"),
        "image tools merge background rejects malformed colours"
    )

    rows := ImageTools.GridRowSizes(5, 2)
    Check(
        rows.Length == 3 && rows[1] == 2 && rows[2] == 2 && rows[3] == 1,
        "image tools grid rows fill the column count and keep the remainder"
    )
    rows := ImageTools.GridRowSizes(3, 10)
    Check(
        rows.Length == 1 && rows[1] == 3,
        "image tools grid rows collapse to one row when columns exceed the images"
    )
    Check(
        ImageToolsGridRejected(4, 0),
        "image tools grid rows reject a zero column count"
    )

    mergeStart := InStr(core, "static _Merge(")
    mergeEnd := InStr(core, "static _GridGroups(", false, Max(1, mergeStart))
    mergeBody := SubStr(core, mergeStart, mergeEnd - mergeStart)
    Check(
        mergeStart > 0 && mergeEnd > mergeStart
            && InStr(mergeBody, "-background") > 0
            && InStr(mergeBody, "+append") > 0
            && InStr(mergeBody, "-append") > 0,
        "image tools merge passes the background before the append operators"
    )
    Check(
        InStr(mergeBody, "SubStr(background, 1, 7)") > 0 && InStr(mergeBody, "-alpha remove") > 0,
        "image tools merge flattens JPEG output onto the RGB background"
    )

    Check(
        InStr(guiText, "OnEvent(" Chr(34) "DropFiles" Chr(34)) > 0,
        "image tools panel accepts dropped files"
    )
    Check(
        InStr(guiText, "GUI_IMAGE_TOOLS_OUTPUT_NAME") > 0 && InStr(guiText, "myGui.OutputName := outputName") > 0,
        "image tools panel exposes the output name field"
    )
    Check(
        InStr(guiText, "ChooseBackgroundColor()") > 0 && InStr(guiText, "comdlg32\ChooseColorW") > 0,
        "image tools panel opens the native colour picker"
    )
    Check(
        InStr(guiText, "Range0-100") > 0 && InStr(guiText, "this._ComposeBackground()") > 0,
        "image tools panel derives the merge alpha from the slider"
    )
    Check(
        InStr(guiText, "this._SyncOperationControls()") > 0,
        "image tools panel enables controls per operation before showing"
    )
}

ImageToolsBackgroundRejected(value) {
    try {
        ImageTools.NormalizeBackground(value)
        return false
    } catch as err {
        return err is ValueError
    }
}

ImageToolsGridRejected(count, columns) {
    try {
        ImageTools.GridRowSizes(count, columns)
        return false
    } catch as err {
        return err is ValueError
    }
}

CheckWindowHoleMousePassthrough(root) {
    bindings := ReadText(root "\Hotkeys\HotkeyBindings.ahk")
    registry := ReadText(root "\Hotkeys\HotkeyRegistry.ahk")
    Check(InStr(bindings, "WindowOpacityHotkeysAvailable()") > 0,
        "window mouse bindings are disabled while Window Hole is active")
    Check(InStr(registry, 'id: "opacityIncrease"') > 0
        && InStr(registry, 'id: "opacityDecrease"') > 0
        && InStr(registry, 'id: "ghost"') > 0,
        "mouse opacity shortcuts are registered")
    Check(InStr(registry, 'default: "LButton"') > 0
        && InStr(registry, 'default: "RButton"') > 0
        && InStr(registry, 'default: "MButton"') > 0,
        "mouse opacity shortcuts keep their left, right, and middle button defaults")
}

CheckRestartExplorer(root) {
    actions := ReadText(root "\Hotkeys\HotkeyActions.ahk")
    registry := ReadText(root "\Hotkeys\HotkeyRegistry.ahk")
    Check(InStr(actions, "RestartExplorer(*) {") > 0
        && InStr(actions, 'taskkill.exe /F /IM explorer.exe') > 0
        && InStr(actions, 'Run("explorer.exe")') > 0,
        "restart recovery force-closes and relaunches Explorer")
    Check(InStr(registry, 'id: "restartExplorer", group: "tools", default: "+r"') > 0,
        "Shift+R is bound to the Explorer restart")
}

CheckHotkeyThrottleSuppression(root) {
    rootText := ReadText(root "\CapsLock-.ahk")
    Check(
        InStr(rootText, "A_HotkeyInterval := 0") > 0
            && InStr(rootText, "A_HotkeyInterval := 0") < InStr(rootText, "Persistent()"),
        "the hotkey throttle warning is disabled before the application starts"
    )
}

CheckImageToPdfCommandOrder(root) {
    text := ReadText(root "\Core\ImageToPdf.ahk")
    defIndex := InStr(text, "_RunImageMagickPdf(exe, paths, outputPdf, logFile) {")
    Check(defIndex > 0, "image pdf declares the ImageMagick runner")
    endIndex := InStr(text, "_IsImageMagickPdfPolicyError(errorText) {", false, defIndex + 1)
    Check(endIndex > defIndex, "image pdf runner sits before the policy error probe")
    runner := SubStr(text, defIndex, endIndex - defIndex)
    inputIndex := InStr(runner, "pathArgs")
    orientIndex := InStr(runner, "-auto-orient")
    Check(
        inputIndex > 0 && orientIndex > inputIndex,
        "image pdf passes image inputs before -auto-orient so ImageMagick finds a sequence"
    )
}

CheckMouseControlRegressions(root) {
    moduleText := ReadText(root "\Core\MouseControl.ahk")
    bindings := ReadText(root "\Hotkeys\HotkeyBindings.ahk")
    rootText := ReadText(root "\CapsLock-.ahk")
    osdText := ReadText(root "\UI\OSD.ahk")

    ; The vector helper is pure and can be exercised directly. Cardinal input
    ; must have unit length and every diagonal must be normalized to the same
    ; length, otherwise diagonal movement would outrun a single direction.
    up := MouseControl.MovementVector(true, false, false, false)
    left := MouseControl.MovementVector(false, true, false, false)
    down := MouseControl.MovementVector(false, false, true, false)
    right := MouseControl.MovementVector(false, false, false, true)
    Check(
        up.x == 0 && up.y == -1
            && left.x == -1 && left.y == 0
            && down.x == 0 && down.y == 1
            && right.x == 1 && right.y == 0,
        "mouse movement vectors map W / A / S / D to up / left / down / right"
    )

    diagonals := [
        MouseControl.MovementVector(true, true, false, false),
        MouseControl.MovementVector(true, false, false, true),
        MouseControl.MovementVector(false, true, true, false),
        MouseControl.MovementVector(false, false, true, true)
    ]
    diagonalOk := true
    for vector in diagonals {
        length := Sqrt(vector.x * vector.x + vector.y * vector.y)
        if Abs(length - 1) > 0.0001
            diagonalOk := false
    }
    Check(
        diagonalOk
            && diagonals[1].x < 0 && diagonals[1].y < 0
            && diagonals[2].x > 0 && diagonals[2].y < 0
            && diagonals[3].x < 0 && diagonals[3].y > 0
            && diagonals[4].x > 0 && diagonals[4].y > 0,
        "diagonal mouse movement is normalized in all four directions"
    )

    zero := MouseControl.MovementVector(false, false, false, false)
    canceledX := MouseControl.MovementVector(false, true, false, true)
    canceledY := MouseControl.MovementVector(true, false, true, false)
    Check(
        zero.x == 0 && zero.y == 0
            && canceledX.x == 0 && canceledX.y == 0
            && canceledY.x == 0 && canceledY.y == 0,
        "opposing or empty mouse directions produce no movement"
    )

    Check(
        InStr(moduleText, "static NativeCapsLockOn()") > 0
            && InStr(moduleText, "GetKeyState(" . Chr(34) . "CapsLock" . Chr(34) . ", " . Chr(34) . "T" . Chr(34) . ")") > 0
            && InStr(moduleText, "!AppState.QuickPhraseTransactionActive") > 0
            && InStr(moduleText, "ApplicationProfiles.IsHotkeysEnabledForActiveWindow()") > 0,
        "mouse control entry requires an enabled CapsLock layer and the native light"
    )

    Check(
        InStr(rootText, "#Include " . Chr(34) . "Core\MouseControl.ahk" . Chr(34)) > 0
            && InStr(rootText, "MouseControl.Stop()") > 0,
        "mouse control is included and stopped during application shutdown"
    )

    Check(
        InStr(bindings, "#HotIf MouseControl.EntryAvailable() || MouseControl.Active") > 0
            && InStr(bindings, "*Shift:: MouseControl.ToggleFromShift()") > 0
            && InStr(bindings, "~*Shift up:: MouseControl.ShiftReleased()") > 0
            && InStr(bindings, "*Esc:: MouseControl.Stop()") > 0,
        "Shift toggles mouse control and Esc exits it"
    )

    movementWired := true
    for key in ["w", "a", "s", "d"] {
        downPattern := "*" key ":: MouseControl.UpdateMovementTimer()"
        upPattern := "*" key " up:: MouseControl.UpdateMovementTimer()"
        if InStr(bindings, downPattern) == 0 || InStr(bindings, upPattern) == 0
            movementWired := false
    }
    Check(movementWired, "W / A / S / D drive the movement timer on press and release")

    buttonsWired := true
    for pair in [["j", "left"], ["k", "middle"], ["l", "right"]] {
        downPattern := "*" pair[1] ":: MouseControl.PressButton(" . Chr(34) . pair[2] . Chr(34) . ")"
        upPattern := "*" pair[1] " up:: MouseControl.ReleaseButton(" . Chr(34) . pair[2] . Chr(34) . ")"
        if InStr(bindings, downPattern) == 0 || InStr(bindings, upPattern) == 0
            buttonsWired := false
    }
    Check(buttonsWired, "J / K / L hold and release the left / middle / right mouse buttons")

    Check(
        InStr(bindings, "*i:: MouseControl.StartScroll(" . Chr(34) . "up" . Chr(34) . ")") > 0
            && InStr(bindings, "*i up:: MouseControl.StopScroll(" . Chr(34) . "up" . Chr(34) . ")") > 0
            && InStr(bindings, "*m:: MouseControl.StartScroll(" . Chr(34) . "down" . Chr(34) . ")") > 0
            && InStr(bindings, "*m up:: MouseControl.StopScroll(" . Chr(34) . "down" . Chr(34) . ")") > 0
            && InStr(moduleText, "GetKeyState(" . Chr(34) . "Alt" . Chr(34) . ", " . Chr(34) . "P" . Chr(34) . ")") > 0,
        "I / M repeat wheel scrolling and Alt selects the larger step"
    )

    ; Double Shift is a timing gesture, so the boundary is exercised through
    ; the pure helper instead of a synthetic keyboard. Zero, reversed, and
    ; late input must all be rejected; exactly the window is still a pair.
    Check(
        MouseControl.ShiftEntryWindow == 450
            && MouseControl.IsDoubleShiftWithinWindow(0, 100) == false
            && MouseControl.IsDoubleShiftWithinWindow(100, 0) == false
            && MouseControl.IsDoubleShiftWithinWindow(5000, 4000) == false
            && MouseControl.IsDoubleShiftWithinWindow(1000, 1450) == true
            && MouseControl.IsDoubleShiftWithinWindow(1000, 1451) == false,
        "double Shift accepts exactly the entry window and rejects zero or reversed ticks"
    )
    Check(
        InStr(bindings, "*Shift:: MouseControl.ToggleFromShift()") > 0
            && InStr(moduleText, "static ToggleFromShift(*)") > 0
            && InStr(moduleText, "if this.Active {") > 0
            && InStr(moduleText, "this.LastShiftTick := now") > 0,
        "a single Shift exits while two taps within the window enter mouse control"
    )

    ; Speed normalization is pure and runs on load, save, and every movement
    ; tick, so the range guard is checked directly.
    Check(
        MouseControl.NormalizeSpeedPercent(100) == 100
            && MouseControl.NormalizeSpeedPercent(20) == 20
            && MouseControl.NormalizeSpeedPercent(300) == 300,
        "cursor speed accepts values inside the 20 to 300 range"
    )
    Check(
        MouseControl.NormalizeSpeedPercent("not a number") == 100
            && MouseControl.NormalizeSpeedPercent("") == 100,
        "invalid cursor speed falls back to 100 percent"
    )
    Check(
        MouseControl.NormalizeSpeedPercent(1) == 20
            && MouseControl.NormalizeSpeedPercent(19) == 20
            && MouseControl.NormalizeSpeedPercent(301) == 300
            && MouseControl.NormalizeSpeedPercent(9999) == 300,
        "cursor speed clamps to the configured minimum and maximum"
    )
    Check(
        MouseControl.NormalizeSpeedPercent("150") == 150,
        "numeric cursor speed text is accepted"
    )
    Check(
        MouseControl.NormalizeSpeedPercent("1e309") == 300
            && MouseControl.NormalizeSpeedPercent("1e1000") == 300
            && MouseControl.NormalizeSpeedPercent("9223372036854775808") == 300
            && MouseControl.NormalizeSpeedPercent("999999999999999999999") == 300,
        "positive speed overflow clamps to the maximum instead of wrapping"
    )
    Check(
        MouseControl.NormalizeSpeedPercent("-1e309") == 20
            && MouseControl.NormalizeSpeedPercent("0x10") == 20,
        "negative overflow and hexadecimal speed text clamp to the minimum"
    )

    ; Horizontal wheel input needs its own bindings, flag, repeat timer, and
    ; Alt fast step, and Stop() must tear the timer down like the vertical one.
    Check(
        InStr(bindings, "*q:: MouseControl.StartHorizontalScroll(" . Chr(34) . "left" . Chr(34) . ")") > 0
            && InStr(bindings, "*q up:: MouseControl.StopHorizontalScroll(" . Chr(34) . "left" . Chr(34) . ")") > 0
            && InStr(bindings, "*e:: MouseControl.StartHorizontalScroll(" . Chr(34) . "right" . Chr(34) . ")") > 0
            && InStr(bindings, "*e up:: MouseControl.StopHorizontalScroll(" . Chr(34) . "right" . Chr(34) . ")") > 0,
        "Q / E start and stop horizontal scrolling in both directions"
    )
    Check(
        InStr(moduleText, "this._MouseEvent(0x1000, 0, 0, right ? step : -step)") > 0
            && InStr(moduleText, "static HorizontalScrollTick(*)") > 0
            && InStr(moduleText, "step := GetKeyState(" . Chr(34) . "Alt" . Chr(34) . ", " . Chr(34) . "P" . Chr(34) . ") ? this.ScrollFastStep : this.ScrollStep") > 0,
        "horizontal scrolling uses MOUSEEVENTF_HWHEEL and the Alt fast step"
    )
    Check(
        InStr(moduleText, "this._StopHorizontalScrollTimer()") > 0
            && InStr(moduleText, "static _StopHorizontalScrollTimer()") > 0,
        "stopping mouse control stops the horizontal scroll timer"
    )

    Check(
        InStr(moduleText, "this._ReleaseAllButtons()") > 0
            && InStr(moduleText, "ShiftLayerToast.Hide()") > 0
            && InStr(moduleText, "this._StopMovementTimer()") > 0
            && InStr(moduleText, "this._StopScrollTimer()") > 0,
        "stopping mouse control releases buttons and stops every timer"
    )

    Check(
        InStr(bindings, "&& !MouseControl.Active") > 0
            && InStr(bindings, "#HotIf CapsLockHotkeysAvailable() && !MouseControl.EntryAvailable()") > 0,
        "the CapsLock shortcuts and Shift indicator are disabled in mouse mode"
    )

    staticStart := InStr(osdText, "static ShowStatic(")
    staticEnd := staticStart ? InStr(osdText, "static Hide()", false, staticStart) : 0
    staticSection := (staticStart && staticEnd) ? SubStr(osdText, staticStart, staticEnd - staticStart) : ""
    Check(
        staticStart && staticEnd
            && InStr(osdText, "static StaticMode := false") > 0
            && InStr(osdText, "if this.StaticMode") > 0
            && InStr(staticSection, "this.UpdateInterval") == 0
            && InStr(staticSection, "this._Tick()") == 0,
        "the mouse mode indicator is a static bar without a countdown timer"
    )
}

; ---------------------------------------------------------------------------
; 7: every source file is reachable
; ---------------------------------------------------------------------------

CheckEveryFileIncluded(root, files) {
    referenced := Map()

    for path in files {
        SplitPath(path, , &directory)
        for match in AllMatches(ReadText(path), "m)^[ \t]*#Include[ \t]+`"([^`"]+)`"[ \t]*$") {
            ; Resolve against the including file, then normalise to a path
            ; relative to the repository root so nested folders compare evenly.
            absolute := directory . "\" . StrReplace(match.groups[1], "/", "\")
            referenced[StrLower(StrReplace(absolute, root . "\", ""))] := true
        }
    }

    orphan := []

    for folder in gSourceFolders {
        loop files, root "\" folder "\*.ahk", "R" {
            relative := StrReplace(A_LoopFilePath, root "\", "")
            if !referenced.Has(StrLower(relative))
                orphan.Push(relative)
        }
    }

    Check(orphan.Length == 0,
        "every source file is #Included",
        orphan.Length ? "not included: " JoinList(orphan) : "")
}

; ---------------------------------------------------------------------------
; Entry point
; ---------------------------------------------------------------------------

; The entry script plus every .ahk file under the project folders.
SourceFiles(root) {
    sources := [root "\CapsLock-.ahk"]
    for folder in gSourceFolders {
        loop files, root "\" folder "\*.ahk", "R"
            sources.Push(A_LoopFilePath)
    }
    return sources
}

Main() {
    root := RepoRoot()

    files := SourceFiles(root)

    Check(files.Length > 0, "source files were found", "root: " root)

    CheckIncludes(root, files)
    CheckFileInstalls(root, files)

    languageKeys := LoadLanguageKeys(root)
    CheckLanguageKeys(root, files, languageKeys)

    CheckShortcutBindings(root)
    CheckConfigRoundTrip(root)
    CheckPinIndicatorRegressions(root)
    CheckShiftLayerToastRegressions(root)
    CheckThemeTokenArchitecture(root)
    CheckCloudSyncRegressions(root)
    CheckCloudSyncProviderInstances()
    CheckCloudSyncOAuthTokenValidity()
    CheckCloudSyncTargetPersistence()
    CheckWebDavParentCollections()
    CheckConfigCloudSyncRoundTrip()
    CheckCloudSyncExportPayload()
    CheckJsonParser()
    CheckGitHubGistUploadPayload()
    CheckSha256()
    CheckCloudSyncPackageRoundTrip()
    CheckCloudSyncStorage()
    CheckConfigFreshInstallSave()
    CheckQuickPhraseRegressions(root)
    CheckImageToolsHotkeys(root)
    CheckImageToolsDefaultOutput(root)
    CheckImageToolsExtended(root)
    CheckWindowHoleMousePassthrough(root)
    CheckRestartExplorer(root)
    CheckHotkeyThrottleSuppression(root)
    CheckImageToPdfCommandOrder(root)
    CheckMouseControlRegressions(root)
    CheckEveryFileIncluded(root, files)

    Say("")
    Say("Hotkey regression checks: " gChecks " run, " gFailures.Length " failed.")

    if gFailures.Length {
        Say("")
        Say("Failures:")
        for failure in gFailures
            Say("  - " failure.name . (failure.detail != "" ? "  [" failure.detail "]" : ""))
        ExitApp(1)
    }

    Say("All checks passed.")
    ExitApp(0)
}

Main()
