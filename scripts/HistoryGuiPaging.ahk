#Requires AutoHotkey v2.0
#SingleInstance Force

; Exercise history search, preview normalization, and incremental page bounds
; without constructing a native window.
#Include "..\Config\Globals.ahk"
#Include "..\History\HistoryQueries.ahk"

layoutSource := FileRead(A_ScriptDir "\..\History\FullHistoryGui.ahk", "UTF-8")
if (
    !InStr(layoutSource, "subtitleCtrl.GetPos(, &subtitleY, , &subtitleH)")
    || !InStr(layoutSource, "myGui.SearchY := searchY")
    || InStr(layoutSource, "titleAreaH := 56")
) {
    FileAppend("FAIL: full-history search layout no longer follows the measured subtitle position`n", "*")
    ExitApp(1)
}

cheatsheetLayoutSource := FileRead(A_ScriptDir "\..\UI\Cheatsheet.ahk", "UTF-8")
if (
    !InStr(cheatsheetLayoutSource, "subtitleCtrl.GetPos(, &subtitleY, , &subtitleH)")
    || !InStr(cheatsheetLayoutSource, "this.searchY := searchY")
    || InStr(cheatsheetLayoutSource, "TITLE_AREA_H")
) {
    FileAppend("FAIL: cheatsheet search layout no longer follows the measured subtitle position`n", "*")
    ExitApp(1)
}

AppState.History := []
Loop 120 {
    entryText := "Test Entry " A_Index
    if A_Index == 1
        entryText .= " UniqueMarker and more content"
    entryText .= "`nSecond Line"

    AppState.History.Push(Map(
        "text", entryText,
        "time", "2026-10-03 10:00:00"
    ))
}

results := HistorySearch("Test Entry 1")
if results.Length < 1 {
    FileAppend("FAIL: history search did not find matching entries`n", "*")
    ExitApp(1)
}

allResults := HistorySearch("")
if allResults.Length != AppState.History.Length {
    FileAppend("FAIL: empty search did not return the full history`n", "*")
    ExitApp(1)
}

normalizedResults := HistorySearch("UniqueMarker Second Line")
if normalizedResults.Length != 1 || normalizedResults[1] != 1 {
    FileAppend("FAIL: multi-term search did not match terms across lines`n", "*")
    ExitApp(1)
}

preview := HistoryPreviewText("Line 1`nLine 2")
if InStr(preview, "`n") {
    FileAppend("FAIL: preview retained a line break`n", "*")
    ExitApp(1)
}

firstPage := HistoryPageRange(120, 0, 50)
secondPage := HistoryPageRange(120, firstPage.end, 100)
lastPage := HistoryPageRange(120, secondPage.end, 150)
if (
    firstPage.start != 1 || firstPage.end != 50
    || secondPage.start != 51 || secondPage.end != 100
    || lastPage.start != 101 || lastPage.end != 120
) {
    FileAppend("FAIL: incremental history page boundaries are incorrect`n", "*")
    ExitApp(1)
}

FileAppend("PASS: history search, preview, and paging checks succeeded`n", "*")
ExitApp(0)
