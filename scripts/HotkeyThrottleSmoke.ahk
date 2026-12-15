#Requires AutoHotkey v2.0
#SingleInstance Off
SetKeyDelay(-1, -1)

global HotkeyHits := 0
global HotkeyCount := 400

Hotkey("F24", CountHotkey)
; Force the throttle condition to be reachable with only a few hotkeys so the
; test does not depend on machine speed: AutoHotkey warns above
; A_MaxHotkeysPerInterval within A_HotkeyInterval milliseconds. The production
; setting disables the interval, which must keep the warning from appearing.
A_MaxHotkeysPerInterval := 1
A_HotkeyInterval := 0
SendLevel(1)

loop HotkeyCount
    SendEvent("{F24}")

deadline := A_TickCount + 5000
while HotkeyHits < HotkeyCount && A_TickCount < deadline
    Sleep(10)

if HotkeyHits != HotkeyCount {
    FileAppend("FAIL expected " HotkeyCount " hotkey callbacks, received " HotkeyHits "`n", "*", "UTF-8-RAW")
    ExitApp(1)
}

FileAppend("PASS " HotkeyCount " hotkeys processed without throttle interruption`n", "*", "UTF-8-RAW")
ExitApp(0)

CountHotkey(*) {
    global HotkeyHits
    HotkeyHits += 1
}
