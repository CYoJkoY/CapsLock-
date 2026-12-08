#Requires AutoHotkey v2.0
#SingleInstance Off

#Include "..\Config\Globals.ahk"
#Include "..\UI\Theme.ahk"
#Include "..\UI\ThemeHelper.ahk"
#Include "..\UI\OSD.ahk"
#Include "..\History\FullHistoryGui.ahk"
#Include "..\History\FullHistoryHandlers.ahk"
#Include "..\History\HistoryQueries.ahk"
#Include "..\History\PasteQueue.ahk"

class ConfigManager {
}
class CustomMenu {
}
class PinIndicator {
}
class SettingsGui {
}
class Logger {
    static Warn(message) => FileAppend(message "`n", "*")
}
class HistoryManager {
    static revision := 1
}
class HotkeyRegistry {
    static GetDisplayKey(id) => "CapsLock + Ctrl + " (id == "queueStop" ? "Esc" : "V")
}

global translations := Map()
global languageColumn := 2
Loop Parse FileRead(A_ScriptDir "\..\lang.csv", "UTF-8"), "`n", "`r" {
    fields := []
    Loop Parse A_LoopField, "CSV"
        fields.Push(A_LoopField)
    if fields.Length == 14
        translations[fields[1]] := fields
}

Lang(key, default := "", params*) {
    global translations, languageColumn
    value := translations.Has(key) ? translations[key][languageColumn] : (default != "" ? default : key)
    for index, param in params
        value := StrReplace(value, "{" index "}", param)
    return value
}

ShowToolTip(text, duration := 1500) => OSD.ShowNotification(text, duration)
WindowIsOwnProcess(*) => true
WindowHandleAlive(hwnd) => !!WinExist("ahk_id " hwnd)
PasteAsMultipleFiles(*) {
}
ShowPreviewGui(*) {
}
DeleteFromFullHistory(*) {
}
PasteSingleFile(*) {
}
PasteAsPlainText(*) {
}
Join(*) => ""

Check(condition, message) {
    if condition
        return
    throw Error("FAIL: " message)
}

AppState.History := [
    Map("text", "first", "time", "2026-12-08 10:00:00"),
    Map("text", "second", "time", "2026-12-08 10:01:00")
]
for column in [2, 5] {
    languageColumn := column
    ShowFullHistoryGui()
    historyGui := AppState.FullHistoryGui
    historyGui.GetClientPos(, , &clientWidth, &clientHeight)
    historyGui.btnPasteText.GetPos(&textX, &textY, &textWidth, &textHeight)
    historyGui.btnQueue.GetPos(&queueX, &queueY, &queueWidth, &queueHeight)
    historyGui.btnClose.GetPos(&closeX, &closeY, &closeWidth, &closeHeight)
    Check(queueX >= textX + textWidth + 8 && closeX >= queueX + queueWidth + 8,
        "queue button overlaps neighboring actions")
    Check(closeX + closeWidth <= clientWidth && queueY + queueHeight < clientHeight,
        "queue actions exceed client bounds")
    historyGui.SearchBox.GetPos(, &searchY, , &searchHeight)
    historyGui.ListView.GetPos(, &listY)
    Check(listY >= searchY + searchHeight, "search field overlaps results")
    historyGui.ListView.Modify(2, "Check")
    QueueSelectedFromFullHistory()
    Check(!IsObject(AppState.FullHistoryGui) && PasteQueue.Items.Length == 1
        && PasteQueue.Items[1] == "second", "native checked row did not build queue and close history")
    Check(IsObject(OSD.currentOSD), "queue progress notification did not render")
    controls := []
    for control in OSD.currentOSD
        controls.Push(control)
    Check(controls.Length == 4, "unexpected notification controls")
    controls[3].GetPos(, &bodyY, , &bodyHeight)
    controls[4].GetPos(, &metaY, , &metaHeight)
    OSD.currentOSD.GetClientPos(, , , &notificationHeight)
    Check(metaY >= bodyY + bodyHeight + 6, "multiline progress overlaps timestamp")
    Check(metaY + metaHeight <= notificationHeight, "multiline notification clips timestamp")
    PasteQueue.Stop()
    OSD.DestroyOSD(OSD.currentHwnd)
}

FileAppend("PASS: native history queue selection, action layout, and multiline progress checks succeeded`n", "*")
ExitApp(0)
