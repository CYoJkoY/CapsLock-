#Requires AutoHotkey v2.0
#SingleInstance Force

; Exercise the clipboard-history storage that a syntax check cannot cover:
; the DPAPI protect/unprotect round-trip, the "CLH2" on-disk format, and the
; read-only compatibility path that migrates a legacy single-byte-XOR file to
; the new format on load. Only files this script creates under %TEMP% are ever
; written or deleted.
#Include "..\Config\Globals.ahk"
#Include "..\Config\Encryption.ahk"
#Include "..\Utils\Logger.ahk"
#Include "..\History\HistoryStorage.ahk"

Fail(message) {
    FileAppend("FAIL: " message "`n", "*")
    ExitApp(1)
}

Assert(condition, name) {
    if !condition
        Fail(name)
}

testDir := EnvGet("CAPSLOCK_HISTORY_TEST_DIR")
if testDir == ""
    testDir := A_Temp "\CapsLockHistorySmoke_" DllCall("GetCurrentProcessId")
DirCreate(testDir)
OnExit(CleanupStorageSmoke)
Logger.Init(testDir "\history.log")

CleanupStorageSmoke(*) {
    global testDir
    HistoryManager._CancelSaveTimer()
    for name in ["history.bin.tmp", "history.bin", "legacy.bin", "history.log"] {
        path := testDir "\" name
        if DirExist(path) {
            try DirDelete(path)
        } else {
            try FileDelete(path)
        }
    }
    try DirDelete(testDir)
}

WaitForSaveAttempts(count) {
    deadline := A_TickCount + 2000
    while HistoryManager.saveFailures < count && A_TickCount < deadline
        Sleep(10)
    Assert(HistoryManager.saveFailures == count, "retry timer did not reach expected attempt count")
}

; 1) DPAPI round-trip on a raw buffer.
src := Buffer(12, 0)
NumPut("Int", 0x11223344, src, 0)
NumPut("Int", -7, src, 4)
NumPut("Int", 99, src, 8)

enc := DPAPI.Protect(src)
Assert(enc.Size > 0, "DPAPI.Protect produced no output")
Assert(enc.Size != src.Size, "DPAPI ciphertext did not change size")

dec := DPAPI.Unprotect(enc)
Assert(dec.Size == src.Size, "DPAPI round-trip size mismatch")
Assert(NumGet(dec, 0, "Int") == 0x11223344, "DPAPI round-trip int0 mismatch")
Assert(NumGet(dec, 4, "Int") == -7, "DPAPI round-trip int1 mismatch")
Assert(NumGet(dec, 8, "Int") == 99, "DPAPI round-trip int2 mismatch")

; 2) The magic header must be written byte-exactly as "CLH2".
magic := Buffer(4, 0)
StrPut("CLH2", magic.Ptr, 4, "CP0")
Assert(StrGet(magic.Ptr, 4, "CP0") == "CLH2", "magic header bytes are not CLH2")

; 3) Save then reload a two-item history, including non-ASCII text.
AppState.MaxHistory := 100
AppState.HistoryFile := testDir "\history.bin"

AppState.History := [
    Map("time", "2026-01-01 10:00:00", "source", "Unit", "text", "hello world"),
    Map("time", "2026-01-01 10:01:00", "source", "中文源", "text", "测试文本 ABC")
]

HistoryManager.savePending := true
HistoryManager.DoSave()
Assert(FileExist(AppState.HistoryFile), "history file was not written")

handle := FileOpen(AppState.HistoryFile, "r", "CP0")
header := handle.Read(4)
handle.Close()
Assert(header == "CLH2", "saved file does not start with CLH2")

AppState.History := []
HistoryManager.Load()

Assert(AppState.History.Length == 2, "reload item count wrong")
Assert(AppState.History[1]["text"] == "hello world", "reload item1 text wrong")
Assert(AppState.History[2]["text"] == "测试文本 ABC", "reload item2 unicode text wrong")
Assert(AppState.History[2]["source"] == "中文源", "reload item2 unicode source wrong")
Assert(AppState.History[1]["time"] == "2026-01-01 10:00:00", "reload item1 time wrong")

originalBytes := FileRead(AppState.HistoryFile, "RAW")
HistoryManager.RetryDelays := [10, 20, 30]
HistoryManager.SaveDelay := 10
DirCreate(AppState.HistoryFile ".tmp")
AppState.History[1]["text"] := "not saved yet"
HistoryManager.revision++
HistoryManager.savePending := true
Assert(!HistoryManager.DoSave(), "blocked temporary path should fail")
Assert(HistoryManager.savePending, "failed save cleared pending state")
Assert(HistoryManager.saveTimer != "", "failed save did not schedule retry")
Assert(InStr(HistoryManager.lastSaveError, "open temporary file"), "failure reason lacks failing stage")
WaitForSaveAttempts(4)
Assert(HistoryManager.savePending, "retry exhaustion cleared pending state")
Assert(HistoryManager.saveTimer == "", "retry limit left a timer running")
Sleep(100)
Assert(HistoryManager.saveFailures == 4, "save retries are not bounded")
Assert(FileGetSize(AppState.HistoryFile) == originalBytes.Size, "failed save changed existing history")
Assert(InStr(FileRead(testDir "\history.log", "UTF-8"), "retry limit reached; still pending"),
    "retry exhaustion was not logged")
DirDelete(AppState.HistoryFile ".tmp")
HistoryManager.ScheduleSave()
deadline := A_TickCount + 2000
while HistoryManager.savePending && A_TickCount < deadline
    Sleep(10)
Assert(!HistoryManager.savePending, "new change did not recover after retry exhaustion")
Assert(HistoryManager.lastSaveError == "" && HistoryManager.saveFailures == 0, "success did not reset failure state")
AppState.History := []
HistoryManager.Load()
Assert(AppState.History[1]["text"] == "not saved yet", "recovered save lost pending content")

lockedHistory := FileOpen(AppState.HistoryFile, "r-rwd")
Assert(IsObject(lockedHistory), "could not lock history for replacement failure")
HistoryManager.savePending := true
Assert(!HistoryManager.ForceSave(), "locked target replacement should fail")
Assert(HistoryManager.savePending && HistoryManager.saveTimer == "", "exit save should retain pending without rearming timer")
Assert(InStr(HistoryManager.lastSaveError, "replace history file"), "replace failure was not recorded")
lockedHistory.Close()
Assert(!FileExist(AppState.HistoryFile ".tmp"), "failed replacement left a temporary file")
Assert(HistoryManager.ForceSave(), "force save did not recover after target unlock")

AppState.History.Push(Map("text", "invalid payload"))
HistoryManager.savePending := true
Assert(!HistoryManager.ForceSave(), "serialization failure should fail")
Assert(HistoryManager.savePending, "serialization failure lost pending state")
Assert(InStr(HistoryManager.lastSaveError, "serialize and encrypt"), "serialization failure stage missing")
AppState.History.Pop()
Assert(HistoryManager.ForceSave(), "force save did not recover after serialization repair")

; 4) A legacy XOR file must still load and be migrated to CLH2 on load.
legacyPath := testDir "\legacy.bin"

legacyHandle := FileOpen(legacyPath, "w", "CP0")

legacyItems := [
    Map("time", "2025-12-31 09:00:00", "source", "OldSrc", "text", "legacy one"),
    Map("time", "2025-12-31 09:05:00", "source", "旧来源", "text", "旧数据 two")
]

legacyHandle.WriteInt(legacyItems.Length)
for item in legacyItems {
    timeStr := item["time"]
    srcStr := item["source"]
    txtStr := item["text"]
    timeSize := StrPut(timeStr, "UTF-8")
    srcSize := StrPut(srcStr, "UTF-8")
    txtSize := StrPut(txtStr, "UTF-8")
    total := 4 + timeSize + 4 + srcSize + 4 + txtSize
    buf := Buffer(total, 0)
    p := 0
    NumPut("Int", timeSize, buf, p), p += 4
    StrPut(timeStr, buf.Ptr + p, timeSize, "UTF-8"), p += timeSize
    NumPut("Int", srcSize, buf, p), p += 4
    StrPut(srcStr, buf.Ptr + p, srcSize, "UTF-8"), p += srcSize
    NumPut("Int", txtSize, buf, p), p += 4
    StrPut(txtStr, buf.Ptr + p, txtSize, "UTF-8")
    CryptBuffer(buf)
    legacyHandle.WriteInt(buf.Size)
    legacyHandle.RawWrite(buf, buf.Size)
}
legacyHandle.Close()

AppState.HistoryFile := legacyPath
AppState.History := []
HistoryManager.savePending := false
HistoryManager.Load()

Assert(AppState.History.Length == 2, "legacy reload item count wrong")
Assert(AppState.History[1]["text"] == "legacy one", "legacy item1 text wrong")
Assert(AppState.History[2]["text"] == "旧数据 two", "legacy item2 unicode text wrong")

handle := FileOpen(legacyPath, "r", "CP0")
header := handle.Read(4)
handle.Close()
Assert(header == "CLH2", "legacy file was not migrated to CLH2 on load")

try FileDelete(legacyPath)

FileAppend("PASS: DPAPI, CLH2, migration, bounded retries, failure logging, and save recovery checks succeeded`n", "*")
ExitApp(0)
