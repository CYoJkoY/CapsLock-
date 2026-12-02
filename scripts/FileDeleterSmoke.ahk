#Requires AutoHotkey v2.0
#SingleInstance Force

; Exercise the parts of permanent deletion that a syntax check cannot cover:
; enumerating a shell collection the way GetSelectedFiles does, the actual
; IFileOperation delete path, and the flags that keep items out of the
; Recycle Bin. Only files this script creates are ever deleted.
Lang(key, default := "", params*) {
    return default != "" ? default : key
}

ShowToolTip(*) {
}

; IsFileBrowserActive() reuses the application-wide text-input list, so the
; smoke test provides the same lookup without pulling in the whole app.
class AppState {
    static TextInputControls := ["Edit", "RichEdit", "RichEdit20W", "Scintilla"]
}

class Theme {
    static Text := "EDEAE2"
    static Control := "25272D"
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

class ThemeHelper {
    static StyleGui(*) {
    }

    static AddTitle(gui, text, width := 0) {
        return gui.Add("Text", "", text)
    }

    static AddButton(gui, options, text, style := "") {
        return gui.Add("Button", options, text)
    }

    static ApplyWindowTheme(*) {
    }

    static _SetWindowTheme(*) {
    }

    static ThemeClass(name) {
        return name
    }
}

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
tempDir := A_Temp "\CapsLockDeleteSmoke_" A_TickCount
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
        Fail("IFileOperation left a file behind: " path)
if !result
    Fail("DeletePaths reported failure after a successful deletion (GetAnyOperationsAborted slot)")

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
treeDir := A_Temp "\CapsLockDeleteSmokeTree_" A_TickCount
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
linkTarget := A_Temp "\CapsLockDeleteSmokeTarget_" A_TickCount
DirCreate(linkTarget)
FileAppend("keep", linkTarget "\keep.txt")
linkPath := A_Temp "\CapsLockDeleteSmokeLink_" A_TickCount
RunWait(A_ComSpec ' /c mklink /J "' linkPath '" "' linkTarget '"', , "Hide")
if DirExist(linkPath) {
    if !FileDeleter.DeletePaths([linkPath])
        Fail("DeletePaths failed on a junction")
    if DirExist(linkPath)
        Fail("the junction itself was not removed")
    if !FileExist(linkTarget "\keep.txt")
        Fail("deleting a junction removed its target contents")
}
try DirDelete(linkTarget, true)

; 9) Paths that must never be accepted: relative names and volume roots.
if FileDeleter.DeletePaths([SubStr(A_ScriptDir, 1, 2) "\"])
    Fail("DeletePaths accepted a volume root")

; 10) A file held open without delete sharing cannot be removed; the failure
;     must be reported instead of being swallowed.
lockedPath := A_Temp "\CapsLockDeleteSmokeLocked_" A_TickCount ".txt"
FileAppend("smoke", lockedPath)
lockedHandle := DllCall("CreateFileW", "WStr", lockedPath, "UInt", 0x80000000,
    "UInt", 0, "Ptr", 0, "UInt", 3, "UInt", 0, "Ptr", 0, "Ptr")
lockedResult := FileDeleter.DeletePaths([lockedPath])
if (lockedHandle != -1)
    DllCall("CloseHandle", "Ptr", lockedHandle)
if lockedResult
    Fail("DeletePaths reported success for a file locked without delete sharing")
try FileDelete(lockedPath)

; 11) The confirmation dialog is what stands between Shift+D and the actual
;     deletion, so its default focus is part of the feature: Space has to mean
;     "delete", not "cancel". Show the real dialog, read the focused control,
;     and press Space the way the user would.
deleteProbe := Map("focused", "", "order", "", "attempts", 0)
SetTimer(ProbeDeleteDialog, 100)
confirmedBySpace := FileDeleter._ConfirmPaths(["C:\temp\one.txt", "C:\temp\two.txt"])
SetTimer(ProbeDeleteDialog, 0)

if !confirmedBySpace
    Fail("Space on the delete dialog did not confirm the deletion")
if deleteProbe["focused"] != "FILE_DELETE_CONFIRM"
    Fail("the delete dialog focused '" deleteProbe["focused"] "' instead of the confirm button")
if deleteProbe["order"] != "GUI_CANCEL | FILE_DELETE_CONFIRM"
    Fail("unexpected delete dialog button order: " deleteProbe["order"])

FileAppend("PASS: permanent delete, flags, and COM enumeration checks succeeded`n", "*")
ExitApp(0)

; Find the dialog, record which control owns the focus and the left-to-right
; button order, then accept it with Space.
ProbeDeleteDialog() {
    global deleteProbe

    dialogHwnd := WinExist("GUI_FILE_DELETE_TITLE")
    if !dialogHwnd {
        if (++deleteProbe["attempts"] > 50)
            SetTimer(ProbeDeleteDialog, 0)
        return
    }

    SetTimer(ProbeDeleteDialog, 0)
    WinActivate("ahk_id " dialogHwnd)
    Sleep(200)

    focused := 0
    try focused := ControlGetFocus("ahk_id " dialogHwnd)
    focusedHwnd := 0
    try {
        focusedHwnd := IsInteger(focused)
            ? Integer(focused)
            : ControlGetHwnd(String(focused), "ahk_id " dialogHwnd)
    }
    ; ControlGetFocus is unreliable while another thread owns the foreground, so
    ; fall back to GetFocus: the dialog lives in this script's own thread, and the
    ; timer shares that thread, so it reports the focused child directly.
    if !focusedHwnd
        try focusedHwnd := DllCall("GetFocus", "Ptr")
    if focusedHwnd && DllCall("GetAncestor", "Ptr", focusedHwnd, "UInt", 2, "Ptr") != dialogHwnd
        focusedHwnd := 0
    if focusedHwnd {
        ; Not named "buffer": AutoHotkey variable names are case-insensitive, so a
        ; local of that name would shadow the Buffer class used right below.
        textBuf := Buffer(512, 0)
        DllCall("GetWindowTextW", "Ptr", focusedHwnd, "Ptr", textBuf, "Int", 256, "Int")
        deleteProbe["focused"] := StrGet(textBuf, "UTF-16")
    }

    buttons := []
    for control in WinGetControls("ahk_id " dialogHwnd) {
        try classNN := ControlGetClassNN(control, "ahk_id " dialogHwnd)
        catch
            continue
        if SubStr(classNN, 1, 6) != "Button"
            continue
        rect := Buffer(16, 0)
        DllCall("GetWindowRect", "Ptr", ControlGetHwnd(control, "ahk_id " dialogHwnd), "Ptr", rect, "Int")
        buttons.Push(Map(
            "x", NumGet(rect, 0, "Int"),
            "text", ControlGetText(control, "ahk_id " dialogHwnd)
        ))
    }
    if buttons.Length > 1 {
        Loop buttons.Length - 1 {
            Loop buttons.Length - A_Index {
                if buttons[A_Index]["x"] > buttons[A_Index + 1]["x"] {
                    swap := buttons[A_Index]
                    buttons[A_Index] := buttons[A_Index + 1]
                    buttons[A_Index + 1] := swap
                }
            }
        }
    }
    if buttons.Length {
        order := ""
        for button in buttons
            order .= (order == "" ? "" : " | ") button["text"]
        deleteProbe["order"] := order
    }

    Send("{Space}")
}
