#Requires AutoHotkey v2.0

PasteAsPlainText(content, tooltipMsg := "", targetHwnd := 0) {
    pasted := PasteClipboardPayload((*) => WritePasteText(content), targetHwnd)
    if pasted && tooltipMsg != ""
        ShowToolTip(tooltipMsg, 2000)
    else if !pasted
        ShowToolTip(Lang("MSG_TARGET_WINDOW_GONE"), 1800)
    return pasted
}

PasteImagesAsPdf(paths) {
    pdfPath := ProcessImagePathsToPDF(paths)

    if pdfPath == "" {
        ShowToolTip(Lang("MSG_IMAGE_PDF_FAIL"), 2000)
        return
    }

    try
        return PasteFile(pdfPath, "pdf")
    finally
        CleanupManager.ScheduleDeletion(pdfPath)
}

PasteSingleFile(historyItem, activate := true) {
    textToPaste := historyItem["text"]

    info := PathDetector.Classify(textToPaste)
    if info.type == "ignored" {
        ShowToolTip(Lang("MSG_FILE_IGNORED"), 1500)
        return
    }

    if info.type == "image" {
        PasteImagesAsPdf(info.files)
        return
    }

    _PasteTempWithSourceHeader(
        _GetHistorySourceInfo(historyItem),
        textToPaste,
        Lang("MSG_PASTE_FILE_TYPE", "", "text")
    )
}

PasteAsMultipleFiles(textArray) {
    tempFiles := []

    try {
        for item in textArray {
            if Type(item) == "Map" {
                textToWrite := item["text"]
                sourceInfo := _GetHistorySourceInfo(item)
            } else {
                textToWrite := item
                sourceInfo := _GetNowSourceInfo()
            }

            full := "; " sourceInfo "`n`n" textToWrite
            tempFile := AppState.NextTempFile("ClipTemp", "txt")
            tempFiles.Push(tempFile)
            FileAppend(full, tempFile, "UTF-8")
        }
    } catch {
        for filePath in tempFiles
            try FileDelete(filePath)
        ShowToolTip(Lang("MSG_TEMP_WRITE_FAILED"), 2000)
        return false
    }

    if tempFiles.Length == 0
        return

    try
        pasted := PasteClipboardPayload((*) => ClipboardHelper.SetClipboardFiles(tempFiles))
    finally {
        for filePath in tempFiles
            CleanupManager.ScheduleDeletion(filePath)
    }
    if !pasted
        ShowToolTip(Lang("MSG_TARGET_WINDOW_GONE"), 1800)
    return pasted
}

PastePlainTextWithSource(historyItem) {
    _PasteTempWithSourceHeader(
        _GetHistorySourceInfo(historyItem),
        historyItem["text"]
    )
}

HandlePlainText(historyItem) {
    _PasteTextWithSourceHeader(
        _GetHistorySourceInfo(historyItem),
        historyItem["text"],
        Lang("MSG_PASTE_FILE_TYPE", "", "text")
    )
}

PasteAsFile(historyItem, pathInfo?) {
    if !IsSet(pathInfo)
        pathInfo := PathDetector.Classify(historyItem["text"])
    if pathInfo.type == "image" {
        PasteImagesAsPdf(pathInfo.files)
        return
    }
    if pathInfo.type == "ignored" {
        ShowToolTip(Lang("MSG_ALL_PATHS_IGNORED"), 1500)
        return
    }
    if pathInfo.type == "plain" || pathInfo.type == "empty" {
        if AppState.PasteMode == 2
            HandlePlainText(historyItem)
        else
            PastePlainTextWithSource(historyItem)
        return
    }

    sourceInfo := _GetHistorySourceInfo(historyItem)
    validFiles := pathInfo.files
    validFolders := pathInfo.folders
    asText := AppState.PasteMode == 2
    if pathInfo.type == "file" && validFiles.Length == 1 {
        message := Lang("MSG_PASTE_FILE_TYPE", "", "text")
        if !asText
            return _PasteTempWithSourceHeader(sourceInfo, validFiles[1], message)
        content := FileHelper.ReadFileContentSafe(validFiles[1], &failed)
    } else {
        allFiles := validFolders.Length ? _CollectAllFiles(validFiles, validFolders) : validFiles
        if !allFiles.Length {
            ShowToolTip(Lang("MSG_FOLDER_EMPTY_OR_IGNORED"), 1500)
            return
        }
        content := FileHelper.MergeFilteredFiles(allFiles, &failed)
        switch pathInfo.type {
            case "file": message := Lang("MSG_PASTE_FILES", "", validFiles.Length)
            case "folder": message := asText ? Lang("MSG_PASTE_FOLDERS", "", validFolders.Length) : Lang("MSG_FOLDER_MERGED")
            case "mixed": message := Lang("MSG_PASTE_MIXED", "", validFiles.Length, validFolders.Length)
        }
    }
    if content == "" {
        ShowToolTip(Lang(failed ? "MSG_FILE_READ_FAILED" : "MSG_FILES_EMPTY"), 2000)
        return
    }
    if failed
        message := Lang("MSG_FILES_SKIPPED", "", failed)
    if asText
        _PasteTextWithSourceHeader(sourceInfo, content, message)
    else
        _PasteTempWithSourceHeader(sourceInfo, content, message)
}

_GetHistorySourceInfo(historyItem) {
    return "Copied from: " historyItem["source"] " (at " historyItem["time"] ")"
}

_GetNowSourceInfo() {
    return "Source: (Pasted from History) | Time: " FormatTime(, "yyyy-MM-dd HH:mm:ss")
}

_PasteTextWithSourceHeader(sourceInfo, content, tooltipMsg := "") {
    PasteAsPlainText("; " sourceInfo "`n`n" content, tooltipMsg)
}

_PasteTempWithSourceHeader(sourceInfo, content, tooltipMsg := "") {
    PasteTempText("; " sourceInfo "`n`n" content, tooltipMsg)
}

; Collect all files from a mix of individual files and folders.
; FileHelper.CollectFilesFromFolder() already applies ShouldIgnore internally,
; so we skip redundant ShouldIgnore checks on collected files.
_CollectAllFiles(files, folders) {
    allFiles := files.Clone()
    for folder in folders
        FileHelper.CollectFilesFromFolder(folder, true, allFiles)

    return allFiles
}
