#Requires AutoHotkey v2.0
#SingleInstance Off

#Include "..\Config\Globals.ahk"
#Include "..\Core\FileOperations.ahk"
#Include "..\Core\FileValidation.ahk"
#Include "..\Core\Cleanup.ahk"
#Include "..\Core\Clipboard.ahk"
#Include "..\History\HistoryPaste.ahk"

Clamp(val, min, max) => val < min ? min : (val > max ? max : val)
Join(parts, separator := " ") {
    result := ""
    for index, part in parts
        result .= (index == 1 ? "" : separator) part
    return result
}
Lang(key, default := "", params*) => key (params.Length ? ":" params[1] : "")
ShowToolTip(message, *) {
    global globalMessage
    globalMessage := message
}
ProcessImagePathsToPDF(*) => ""
PasteFile(*) => false
WritePasteText(content) {
    global globalContent
    globalContent := content
    return true
}
PasteClipboardPayload(write, *) => write.Call()
PasteTempText(content, message) {
    global globalContent, globalMessage
    globalContent := content
    globalMessage := message
    return true
}

global globalContent := "", globalMessage := ""

Check(condition, message) {
    if !condition
        throw Error(message, -1)
}

exitCode := 0
testRoot := A_Temp "\CapsLockPathCleanup_" DllCall("GetCurrentProcessId", "UInt") "_" A_TickCount
createdPaths := []
DirCreate(testRoot)

MakeFile(name, content := "sample") {
    global testRoot, createdPaths
    path := testRoot "\" name
    FileAppend(content, path, "UTF-8")
    createdPaths.Push(path)
    return path
}

MakeTempFile(content := "temporary") {
    global createdPaths
    path := AppState.NextTempFile("ClipTemp", "txt")
    FileAppend(content, path, "UTF-8")
    createdPaths.Push(path)
    return path
}

ResetCleanup(mode := 1) {
    CleanupManager._StopTimer()
    CleanupManager._pending.Clear()
    AppState.DeleteMode := mode
    AppState.DeleteDelay := 1
    AppState.CleanupInterval := 30
}

try {
    Check(PathDetector.Classify("").type == "empty", "blank text must be empty")
    Check(PathDetector.Classify("ordinary text").type == "plain", "ordinary text must remain plain")

    fileA := MakeFile("alpha.txt")
    fileB := MakeFile("beta.txt")
    imageA := MakeFile("图像.png")
    imageB := MakeFile("photo.JPG")
    folder := testRoot "\文件夹"
    DirCreate(folder)

    single := PathDetector.Classify(fileA)
    Check(single.type == "file" && single.files.Length == 1 && single.files[1] == fileA,
        "single file classification failed")
    quoted := PathDetector.Classify('"' imageA '"')
    Check(quoted.type == "image" && quoted.files[1] == imageA, "quoted Unicode image path failed")
    multiple := PathDetector.Classify(fileA "`n" fileB)
    Check(multiple.type == "file" && multiple.files.Length == 2, "multiple files were not retained")
    mixed := PathDetector.Classify(fileA "`n" folder)
    Check(mixed.type == "mixed" && mixed.files.Length == 1 && mixed.folders.Length == 1,
        "folder and file mixture was not retained")
    Check(PathDetector.Classify(imageA "`n" imageB).type == "image", "all-image set was not detected")
    Check(PathDetector.Classify(fileA "`nordinary text").type == "plain",
        "ordinary text mixed with a path must remain plain")
    Check(PathDetector.Classify(fileA "`n" testRoot "\*.txt").type == "plain",
        "wildcard paths must not be treated as files")

    AppState.IgnorePatterns := ["ignored.txt"]
    FileHelper._regexReady := false
    ignored := MakeFile("ignored.txt")
    Check(PathDetector.Classify(ignored).type == "ignored", "ignored file was not filtered")
    AppState.IgnorePatterns := []
    FileHelper._regexReady := false

    unicode := MakeFile("中文 文本.txt", "第一行`r`n第二行")
    blank := MakeFile("empty.txt", "")
    missing := MakeFile("missing.txt")
    info := PathDetector.Classify(missing "`r`n" blank "`r`n" unicode)
    FileDelete(missing)
    item := Map("text", unicode, "source", "test", "time", "now")
    for mode in [1, 2] {
        AppState.PasteMode := mode
        globalContent := "", globalMessage := ""
        PasteAsFile(item, info)
        Check(InStr(globalContent, "第一行`r`n第二行") && !InStr(globalContent, "ERROR")
            && !InStr(globalContent, blank) && !InStr(globalContent, missing), "bad content in partial batch")
        Check(globalMessage == "MSG_FILES_SKIPPED:1", "missing file was not reported")
        PasteAsFile(item, PathDetector.Classify(unicode))
        Check(InStr(globalContent, mode == 1 ? unicode : "第一行"), "single-file paste mode changed")
    }
    globalContent := ""
    PasteAsFile(item, PathDetector.Classify(blank))
    Check(globalContent == "" && globalMessage == "MSG_FILES_EMPTY", "empty file produced a paste")
    PasteAsFile(item, {type: "file", files: [missing], folders: []})
    Check(globalContent == "" && globalMessage == "MSG_FILE_READ_FAILED", "missing file reported as empty")
    nested := MakeFile("文件夹\nested.txt", "nested content")
    PasteAsFile(item, mixed)
    Check(InStr(globalContent, "nested content") && InStr(globalContent, fileA), "folder merge lost a file")
    batchFiles := []
    Loop 32 {
        batchPath := MakeFile("batch_" A_Index ".txt", "batch content " A_Index)
        batchFiles.Push(batchPath)
    }
    mergedBatch := FileHelper.MergeFilteredFiles(batchFiles, &batchFailures)
    Check(batchFailures == 0 && InStr(mergedBatch, "batch content 1")
        && InStr(mergedBatch, "batch content 32"), "batch merge lost file contents")

    clipImage := AppState.NextTempFile("ClipTemp", "png")
    FileAppend("image", clipImage)
    createdPaths.Push(clipImage)
    Check(PathDetector.Classify(clipImage).type == "file",
        "temporary clipboard images must use the normal file path")

    unique := Map()
    Loop 200 {
        path := AppState.NextTempFile("ClipTemp", "txt", "_smoke")
        Check(!unique.Has(path), "temporary path generation returned a duplicate")
        unique[path] := true
    }
    sanitized := AppState.NextTempFile("Pandoc", "md", '_bad:name?"')
    SplitPath(sanitized, &sanitizedName)
    Check(!RegExMatch(sanitizedName, '[\\/:*?"<>|]'), "temporary suffix was not sanitized")
    rejected := false
    try AppState.NextTempFile("ClipTemp", "*")
    catch
        rejected := true
    Check(rejected, "invalid temporary extension was accepted")
    rejected := false
    try AppState.NextTempFile("bad:prefix", "txt")
    catch
        rejected := true
    Check(rejected, "invalid temporary prefix was accepted")
    longSuffix := StrReplace(Format("{:250}", ""), " ", "长")
    Check(StrLen(AppState.NextTempFile("Pandoc", "md", longSuffix)) <= 240,
        "long source names exceed the temporary path budget")

    ResetCleanup(1)
    delayed := MakeTempFile("delayed")
    CleanupManager.ScheduleDeletion(delayed)
    deadline := CleanupManager._pending[delayed].deadline
    CleanupManager.SetMode(1)
    Check(CleanupManager._pending[delayed].deadline == deadline, "saving settings restarted deletion delay")
    CleanupManager.ProcessPending()
    Check(FileExist(delayed), "delayed file was removed before its deadline")
    Sleep(1100)
    CleanupManager.ProcessPending()
    Check(!FileExist(delayed), "expired file was not removed")

    ResetCleanup(2)
    batch := MakeTempFile("batch")
    CleanupManager.ScheduleDeletion(batch)
    Check(CleanupManager._interval == 30000, "batch cleanup ignored configured interval")
    AppState.CleanupInterval := 60
    CleanupManager.SetMode(2)
    Check(CleanupManager._interval == 60000, "batch cleanup timer did not refresh")
    CleanupManager.ProcessPending()
    Check(!FileExist(batch), "batch cleanup did not remove its file")

    ResetCleanup(1)
    AppState.DeleteDelay := 0
    locked := MakeTempFile("locked")
    CleanupManager.ScheduleDeletion(locked)
    lock := DllCall("kernel32\CreateFileW", "Str", locked, "UInt", 0x80000000,
        "UInt", 0, "Ptr", 0, "UInt", 3, "UInt", 0x80, "Ptr", 0, "Ptr")
    Check(lock != -1, "could not create the locked-file test handle")
    try CleanupManager.ProcessPending()
    finally DllCall("kernel32\CloseHandle", "Ptr", lock)
    Check(FileExist(locked) && CleanupManager._pending.Has(locked),
        "locked file was not retained for a later retry")
    CleanupManager.ProcessPending()
    Check(!FileExist(locked), "locked file was not removed after retry")

    ResetCleanup(1)
    AppState.DeleteDelay := 0
    externallyDeleted := MakeTempFile("external")
    survivor := MakeTempFile("survivor")
    CleanupManager.ScheduleDeletion(externallyDeleted)
    CleanupManager.ScheduleDeletion(survivor)
    FileDelete(externallyDeleted)
    CleanupManager.ProcessPending()
    Check(!CleanupManager._pending.Has(externallyDeleted), "externally deleted file stayed pending")
    Check(!FileExist(survivor), "external deletion prevented cleanup of another file")

    ResetCleanup(1)
    disabled := MakeTempFile("disabled")
    CleanupManager.ScheduleDeletion(disabled)
    CleanupManager.SetMode(3)
    CleanupManager.ProcessPending()
    Check(FileExist(disabled) && !CleanupManager._pending.Has(disabled),
        "disabled cleanup did not preserve and forget its file")
    CleanupManager.SetMode(1)
    CleanupManager.ProcessPending()
    Check(FileExist(disabled), "re-enabled cleanup removed a forgotten file")

    ResetCleanup(1)
    AppState.DeleteDelay := 0
    recreated := MakeTempFile("original")
    CleanupManager.ScheduleDeletion(recreated)
    FileDelete(recreated)
    FileAppend("replacement", recreated, "UTF-8")
    CleanupManager.OnExit()
    Check(FileExist(recreated), "exit cleanup deleted a replacement file")

    ResetCleanup(2)
    requeued := MakeTempFile("requeued")
    CleanupManager.ScheduleDeletion(requeued)
    CleanupManager.SetMode(1)
    CleanupManager.ProcessPending()
    Check(FileExist(requeued), "switching to delay mode did not reset the deadline")
    CleanupManager.OnExit()
    Check(!FileExist(requeued), "exit cleanup failed to remove its own file")

    FileAppend("PASS: path classification, temporary naming, and cleanup safety checks succeeded`n", "*")
} catch as err {
    FileAppend("FAIL: unexpected error: " err.Message " at line " err.Line "`n", "*")
    exitCode := 1
} finally {
    CleanupManager._StopTimer()
    CleanupManager._pending.Clear()
    for path in createdPaths
        try FileDelete(path)
    try DirDelete(folder)
    try DirDelete(testRoot)
}
ExitApp(exitCode)
