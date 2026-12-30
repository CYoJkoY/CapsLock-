#Requires AutoHotkey v2.0

ProcessImagePathsToPDF(paths) {
    exe := Trim(AppState.ImageMagickExe)
    if (exe == "" || !FileExist(exe)) {
        WabiMessageBox(Lang("MSG_IMAGEMAGICK_ERROR", "", "ImageMagick executable is not configured or no longer exists."), Lang(
            "MSG_ERROR"), "Iconx")
        return ""
    }

    if (paths.Length == 0) {
        ShowToolTip(Lang("MSG_NO_IMAGE_FILES", "No image files were found in the clipboard."), 2000)
        return ""
    }

    outputPdf := AppState.NextTempFile("ClipTemp", "pdf")
    logFile := AppState.NextTempFile("CapsLock_ImageMagick", "log")
    progressGui := Gui("+AlwaysOnTop -Caption +ToolWindow +Border")
    ThemeHelper.StyleGui(progressGui)
    ThemeHelper.AddTitle(progressGui, Lang("MSG_PROCESSING_TITLE", "Creating PDF"), 360)
    ThemeHelper.AddSubtitle(progressGui, Lang("MSG_PROCESSING_SUBTITLE", "Please wait..."), 360)
    progressGui.Add("Text", "x16 y+8 w340 center c" Theme.TextSecondary, Lang("MSG_PROCESSING_WAIT",
        "Processing images..."))
    ThemeHelper.ApplyWindowTheme(progressGui.Hwnd)
    progressGui.Show("AutoSize Center")

    errorText := ""
    success := false
    try {
        success := _RunImageMagickPdf(exe, paths, outputPdf, logFile)
        if !success {
            try if FileExist(logFile)
                errorText := FileRead(logFile, "UTF-8")
            if _IsImageMagickPdfPolicyError(errorText) {
                if _EnableUserPdfWritePolicy() {
                    success := _RunImageMagickPdf(exe, paths, outputPdf, logFile)
                    try if FileExist(logFile)
                        errorText := FileRead(logFile, "UTF-8")
                }
            }
        }
    } catch as err {
        success := false
        errorText := err.Message
    } finally {
        try progressGui.Destroy()
        try FileDelete(logFile)
    }

    if !success {
        if FileExist(outputPdf)
            try FileDelete(outputPdf)

        detail := _TrimExternalError(errorText)
        if detail != "" {
            WabiMessageBox(
                Lang("MSG_IMAGEMAGICK_FAILED_DETAIL", "",
                    "ImageMagick could not create the PDF.`n`n{1}`n`nCheck the ImageMagick installation and PDF security policy.",
                    detail),
                Lang("MSG_ERROR", "ImageMagick Error"),
                "Iconx"
            )
        } else {
            WabiMessageBox(
                Lang("MSG_IMAGEMAGICK_FAILED",
                    "ImageMagick could not create the PDF. Check the selected executable and its PDF support."),
                Lang("MSG_ERROR", "ImageMagick Error"),
                "Iconx"
            )
        }
        return ""
    }

    if !FileExist(outputPdf) {
        WabiMessageBox(Lang("MSG_PDF_IM_NO_OUTPUT", "ImageMagick finished without creating the PDF output."), Lang("MSG_ERROR"),
        "Iconx")
        return ""
    }

    try {
        if FileGetSize(outputPdf) <= 0 {
            FileDelete(outputPdf)
            WabiMessageBox(Lang("MSG_PDF_IM_EMPTY_OUTPUT", "ImageMagick created an empty PDF output."), Lang("MSG_ERROR"),
            "Iconx")
            return ""
        }
    } catch as err {
        try FileDelete(outputPdf)
        WabiMessageBox(Lang("MSG_PDF_IM_EXCEPTION", "", err.Message), Lang("MSG_ERROR"), "Iconx")
        return ""
    }

    ShowToolTip(Lang("MSG_IMAGE_PDF_SUCCESS", "Images converted to PDF."), 2000)
    return outputPdf
}

_RunImageMagickPdf(exe, paths, outputPdf, logFile) {
    try if FileExist(logFile)
        FileDelete(logFile)

    pathArgs := ""
    for path in paths
        pathArgs .= '"' path '" '

    ; ImageMagick parses operators in CLI order, and -auto-orient is a
    ; setting that requires an image in the current sequence. Passing it
    ; before the inputs fails with "no images found for operation
    ; -auto-orient", so the sources come first and the settings follow.
    commandLine := '"' exe '" ' . pathArgs . '-auto-orient -density 150 -quality 95 "' outputPdf '"'

    batchPath := AppState.NextTempFile("CapsLock_ImageMagick", "cmd")
    batch := "@echo off`r`n@chcp 65001 >nul`r`n"
    batch .= StrReplace(commandLine ' > "' logFile '" 2>&1', "%", "%%") "`r`n"
    batch .= "exit /b %errorlevel%`r`n"

    try {
        FileAppend(batch, batchPath, "UTF-8-RAW")
        exitCode := RunWait('"' A_ComSpec '" /d /v:off /c ""' batchPath '""', , "Hide")
    } finally {
        try FileDelete(batchPath)
    }

    return exitCode == 0 && FileExist(outputPdf) && FileGetSize(outputPdf) > 0
}

_IsImageMagickPdfPolicyError(errorText) {
    if (errorText == "")
        return false
    normalized := StrLower(errorText)
    return InStr(normalized, "security policy") && InStr(normalized, "pdf")
}

_EnableUserPdfWritePolicy() {
    try {
        userProfile := EnvGet("USERPROFILE")
        if (userProfile == "")
            return false

        configDir := userProfile "\.config\ImageMagick"
        policyPath := configDir "\policy.xml"
        backupPath := policyPath ".capslock-backup"
        DirCreate(configDir)

        if FileExist(policyPath) {
            content := FileRead(policyPath, "UTF-8")
            if !FileExist(backupPath)
                FileCopy(policyPath, backupPath, false)
        } else {
            quote := Chr(34)
            content := "<?xml version=" quote "1.0" quote " encoding=" quote "UTF-8" quote "?>`r`n<policymap>`r`n</policymap>`r`n"
        }

        if InStr(content, "CapsLock- PDF write access")
            return true

        quote := Chr(34)
        insertion := "  <!-- CapsLock- PDF write access: required for image-to-PDF conversion. -->`r`n"
            . "  <policy domain=" quote "module" quote " rights=" quote "write" quote " pattern=" quote "PDF" quote " />`r`n"
            . "  <policy domain=" quote "coder" quote " rights=" quote "write" quote " pattern=" quote "PDF" quote " />`r`n"

        closeTag := "</policymap>"
        closePos := InStr(content, closeTag)
        if !closePos
            return false

        newContent := SubStr(content, 1, closePos - 1) . insertion . SubStr(content, closePos)
        FileDelete(policyPath)
        FileAppend(newContent, policyPath, "UTF-8")
        return true
    } catch {
        return false
    }
}

_TrimExternalError(text) {
    text := Trim(text)
    if (text == "")
        return ""

    lines := StrSplit(text, "`n", "`r")
    result := ""
    count := 0
    for line in lines {
        line := Trim(line)
        if (line == "")
            continue
        if result != ""
            result .= "`n"
        result .= line
        count++
        if count >= 8
            break
    }
    return result
}
