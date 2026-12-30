#Requires AutoHotkey v2.0

PasteFile(filePath, fileType := "auto") {
    attrs := FileExist(filePath)
    if !attrs || InStr(attrs, "D") {
        ShowToolTip(Lang("MSG_NO_FILES_FOUND"), 2000)
        return false
    }

    if fileType == "auto"
        fileType := GetFileType(filePath)

    if fileType != "text" {
        pasted := PasteClipboardPayload((*) => ClipboardHelper.SetClipboardFile(filePath))
        if !pasted
            ShowToolTip(Lang("MSG_TARGET_WINDOW_GONE"), 1800)
        return pasted
    } else {
        sourceInfo := "Copied from: File | Time: " FormatTime(, "yyyy-MM-dd HH:mm:ss")
        try content := FileRead(filePath, "UTF-8")
        catch {
            ShowToolTip(Lang("MSG_FILE_READ_FAILED"), 2000)
            return false
        }
        if content == "" {
            ShowToolTip(Lang("MSG_FILES_EMPTY"), 2000)
            return false
        }

        return PasteTempText("; " sourceInfo "`n`n" content, Lang("MSG_PASTE_FILE_TYPE", "", fileType))
    }

}

ActivateAndPaste(targetHwnd, sequence, activate) {
    activeHwnd := WinExist("A")

    try {
        if activeHwnd != targetHwnd {
            if !activate
                return false
            WinActivate("ahk_id " targetHwnd)
            if !WinWaitActive("ahk_id " targetHwnd, , 2)
                return false
        }
        Sleep(60)
        if !WinActive("ahk_id " targetHwnd) || sequence != AppState.ClipboardSequence()
            return false
        Send("^v")
        Sleep(300)
        return true
    } catch {
        return false
    }
}

PasteClipboardPayload(writeClipboard, targetHwnd := 0, activate := true) {
    if !targetHwnd && activate
        targetHwnd := AppState.TargetWindow
    if AppState.Pasting || AppState.CopyingPlainText || !targetHwnd || !WinExist("ahk_id " targetHwnd) || WindowIsOwnProcess(targetHwnd)
        return false
    AppState.Pasting := true
    sequence := 0
    try {
        before := AppState.ClipboardSequence()
        backup := ClipboardAll()
        if before != AppState.ClipboardSequence()
            return false
        previousInternal := AppState.InternalClipboardSequence
        try {
            written := writeClipboard.Call()
        } finally {
            if AppState.InternalClipboardSequence != previousInternal
                sequence := AppState.InternalClipboardSequence
        }
        if !written || !sequence || sequence == before || sequence != AppState.ClipboardSequence()
            return false
        return ActivateAndPaste(targetHwnd, sequence, activate)
    } catch {
        return false
    } finally {
        try {
            if sequence && sequence != before && sequence == AppState.ClipboardSequence()
                AppState.WriteClipboard(backup)
        }
        AppState.Pasting := false
    }
}

WritePasteText(content) {
    if content == ""
        return false
    return AppState.WriteClipboard(content)
}

GetFileType(filePath) {
    SplitPath(filePath, , , &ext)
    ext := StrLower(ext)

    if ext == "pdf"
        return "pdf"

    for fmt in AppState.TextFormats
        if ext == fmt
            return "text"

    for fmt in AppState.ImageFormats
        if ext == fmt
            return "image"

    return "unknown"
}
