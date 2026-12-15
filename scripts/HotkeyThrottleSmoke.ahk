#Requires AutoHotkey v2.0
#SingleInstance Off
#InputLevel 2
SetKeyDelay(-1, -1)

global HotkeyHits := 0

Hotkey("F24", CountHotkey, "I1")
A_HotkeyInterval := 0
SendLevel(2)

loop 400
    SendInput("{F24}")

deadline := A_TickCount + 5000
while HotkeyHits < 400 && A_TickCount < deadline
    Sleep(10)

if HotkeyHits != 400 {
    FileAppend("FAIL expected 400 hotkey callbacks, received " HotkeyHits "`n", "*", "UTF-8-RAW")
    ExitApp(1)
}

Sleep(250)
if hwnd := WinExist("ahk_class #32770") {
    text := WinGetText("ahk_id " hwnd)
    if InStr(text, "hotkeys have been received") {
        FileAppend("FAIL throttle warning appeared: " text "`n", "*", "UTF-8-RAW")
        ControlClick("Button1", "ahk_id " hwnd)
        ExitApp(1)
    }
}

FileAppend("PASS 400 hotkeys processed without a throttle warning`n", "*", "UTF-8-RAW")
ExitApp(0)

CountHotkey(*) {
    global HotkeyHits
    HotkeyHits += 1
}
