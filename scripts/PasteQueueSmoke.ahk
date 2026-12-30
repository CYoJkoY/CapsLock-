#Requires AutoHotkey v2.0
#SingleInstance Off

#Include "..\Config\Globals.ahk"
#Include "..\Core\Clipboard.ahk"
#Include "..\Core\ClipboardPaste.ahk"
#Include "..\History\PasteQueue.ahk"
#Include "..\History\FullHistoryHandlers.ahk"

class Logger {
    static Messages := []
    static Warn(message) => this.Messages.Push(message)
}

class HotkeyRegistry {
    static GetDisplayKey(id) => "custom:" id
}

class HistoryManager {
    static revision := 1
}

global notifications := []
global refreshed := false

Lang(key, default := "", params*) {
    return key (params.Length ? " " params[1] "/" params[2] : "")
}

ShowToolTip(message, duration := 0) {
    global notifications
    notifications.Push(message)
}

WindowIsOwnProcess(*) => true
PasteTempText(*) => false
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
CloseFullHistoryGui(*) {
    AppState.FullHistoryGui := ""
}
RefreshFullHistoryList(*) {
    global refreshed
    refreshed := true
}

class QueueProbe extends PasteQueue {
    static Sent := []
    static Refuse := false
    static ThrowOnPaste := false
    static CheckBusy := false
    static _Paste(text) {
        if this.CheckBusy {
            Check(!this.Next() && !this.Skip() && !this.Stop(), "busy queue allowed reentrant mutation")
            Check(!this.Start([Map("text", "replacement")]), "busy queue allowed replacement")
        }
        if this.ThrowOnPaste
            throw Error("injected transport failure")
        if this.Refuse
            return false
        this.Sent.Push(text)
        return true
    }
}

class HistoryListProbe {
    __New(rows, checked, focused := 0) {
        this.Rows := rows
        this.Checked := checked
        this.Focused := focused
        this.Selected := 0
    }
    GetNext(row, mode := "Selected") {
        if mode == "Focused"
            return this.Focused
        if mode == "Selected"
            return this.Selected
        for candidate in this.Checked
            if candidate > row
                return candidate
        return 0
    }
    GetText(row, column) => this.Rows[row]
}

Check(condition, message) {
    if condition
        return
    FileAppend("FAIL: " message "`n", "*")
    ExitApp(1)
}

first := Map("text", "  alpha`n`n测试  ")
second := Map("text", "C:\path\literal.txt")
third := Map("text", "last")
items := [first, second, third]
Check(!QueueProbe.Start([]), "empty queue was accepted")
Check(!QueueProbe.IsActive() && !QueueProbe.Next() && !QueueProbe.Skip() && !QueueProbe.Stop(),
    "inactive queue should be inert")
Check(QueueProbe.Start(items), "valid queue was rejected")
Check(InStr(notifications[-1], "QUEUE_READY 0/3"), "initial progress is incorrect")
Check(InStr(notifications[-1], "custom:queueNext"), "progress does not show current hotkey")
first["text"] := "changed after queue creation"
items.RemoveAt(2)
Check(!QueueProbe.Start("invalid") && QueueProbe.Items.Length == 3, "invalid replacement erased queue")
QueueProbe.CheckBusy := true
Check(QueueProbe.Next(), "first item failed")
Check(QueueProbe.Sent[1] == "  alpha`n`n测试  ", "snapshot lost original text or whitespace")
Check(QueueProbe.Position == 2 && InStr(notifications[-1], "QUEUE_PASTED 1/3"), "first paste progress wrong")
QueueProbe.Refuse := true
Check(!QueueProbe.Next() && QueueProbe.Position == 2, "refused paste advanced queue")
QueueProbe.Refuse := false
QueueProbe.ThrowOnPaste := true
Check(!QueueProbe.Next() && QueueProbe.Position == 2 && !QueueProbe.Busy, "exception lost current item or busy state")
Check(InStr(notifications[-1], "QUEUE_FAILED 1/3"), "paste failure feedback missing")
Check(Logger.Messages.Length == 1 && InStr(Logger.Messages[1], "injected transport failure"), "paste failure not logged")
QueueProbe.ThrowOnPaste := false
Check(QueueProbe.Skip() && QueueProbe.Position == 3, "skip did not advance exactly one item")
Check(QueueProbe.Sent.Length == 1 && InStr(notifications[-1], "QUEUE_SKIPPED 2/3"), "skip pasted content or progress wrong")
Check(QueueProbe.Next() && !QueueProbe.IsActive(), "last item did not complete queue")
Check(QueueProbe.Sent[2] == "last" && QueueProbe.Items.Length == 0, "completed queue retained content")
Check(InStr(notifications[-1], "QUEUE_COMPLETE 3/3"), "completion feedback missing")
Check(!InStr(notifications[-1], "custom:queueNext"), "completion shows inactive hotkey hints")
Check(!QueueProbe.Next(), "completed queue sent another item")

Check(QueueProbe.Start([Map("text", "replace me")]), "queue restart failed")
Check(QueueProbe.Start([Map("text", "replacement"), Map("text", ""), "bad", Map()]), "valid replacement failed")
Check(QueueProbe.Items.Length == 1 && QueueProbe.Items[1] == "replacement", "queue validation or replacement wrong")
Check(QueueProbe.Skip() && !QueueProbe.IsActive(), "skipping final item did not finish queue")
QueueProbe.Start([Map("text", "stop me")])
Check(QueueProbe.Stop() && !QueueProbe.IsActive() && QueueProbe.Items.Length == 0, "exit did not clear queue")
Check(InStr(notifications[-1], "QUEUE_STOPPED 0/1"), "exit feedback missing")

AppState.History := [Map("text", "one"), Map("text", "two"), Map("text", "three")]
list := HistoryListProbe([3, "bad", 1, 99, 2], [1, 2, 3, 4, 5], 5)
AppState.FullHistoryGui := {ListView: list, lastHistoryRevision: 1}
selected := GetFullHistoryQueueItems()
Check(selected.Length == 3, "checked queue rows did not filter invalid indices")
Check(selected[1]["text"] == "three" && selected[2]["text"] == "one" && selected[3]["text"] == "two",
    "queue did not preserve displayed row order")
list.Checked := []
selected := GetFullHistoryQueueItems()
Check(selected.Length == 1 && selected[1]["text"] == "two", "focused fallback is incorrect")
list.Focused := 0
list.Selected := 1
Check(GetFullHistoryQueueItems()[1]["text"] == "three", "selected fallback is incorrect")
list.Selected := 0
Check(GetFullHistoryQueueItems().Length == 0, "empty selection invented a queue entry")
HistoryManager.revision++
list.Checked := [1]
Check(GetFullHistoryQueueItems().Length == 0 && refreshed, "stale history rows were queued instead of refreshed")

PasteQueue.Start([Map("text", "never send to own UI")])
Check(!PasteQueue.Next() && PasteQueue.Position == 1, "own application paste was not rejected")
Check(InStr(notifications[-1], "QUEUE_TARGET_REQUIRED"), "own application rejection lacks feedback")
PasteQueue.Stop()

clipboardBackup := ClipboardAll()
clipboardError := ""
try {
    loop 70
        AppState.WriteClipboard("queue clipboard restoration probe " A_Index)
    sequence := AppState.ClipboardSequence()
    if !AppState.IsInternalClipboardChange(sequence) || !AppState.IsInternalClipboardChange(sequence)
        throw Error("duplicate internal notification was not suppressed")
    if AppState.IsInternalClipboardChange(sequence - 1)
        throw Error("stale sequence still marked internal")
    AppState.WriteClipboard("queue clipboard restoration probe")
    savedClipboard := ClipboardAll()
    if !ClipboardHelper.SetClipboardFile(A_ScriptFullPath) || A_Clipboard != A_ScriptFullPath
        throw Error("file clipboard payload was not readable")
    if !AppState.IsInternalClipboardChange(AppState.ClipboardSequence())
        throw Error("file clipboard sequence changed on close")
    AppState.WriteClipboard(savedClipboard)
    if A_Clipboard != "queue clipboard restoration probe"
        throw Error("clipboard contents were not restored")
} catch as err {
    clipboardError := err.Message
} finally {
    if AppState.IsInternalClipboardChange(AppState.ClipboardSequence())
        A_Clipboard := clipboardBackup
}
Check(clipboardError == "", clipboardError)

FileAppend("PASS: paste queue snapshot, order, progress, skip, exit, failures, selection, and clipboard checks succeeded`n", "*")
ExitApp(0)
