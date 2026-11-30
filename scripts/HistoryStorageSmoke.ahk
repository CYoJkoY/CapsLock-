#Requires AutoHotkey v2.0
#SingleInstance Force

; Exercise the clipboard-history storage that a syntax check cannot cover:
; the DPAPI protect/unprotect round-trip, the "CLH2" on-disk format, and the
; read-only compatibility path that migrates a legacy single-byte-XOR file to
; the new format on load. Only files this script creates under %TEMP% are ever
; written or deleted.
#Include "..\Config\Globals.ahk"
#Include "..\Config\Encryption.ahk"
#Include "..\History\HistoryStorage.ahk"

Fail(message) {
    FileAppend("FAIL: " message "`n", "*")
    ExitApp(1)
}

Assert(condition, name) {
    if !condition
        Fail(name)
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
AppState.HistoryFile := A_Temp "\CapsLockHistorySmoke_" A_TickCount ".bin"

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

try FileDelete(AppState.HistoryFile)

; 4) A legacy XOR file must still load and be migrated to CLH2 on load.
legacyPath := A_Temp "\CapsLockHistoryLegacy_" A_TickCount ".bin"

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

FileAppend("PASS: DPAPI round-trip, CLH2 format, and legacy migration checks succeeded`n", "*")
ExitApp(0)
