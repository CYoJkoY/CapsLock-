#Requires AutoHotkey v2.0

; ---------------------------------------------------------------------------
; Shift layer indicator
;
; CapsLock + Shift raises a short top-edge progress bar. The bar is a visual
; hint only: the Shift shortcuts are genuine chords (CapsLock + Shift + W/S and
; their number-key aliases) that fire whether or not the bar is on screen, so
; the bar never gates the action and simply expires on its own after 2000ms.
; ---------------------------------------------------------------------------
ActivateShiftLayer(*) {
    if AppState.ShiftLayerTimer != ""
        SetTimer(AppState.ShiftLayerTimer, 0)

    duration := ShiftLayerToast.DefaultDuration
    AppState.ShiftLayerTimer := DeactivateShiftLayer
    SetTimer(AppState.ShiftLayerTimer, -duration)
    ShiftLayerToast.Show(duration, WinExist("A"))
}

DeactivateShiftLayer(*) {
    if AppState.ShiftLayerTimer != "" {
        SetTimer(AppState.ShiftLayerTimer, 0)
        AppState.ShiftLayerTimer := ""
    }

    ShiftLayerToast.Hide()
}

CopyAsPlainTextAndAddToHistory() {
    static tipNumber := 8
    static hideTip := () => ToolTip(,,, tipNumber)
    AppState.IgnoreNextClipChange := true
    try
        text := ClipboardHelper.CopyAsPlainText()
    finally
        AppState.IgnoreNextClipChange := false
    if text == ""
        return

    ToolTip(Lang("MSG_COPIED"),,, tipNumber)
    SetTimer(hideTip, -600)
    HistoryManager.Add(text, "Plain Text Copy")
}

ChangeCaseOfLastCopy() {
    source := (AppState.LastManualClipboard != "") ? AppState.LastManualClipboard : A_Clipboard
    if source == "" {
        ToolTip(Lang("MSG_NO_TEXT"))
        SetTimer(() => ToolTip(), -1500)
        return
    }
    if !RegExMatch(source, "[a-zA-Z]", &match) {
        ToolTip(Lang("MSG_NO_ENGLISH_LETTERS"))
        SetTimer(() => ToolTip(), -1500)
        return
    }
    firstChar := match[0]
    newText := (firstChar ~= "[A-Z]") ? StrLower(source) : StrUpper(source)
    prevCaps := GetKeyState("CapsLock", "T")
    if prevCaps
        SetCapsLockState("AlwaysOff")
    AppState.IgnoreNextClipChange := true
    A_Clipboard := newText
    Send("^v")
    Sleep(200)
    AppState.IgnoreNextClipChange := true
    A_Clipboard := source
    if prevCaps
        SetCapsLockState("AlwaysOn")
}

; --- CapsLock + W and CapsLock + S ----------------------------------------
;
; These are plain, unmodified bindings ("w", "8", ...), so they fire only for
; the bare CapsLock chord. Ctrl / Alt / Win combinations are not part of the
; layer and reach the active window natively (Ctrl + S saves, Ctrl + W closes a
; tab) without any forwarding.
;
;   CapsLock + W             maximize / restore
;   CapsLock + Shift + W     borderless fullscreen
;   CapsLock + S             minimize
;   CapsLock + Shift + S     hide to tray

AdjustOpacityShortcut(id, amount) {
    AdjustOpacity(amount)
    key := RegExReplace(HotkeyRegistry.GetSuffix(id), "^[\^!+#]+")
    if InStr(key, "Wheel") || KeyWait(key, "T0.3")
        return
    while WindowOpacityHotkeysAvailable() && HotkeyRegistry.IsHeld(id) {
        AdjustOpacity(amount > 0 ? 5 : -5)
        Sleep(50)
    }
}

ToggleGhostOpacity() {
    hwnd := WinExist("A")
    current := WinGetTransparent(hwnd)
    WinSetTransparent(current == "" || current == 255 ? 10 : 255, hwnd)
}

ToggleMaximizeActive() {
    if WinGetMinMax("A") == 1
        WinRestore("A")
    else
        WinMaximize("A")
}

MinimizeActive() {
    WinMinimize("A")
}

; Open the folder that holds the temporary files created by file workflows.
; The folder is created on demand and an OSD hint reports how many
; temporary files are currently waiting for cleanup.
OpenTempFolder() {
    dir := A_Temp
    if !DirExist(dir) {
        try
            DirCreate(dir)
        catch {
            ShowToolTip(Lang("MSG_TEMP_OPEN_FAIL"), 2500)
            return
        }
    }
    tempCount := 0
    loop files, dir "\ClipTemp_*", "F"
        tempCount++
    if !FocusExistingExplorerWindow(dir)
        Run('explore "' dir '"')
    if tempCount == 0
        ShowToolTip(Lang("MSG_TEMP_EMPTY"), 2000)
    else
        ShowToolTip(Lang("MSG_TEMP_OPENED", "", tempCount), 2000)
}

; Activate an already open Explorer window showing dir.
; Returns true when an existing window was focused.
FocusExistingExplorerWindow(dir) {
    SplitPath(dir, &folderName)
    try {
        for hwnd in WinGetList("ahk_class CabinetWClass") {
            try title := WinGetTitle("ahk_id " hwnd)
            catch
                continue
            if title != "" && (InStr(title, folderName) || InStr(title, dir)) {
                WinActivate("ahk_id " hwnd)
                return true
            }
        }
    } catch {
    }
    return false
}

ToggleAlwaysOnTopWithOSD() {
    hwnd := WinExist("A")
    if !hwnd
        return

    WinSetAlwaysOnTop(-1, "ahk_id " hwnd)
    isOnTop := PinIndicator.IsTopmost(hwnd)

    if isOnTop
        SoundHelper.PlayResource("SND_ON")
    else
        SoundHelper.PlayResource("SND_OFF")

    ; Keep the persistent pin badge in step with the style that was just
    ; applied. Refresh() also drops the badge when the window was unpinned.
    PinIndicator.Refresh(hwnd)
    OSD.ShowTopMostOSD(hwnd, isOnTop)
}

ParsePositiveInteger(text, &value) {
    value := 0
    text := Trim(String(text))
    if !RegExMatch(text, "^\d+$")
        return false
    try
        value := Integer(text)
    catch
        return false
    return value > 0
}

GetProcessIdentity(pid) {
    if !pid
        return ""
    handle := DllCall(
        "OpenProcess",
        "UInt", 0x1000,
        "Int", 0,
        "UInt", pid,
        "Ptr"
    )
    if !handle {
        handle := DllCall(
            "OpenProcess",
            "UInt", 0x0400,
            "Int", 0,
            "UInt", pid,
            "Ptr"
        )
    }
    if !handle
        return ""
    creationTime := Buffer(8, 0)
    exitTime := Buffer(8, 0)
    kernelTime := Buffer(8, 0)
    userTime := Buffer(8, 0)
    ok := DllCall(
        "GetProcessTimes",
        "Ptr", handle,
        "Ptr", creationTime.Ptr,
        "Ptr", exitTime.Ptr,
        "Ptr", kernelTime.Ptr,
        "Ptr", userTime.Ptr,
        "Int"
    )
    identity := ""
    if ok {
        high := NumGet(creationTime, 4, "UInt")
        low := NumGet(creationTime, 0, "UInt")
        identity := Format("{:08X}{:08X}", high, low)
    }
    DllCall("CloseHandle", "Ptr", handle)
    return identity
}

JumpToLine() {
    targetHwnd := WinExist("A")
    if !targetHwnd
        return
    targetControl := 0
    targetControlClass := ""
    try {
        targetControl := ControlGetFocus("ahk_id " targetHwnd)
        if targetControl
            targetControlClass := WinGetClass("ahk_id " targetControl)
    } catch {
        targetControl := 0
        targetControlClass := ""
    }
    result := DarkInputDialog.Show(
        Lang("GUI_GOTO_LINE_PROMPT", "Enter a positive line number:"),
        Lang("GUI_GOTO_LINE_TITLE", "Jump to line")
    )
    if result.Result != "OK"
        return
    lineNumber := 0
    if !ParsePositiveInteger(result.Value, &lineNumber) {
        ShowToolTip(
            Lang("MSG_INVALID_LINE", "Please enter a positive integer line number."),
            1800
        )
        return
    }
    if !WinExist("ahk_id " targetHwnd) {
        ShowToolTip(
            Lang("MSG_TARGET_WINDOW_GONE", "The target window is no longer available."),
            1800
        )
        return
    }
    try {
        WinActivate("ahk_id " targetHwnd)
        if !WinWaitActive("ahk_id " targetHwnd, , 1)
            throw Error("Target window could not be activated.")
        if targetControl
            && WinExist("ahk_id " targetControl)
            && IsTextInputControlClass(targetControlClass) {
            try ControlFocus(targetControl, "ahk_id " targetHwnd)
            catch
                targetControl := 0
        }
        Sleep(120)
        SendEvent("^g")
        Sleep(180)
        SendText(String(lineNumber))
        SendEvent("{Enter}")
    } catch {
        ShowToolTip(
            Lang("MSG_TARGET_WINDOW_GONE", "The target window is no longer available."),
            1800
        )
    }
}

IsTextInputControlClass(controlClass) {
    if controlClass == ""
        return false
    normalized := StrLower(controlClass)
    for knownClass in AppState.TextInputControls {
        if normalized == StrLower(knownClass)
            return true
    }
    return false
}

; Emergency recovery for a black or unresponsive desktop shell: force-close
; explorer.exe and start it again without any confirmation. It also starts
; Explorer when nothing is running, and repeated presses (keyboard auto-repeat)
; are ignored so a held key cannot restart it over and over.
RestartExplorer(*) {
    static busy := false
    static lastRun := 0
    if busy
        return
    if A_TickCount - lastRun < 700
        return
    lastRun := A_TickCount
    busy := true
    try {
        if ProcessExist("explorer.exe") {
            try
                RunWait(A_WinDir "\System32\taskkill.exe /F /IM explorer.exe", , "Hide")
            catch {
            }
            if ProcessExist("explorer.exe") && !ProcessWaitClose("explorer.exe", 2) {
                ShowToolTip(
                    Lang(
                        "MSG_PROCESS_CLOSE_FAILED",
                        "The process could not be terminated. It may be protected or access is denied."
                    ),
                    2500
                )
            }
        }
        try
            Run("explorer.exe")
        catch as caughtError
            ShowToolTip(caughtError.Message, 2200)
    } finally {
        busy := false
    }
}

TerminateProcessByPid() {
    result := DarkInputDialog.Show(
        Lang("GUI_KILL_PROCESS_PROMPT", "Enter a positive process ID (PID):"),
        Lang("GUI_KILL_PROCESS_TITLE", "Terminate process")
    )
    if result.Result != "OK"
        return
    pid := 0
    if !ParsePositiveInteger(result.Value, &pid) {
        ShowToolTip(
            Lang("MSG_INVALID_PID", "Please enter a positive integer PID."),
            1800
        )
        return
    }
    if ProcessExist(pid) != pid {
        ShowToolTip(
            Lang("MSG_PROCESS_NOT_FOUND", "The specified process no longer exists."),
            1800
        )
        return
    }
    processName := ""
    try
        processName := ProcessGetName(pid)
    catch
        processName := Lang("MSG_UNKNOWN_PROCESS", "Unknown process")
    if processName == ""
        processName := Lang("MSG_UNKNOWN_PROCESS", "Unknown process")
    originalIdentity := GetProcessIdentity(pid)
    if originalIdentity == "" {
        ShowToolTip(
            Lang(
                "MSG_PROCESS_QUERY_FAILED",
                "The process could not be queried. It may be protected or access is denied."
            ),
            2500
        )
        return
    }
    answer := WabiMessageBox(
        Lang(
            "CONFIRM_KILL_PROCESS",
            "Force-terminate this process?\nPID: {1}\nProcess: {2}\nUnsaved data may be lost.",
            pid,
            processName
        ),
        Lang("GUI_KILL_PROCESS_TITLE", "Terminate process"),
        "YesNo Icon!"
    )
    if answer != "Yes"
        return
    if ProcessExist(pid) != pid {
        ShowToolTip(
            Lang("MSG_PROCESS_NOT_FOUND", "The specified process no longer exists."),
            1800
        )
        return
    }
    currentIdentity := GetProcessIdentity(pid)
    if currentIdentity == "" || currentIdentity != originalIdentity {
        ShowToolTip(
            Lang(
                "MSG_PROCESS_CHANGED",
                "The process changed before termination. No action was taken."
            ),
            2200
        )
        return
    }
    closeSucceeded := false
    try
        closeSucceeded := ProcessClose(pid) == pid
    catch {
        closeSucceeded := false
    }
    if !closeSucceeded {
        fallbackIdentity := GetProcessIdentity(pid)
        if fallbackIdentity == "" || fallbackIdentity != originalIdentity {
            ShowToolTip(
                Lang(
                    "MSG_PROCESS_CHANGED",
                    "The process changed before termination. No action was taken."
                ),
                2200
            )
            return
        }
        try
            RunWait("taskkill.exe /F /PID " pid, , "Hide")
        catch {
        }
    }
    if ProcessWaitClose(pid, 2) != 0 {
        fallbackIdentity := GetProcessIdentity(pid)
        if fallbackIdentity == "" || fallbackIdentity != originalIdentity {
            ShowToolTip(
                Lang(
                    "MSG_PROCESS_CHANGED",
                    "The process changed before termination. No action was taken."
                ),
                2200
            )
            return
        }
        try
            RunWait("taskkill.exe /F /PID " pid, , "Hide")
        catch {
        }
        if ProcessWaitClose(pid, 2) != 0 {
            ShowToolTip(
                Lang(
                    "MSG_PROCESS_CLOSE_FAILED",
                    "The process could not be terminated. It may be protected or access is denied."
                ),
                2500
            )
            return
        }
    }
    ShowToolTip(
        Lang(
            "MSG_PROCESS_TERMINATED",
            "Process {1} ({2}) was terminated.",
            pid,
            processName
        ),
        2000
    )
}
