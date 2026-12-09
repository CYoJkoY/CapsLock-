#Requires AutoHotkey v2.0
#SingleInstance Force

; Exercise the parts of permanent deletion that a syntax check cannot cover:
; enumerating a shell collection the way GetSelectedFiles does, the actual
; IFileOperation delete path, and the flags that keep items out of the
; Recycle Bin. Only files this script creates are ever deleted.
; Real labels from lang.csv: the dialog draws whatever the shipped catalogue
; says, so the test asserts against those strings instead of stub keys.
global _langCsvCache := Map()

Lang(key, default := "", params*) {
    global _langCsvCache
    if !_langCsvCache.Has(key) {
        value := ""
        try {
            for line in StrSplit(FileRead(A_ScriptDir "\..\lang.csv", "UTF-8"), "`n", "`r") {
                if SubStr(line, 1, StrLen(key) + 1) != key ","
                    continue
                fields := StrSplit(line, ",")
                value := fields.Length >= 2 ? fields[2] : ""
                break
            }
        } catch {
        }
        _langCsvCache[key] := value
    }
    value := _langCsvCache[key]
    if (value == "")
        value := default != "" ? default : key
    for index, param in params
        value := StrReplace(value, "{" index "}", String(param))
    return value
}

ShowToolTip(*) {
}

; IsFileBrowserActive() reuses the application-wide text-input list, so the
; smoke test provides the same lookup without pulling in the whole app.
class AppState {
    static TextInputControls := ["Edit", "RichEdit", "RichEdit20W", "Scintilla"]
}

IsTextInputControlClass(controlClass) {
    if controlClass == ""
        return false
    normalized := StrLower(controlClass)
    for knownClass in AppState.TextInputControls
        if normalized == StrLower(knownClass)
            return true
    return false
}

; Theme.ahk names these collaborators in refresh paths the test never calls, but
; #Warn flags the references, so they need to exist.
class ConfigManager {
    static Save() {
    }
}

class CustomMenu {
    static Hide() {
    }
}

class OSD {
    static DestroyOSD(*) {
    }
}

class PinIndicator {
    static RefreshTheme() {
    }
}

class SettingsGui {
    static IsOpen() {
        return false
    }
}

; The real theme and its owner-draw buttons (StyleButton sets BS_OWNERDRAW), so
; the dialog under test renders and focuses exactly like the shipped one.
#Include "..\UI\Theme.ahk"
#Include "..\UI\ThemeHelper.ahk"

#Include "..\Core\FileDeleter.ahk"

Fail(message) {
    FileAppend("FAIL: " message "`n", "*")
    ExitApp(1)
}

; 1) ComObject collections are enumerated directly by GetSelectedFiles.
shell := ComObject("Shell.Application")
folder := shell.NameSpace("C:\")
enumerated := 0
firstPath := ""
for item in folder.Items() {
    if !item.IsFileSystem
        continue
    firstPath := item.Path
    enumerated++
    break
}
if enumerated != 1 || firstPath == ""
    Fail("COM FolderItems enumeration (for item in Items()) did not yield a filesystem item")
if !InStr(firstPath, ":\")
    Fail("enumerated item did not expose an absolute Path: " firstPath)

; 2) Deletion must not offer undo, and must run without UI prompts.
flags := FileDeleter.OperationFlags
if (flags & 0x40)
    Fail("OperationFlags contains FOF_ALLOWUNDO, so items would go to the Recycle Bin")
for required in [0x4, 0x10, 0x400]
    if !(flags & required)
        Fail("OperationFlags is missing a silent/no-confirm/no-error flag: " Format("{:#x}", required))

; 3) Real permanent delete of files created by this script.
testRoot := EnvGet("CAPSLOCK_DELETE_TEST_ROOT")
if testRoot == ""
    testRoot := A_Temp "\CapsLockDeleteSmoke_" A_TickCount
nativePath := A_ScriptDir "\..\lib\FileDeleter-" (A_PtrSize == 8 ? "x64" : "x86") ".dll"
if EnvGet("CAPSLOCK_DELETE_NO_NATIVE") != "1" && FileExist(nativePath)
    if !FileDeleter.LoadNativeLibrary(nativePath)
        Fail("could not load the native batch deletion helper")
tempDir := testRoot "\files"
DirCreate(tempDir)
paths := []
Loop 2 {
    path := tempDir "\victim" A_Index ".txt"
    FileAppend("smoke", path)
    paths.Push(path)
}
result := FileDeleter.DeletePaths(paths)
for path in paths
    if FileExist(path)
        Fail("DeletePaths left a file behind: " path)
if !result
    Fail("DeletePaths reported failure after a successful deletion")

try DirDelete(tempDir)

; 4) Invalid input is reported instead of silently succeeding.
relative := FileDeleter.DeletePaths(["relative\path.txt"])
if relative
    Fail("DeletePaths accepted a relative path")

; 5) Focus resolution: the old code compared the ControlGetFocus result (an
;    HWND) against a class name, which never matched. The class helper must
;    recognise text inputs by class name or ClassNN, and must not mistake the
;    shell view for a text input.
if !FileDeleter._IsTextInputClassValue("Edit")
    Fail("Edit should be recognised as a text input")
if !FileDeleter._IsTextInputClassValue("Edit1")
    Fail("the ClassNN Edit1 should be recognised as a text input")
if !FileDeleter._IsTextInputClassValue("RichEdit20W2")
    Fail("the ClassNN RichEdit20W2 should be recognised as a text input")
if FileDeleter._IsTextInputClassValue("DirectUIHWND3")
    Fail("the Explorer shell view must not be treated as a text input")
if FileDeleter._IsTextInputClassValue("SysListView322")
    Fail("SysListView32 must not be mistaken for a text input")
if !FileDeleter._IsTextInputClassValue("InputSiteWindowClass")
    Fail("the Windows 11 address-bar host must be treated as a text input")
if FileDeleter._IsTextInputClassValue("")
    Fail("an empty class must not be treated as a text input")

; 6) Runtime focus resolution: ControlGetFocus returns an HWND in this
;    AutoHotkey build, so the helper has to resolve it to a class name before
;    the text-input test can work.
probeGui := Gui("+AlwaysOnTop", "CapsLock delete focus probe")
probeEdit := probeGui.Add("Edit", "w200", "probe")
probeGui.Show("x-3000 y-3000 w260 h80")
WinWait("ahk_id " probeGui.Hwnd, , 2)
WinActivate("ahk_id " probeGui.Hwnd)
probeEdit.Focus()
Sleep(120)
focusedClass := FileDeleter._FocusedControlClass(probeGui.Hwnd)
if focusedClass != "Edit"
    Fail("focused control class should resolve to Edit, got: " focusedClass)
if !FileDeleter._FocusedControlIsTextInput(probeGui.Hwnd)
    Fail("the focused Edit control should be treated as a text input")
probeGui.Destroy()

; 7) The kernel fast path removes a whole folder tree, including read-only
;    entries, without queuing one shell item per file.
treeDir := testRoot "\tree"
Loop 3 {
    sub := treeDir "\sub" A_Index
    DirCreate(sub)
    Loop 5
        FileAppend("smoke", sub "\victim" A_Index ".txt")
}
FileSetAttrib("+R", treeDir "\sub1\victim1.txt")
if !FileDeleter.DeletePaths([treeDir])
    Fail("DeletePaths failed on a folder tree")
if DirExist(treeDir)
    Fail("the native tree walk left a folder behind: " treeDir)

; 8) A reparse point is removed as a link; its target must survive.
linkTarget := testRoot "\target"
DirCreate(linkTarget)
FileAppend("keep", linkTarget "\keep.txt")
linkTree := testRoot "\link-tree"
DirCreate(linkTree)
linkPath := linkTree "\junction"
command := "New-Item -ItemType Junction -Path '" StrReplace(linkPath, "'", "''")
    . "' -Value '" StrReplace(linkTarget, "'", "''") "' -ErrorAction Stop | Out-Null"
if RunWait('pwsh.exe -NoProfile -NonInteractive -Command "' command '"', , "Hide") != 0
    Fail("could not create the test junction")
if !DirExist(linkPath)
    Fail("the test junction is missing")
if !FileDeleter.DeletePaths([linkTree])
    Fail("DeletePaths failed on a junction")
if DirExist(linkPath)
    Fail("the junction itself was not removed")
if !FileExist(linkTarget "\keep.txt")
    Fail("deleting a junction removed its target contents")
FileDelete(linkTarget "\keep.txt")
DirDelete(linkTarget)

; 9) Paths that must never be accepted: relative names and volume roots.
if FileDeleter.DeletePaths([SubStr(A_ScriptDir, 1, 2) "\"])
    Fail("DeletePaths accepted a volume root")

; 10) A file held open without delete sharing cannot be removed; the failure
;     must be reported instead of being swallowed.
lockedPath := testRoot "\locked.txt"
FileAppend("smoke", lockedPath)
lockedHandle := DllCall("CreateFileW", "WStr", lockedPath, "UInt", 0x80000000,
    "UInt", 0, "Ptr", 0, "UInt", 3, "UInt", 0, "Ptr", 0, "Ptr")
if lockedHandle == -1
    Fail("could not open an exclusive handle to the test file")
try {
    lockedResult := FileDeleter.DeletePaths([lockedPath])
} finally {
    DllCall("CloseHandle", "Ptr", lockedHandle)
}
if lockedResult
    Fail("DeletePaths reported success for a file locked without delete sharing")
sharedHandle := DllCall("CreateFileW", "WStr", lockedPath, "UInt", 0x80000000,
    "UInt", 7, "Ptr", 0, "UInt", 3, "UInt", 0, "Ptr", 0, "Ptr")
if sharedHandle == -1
    Fail("could not open a delete-sharing handle to the test file")
try {
    sharedResult := FileDeleter.DeletePaths([lockedPath])
    FileAppend("replacement", lockedPath)
} finally {
    DllCall("CloseHandle", "Ptr", sharedHandle)
}
if !sharedResult || FileRead(lockedPath) != "replacement"
    Fail("DeletePaths did not unlink a shared file before its open handle closed")
FileDelete(lockedPath)

batchDir := testRoot "\batch"
DirCreate(batchDir)
batchPaths := []
Loop 80 {
    path := batchDir "\victim" A_Index ".txt"
    FileAppend("batch", path)
    batchPaths.Push(path)
}
FileSetAttrib("+R", batchPaths[2])
sharedHandle := DllCall("CreateFileW", "WStr", batchPaths[1], "UInt", 0x80000000,
    "UInt", 7, "Ptr", 0, "UInt", 3, "UInt", 0, "Ptr", 0, "Ptr")
if sharedHandle == -1
    Fail("could not open batch delete-sharing handle")
try {
    if !FileDeleter.DeletePaths(batchPaths)
        Fail("batch deletion failed")
    for path in batchPaths
        if FileExist(path)
            Fail("batch deletion returned before removal: " path)
    FileAppend("replacement", batchPaths[1])
} finally {
    DllCall("CloseHandle", "Ptr", sharedHandle)
}
if FileRead(batchPaths[1]) != "replacement"
    Fail("batch deletion did not support immediate path reuse")
FileDelete(batchPaths[1])
for path in batchPaths
    FileAppend("batch", path)
lockedHandle := DllCall("CreateFileW", "WStr", batchPaths[1], "UInt", 0x80000000,
    "UInt", 0, "Ptr", 0, "UInt", 3, "UInt", 0, "Ptr", 0, "Ptr")
if lockedHandle == -1
    Fail("could not open batch exclusive handle")
try {
    if FileDeleter.DeletePaths(batchPaths)
        Fail("batch deletion swallowed a locked-file failure")
    Loop 79
        if FileExist(batchPaths[A_Index + 1])
            Fail("batch failure prevented deletion of an unlocked sibling")
} finally {
    DllCall("CloseHandle", "Ptr", lockedHandle)
}
if !FileDeleter.DeletePaths([batchDir])
    Fail("batch retry left the directory behind")

class ResolverProbe extends FileDeleter {
    static _ShellTabHwnd(window) {
        return window.Tab
    }
}
oldView := {Name: "previous"}
currentView := {Name: "current"}
windows := [{HWND: 10, Tab: 101, Document: oldView},
    {HWND: 10, Tab: 102, Document: currentView},
    {HWND: 20, Tab: 103, Document: oldView}]
if ResolverProbe._GetExplorerView(windows, 10, 102) != currentView
    Fail("resolver returned the previous tab's view")
if ResolverProbe._GetExplorerView(windows, 10, 101) != oldView
    Fail("resolver did not switch back to the first tab")
if ResolverProbe._GetExplorerView(windows, 10, 999)
    Fail("resolver fell back to a stale view for an unknown tab")
if ResolverProbe._GetExplorerView(windows, 10, 0)
    Fail("resolver guessed a view for an ambiguous window")
if ResolverProbe._GetExplorerView([windows[1]], 10, 0) != oldView
    Fail("resolver rejected a single-tab legacy window")
windows.Push(windows[2])
if ResolverProbe._GetExplorerView(windows, 10, 102)
    Fail("resolver accepted duplicate matching views")

for invalidPath in ["C:\", "\\server\share\", "\\?\C:\", "\\?\UNC\server\share\", "C:\temp\..\"]
    if FileDeleter._IsDeletablePath(invalidPath)
        Fail("DeletePaths accepted an invalid deletion path: " invalidPath)
if !FileDeleter.DeletePaths([testRoot "\already-gone.txt"])
    Fail("DeletePaths rejected a path that already disappeared")

; 11) The confirmation dialog is what stands between Shift+D and the actual
;     deletion, so its default focus is part of the feature: Space has to mean
;     "delete", not "cancel". Show the real dialog, read the focused control,
;     and press Space the way the user would.
deleteProbe := Map(
    "attempts", 0,
    "order", "",
    "confirmHwnd", 0,
    "defaultHwnd", 0,
    "focused", "",
    "focusedHwnd", 0
)
; The catalogue must really carry both labels; if it did not, the dialog would
; fall back to raw keys and these assertions would compare nonsense. Resolve them
; before the probe runs, because the probe identifies the dialog by its buttons.
confirmLabel := Lang("FILE_DELETE_CONFIRM")
cancelLabel := Lang("GUI_CANCEL")
if confirmLabel == "FILE_DELETE_CONFIRM"
    Fail("lang.csv has no FILE_DELETE_CONFIRM row")
if cancelLabel == "GUI_CANCEL"
    Fail("lang.csv has no GUI_CANCEL row")

SetTimer(ProbeDeleteDialog, 100)
confirmedBySpace := FileDeleter._ConfirmPaths(["C:\temp\one.txt", "C:\temp\two.txt"])
SetTimer(ProbeDeleteDialog, 0)

if !confirmedBySpace
    Fail("Space on the delete dialog did not confirm the deletion")

; Left to right: cancel, then the confirm button - the swap that was requested.
; These are owner-drawn buttons, so their caption is the window text and
; ControlGetText returns an empty string for them.
if deleteProbe["order"] != cancelLabel " | " confirmLabel
    Fail("unexpected delete dialog button order: '" deleteProbe["order"] "', expected '" cancelLabel " | " confirmLabel "'")

; Space goes to the dialog's default push button, so that button has to be the
; confirm button, i.e. the right-hand one after the swap.
if !deleteProbe["defaultHwnd"]
    Fail("the delete dialog has no default button, so Space would not confirm")
if deleteProbe["defaultHwnd"] != deleteProbe["confirmHwnd"]
    Fail("the delete dialog's default push button is not the confirm button")

; Windows only reports focus once it activates the dialog; when it does, focus
; must already sit on the confirm button.
if deleteProbe["focusedHwnd"] && deleteProbe["focusedHwnd"] != deleteProbe["confirmHwnd"]
    Fail("the delete dialog focused '" deleteProbe["focused"] "' instead of '" confirmLabel "'")

FileAppend("PASS: permanent delete, flags, and COM enumeration checks succeeded`n", "*")
FileAppend("PASS: active-tab resolver, ambiguous/stale view rejection, and immediate unlink with delete sharing`n", "*")
FileAppend("PASS: batch completion, readonly, shared-open path reuse, locked failure/retry, nested junction; native="
    . (FileDeleter.NativeDeleteBatch != 0) "`n", "*")
FileAppend("PASS: delete dialog buttons left to right: '" deleteProbe["order"]
    . "'; default push button is the confirm button; focus: "
    . (deleteProbe["focusedHwnd"] ? deleteProbe["focused"] : "not reported by this desktop session")
    . "`n", "*")
ExitApp(0)

WindowTextOf(hwnd) {
    textBuf := Buffer(512, 0)
    DllCall("GetWindowTextW", "Ptr", hwnd, "Ptr", textBuf, "Int", 256, "Int")
    return StrGet(textBuf, "UTF-16")
}

ClassNameOf(hwnd) {
    classBuf := Buffer(64, 0)
    DllCall("GetClassNameW", "Ptr", hwnd, "Ptr", classBuf, "Int", 32, "Int")
    return StrGet(classBuf, "UTF-16")
}

; Focus of a window that belongs to this process, whoever owns the foreground.
; GUITHREADINFO is cbSize, flags, hwndActive, hwndFocus, ...
FocusedChildOf(hwnd) {
    threadId := DllCall("GetWindowThreadProcessId", "Ptr", hwnd, "Ptr", 0, "UInt")
    info := Buffer(72, 0)
    NumPut("UInt", 72, info, 0)
    if !DllCall("GetGUIThreadInfo", "UInt", threadId, "Ptr", info)
        return 0
    return NumGet(info, 8 + A_PtrSize, "Ptr")
}

; Every Button in the dialog, ordered left to right.
DialogButtons(dialogHwnd) {
    found := []
    for control in WinGetControls("ahk_id " dialogHwnd) {
        controlHwnd := 0
        try controlHwnd := ControlGetHwnd(control, "ahk_id " dialogHwnd)
        if !controlHwnd || ClassNameOf(controlHwnd) != "Button"
            continue
        rect := Buffer(16, 0)
        DllCall("GetWindowRect", "Ptr", controlHwnd, "Ptr", rect, "Int")
        found.Push(Map(
            "hwnd", controlHwnd,
            "x", NumGet(rect, 0, "Int"),
            "text", WindowTextOf(controlHwnd)
        ))
    }
    Loop found.Length - 1 {
        Loop found.Length - A_Index {
            if found[A_Index]["x"] > found[A_Index + 1]["x"] {
                swap := found[A_Index]
                found[A_Index] := found[A_Index + 1]
                found[A_Index + 1] := swap
            }
        }
    }
    return found
}

; The dialog title is localised, so it cannot be used as a handle. Find the
; confirmation window of this very process instead: it is the AutoHotkey GUI
; that carries the confirm button.
FindDeleteDialog() {
    global confirmLabel
    thisProcess := DllCall("GetCurrentProcessId", "UInt")
    for hwnd in WinGetList("ahk_class AutoHotkeyGUI") {
        if (WinGetPID("ahk_id " hwnd) != thisProcess)
            continue
        for control in WinGetControls("ahk_id " hwnd) {
            controlHwnd := 0
            try controlHwnd := ControlGetHwnd(control, "ahk_id " hwnd)
            if controlHwnd && WindowTextOf(controlHwnd) == confirmLabel
                return hwnd
        }
    }
    return 0
}

; Find the dialog, record the default button, the focus and the left-to-right
; button order, then accept it with Space the way the user would.
ProbeDeleteDialog() {
    global deleteProbe

    dialogHwnd := FindDeleteDialog()
    if !dialogHwnd {
        if (++deleteProbe["attempts"] > 50)
            SetTimer(ProbeDeleteDialog, 0)
        return
    }

    SetTimer(ProbeDeleteDialog, 0)
    WinActivate("ahk_id " dialogHwnd)

    buttons := []
    focusedHwnd := 0
    loop 20 {
        buttons := DialogButtons(dialogHwnd)
        focusedHwnd := FocusedChildOf(dialogHwnd)
        if (focusedHwnd && buttons.Length >= 2)
            break
        Sleep(50)
    }
    deleteProbe["focusedHwnd"] := focusedHwnd
    if focusedHwnd
        deleteProbe["focused"] := WindowTextOf(focusedHwnd)

    if buttons.Length {
        order := ""
        for button in buttons
            order .= (order == "" ? "" : " | ") button["text"]
        deleteProbe["order"] := order
        deleteProbe["confirmHwnd"] := buttons[buttons.Length]["hwnd"]
    }

    ; DM_GETDEFID describes the default push button: LOWORD is the control id and
    ; a HIWORD of 0x534B (DC_HASDEFID) means one is set.
    response := DllCall("SendMessage", "Ptr", dialogHwnd, "UInt", 0x0400, "Ptr", 0, "Ptr", 0, "Ptr")
    if (((response >> 16) & 0xFFFF) == 0x534B)
        deleteProbe["defaultHwnd"] := DllCall("GetDlgItem", "Ptr", dialogHwnd, "Int", (response & 0xFFFF), "Ptr")

    Send("{Space}")
}
