#Requires AutoHotkey v2.0

; Resolve the real source window of the clipboard text.
; History already stores the window title captured at copy
; time, so prefer a history match first.
; Fall back to the current active window title otherwise.
_ResolveClipboardSource(text) {
    ; Only scan recent entries to keep the lookup fast
    scanCount := Min(AppState.History.Length, 20)
    loop scanCount {
        item := AppState.History[A_Index]
        if item["text"] == text
            return item["source"]
    }
    try {
        sourceTitle := WinGetTitle("A")
    } catch {
        sourceTitle := "Unknown Window"
    }
    return sourceTitle != "" ? sourceTitle : "Unknown Window"
}

PasteWithCurrentMode() {
    CapturePasteTarget()

    try target := ClipWait(1) ? A_Clipboard : ""
    catch
        target := ""
    pathInfo := PathDetector.Classify(target)
    if pathInfo.type == "empty" {
        ShowToolTip(Lang("MSG_CLIPBOARD_EMPTY"), 2000)
        return
    }
    if pathInfo.type == "plain" && AppState.PasteMode != 2 && _PasteTargetIsTextInput() {
        PasteAsPlainText(target, Lang("MSG_PASTE_FALLBACK_TEXT"))
        return
    }

    item := Map(
        "text", target,
        "source", _ResolveClipboardSource(target),
        "time", FormatTime(, "yyyy-MM-dd HH:mm:ss")
    )

    if pathInfo.type == "plain" && AppState.PasteMode != 2
        PasteTempText("; " _GetHistorySourceInfo(item) "`n`n" target, Lang("MSG_PASTE_AS_FILE"))
    else
        PasteAsFile(item, pathInfo)
}

; Heuristic for "this target cannot receive a file drop".
; A CF_HDROP paste is silently ignored by plain text controls (Notepad,
; classic edit fields, ...), so those targets get a text paste instead.
_PasteTargetIsTextInput() {
    try
        classNN := ControlGetFocus("A")
    catch
        return false

    if classNN == ""
        return false

    className := RegExReplace(classNN, "\d+$")

    for name in AppState.TextInputControls {
        if className == name
            return true
    }

    return false
}
