#Requires AutoHotkey v2.0
#SingleInstance Off

#Include "..\Config\Globals.ahk"
#Include "..\Core\CursorFx.ahk"
#Include "..\Core\Spotlight.ahk"
#Include "..\Core\Zoom.ahk"

Clamp(value, minimum, maximum) => Min(maximum, Max(minimum, value))
Lang(key, fallback := "") => fallback != "" ? fallback : key
ShowToolTip(message, *) => FileAppend(message "`n", "*")

global Checks := 0
global Backdrop := ""
global ClickState := {count: 0}
global OriginalX := 0, OriginalY := 0
CursorFx.CursorPos(&OriginalX, &OriginalY)
OnExit(Cleanup)

Check(condition, message) {
    global Checks
    Checks += 1
    if !condition
        throw Error(message)
}

Cleanup(*) {
    global Backdrop, OriginalX, OriginalY
    Spotlight.Stop(true)
    Zoom.Stop(true)
    if IsObject(Backdrop)
        Backdrop.Destroy()
    DllCall("user32\SetCursorPos", "Int", OriginalX, "Int", OriginalY)
}

GdiObjects() => DllCall("user32\GetGuiResources", "Ptr", DllCall("GetCurrentProcess", "Ptr"), "UInt", 0)

IsAbove(upper, lower) {
    current := DllCall("user32\GetWindow", "Ptr", lower, "UInt", 3, "Ptr")
    while current {
        if current == upper
            return true
        current := DllCall("user32\GetWindow", "Ptr", current, "UInt", 3, "Ptr")
    }
    return false
}

HostPixel(x, y) {
    return DllCall("gdi32\GetPixel", "Ptr", Zoom.FrameHdc, "Int", x, "Int", y, "UInt")
}

DimAlpha() {
    alpha := 0
    Check(DllCall("user32\GetLayeredWindowAttributes", "Ptr", Spotlight.DimGui.Hwnd,
        "Ptr", 0, "UChar*", &alpha, "Ptr", 0), "dim alpha can be read from the rendered window")
    return alpha
}

; SetCursorPos() works in the caller's DPI awareness context, while the
; effects read GetPhysicalCursorPos(). Pin the pointer in the physical
; coordinate space and return where it actually landed.
ParkCursor(x, y, &actualX, &actualY) {
    context := CursorFx.EnterPhysicalCoordinates()
    try {
        DllCall("user32\SetCursorPos", "Int", x, "Int", y)
        Sleep(30)
        CursorFx.CursorPos(&actualX, &actualY)
    } finally {
        CursorFx.RestoreCoordinates(context)
    }
}

try {
    context := CursorFx.EnterPhysicalCoordinates()
    try {
        Backdrop := Gui("+AlwaysOnTop -Caption -DPIScale +ToolWindow")
        Backdrop.BackColor := "FFFFFF"
        Backdrop.AddText("x140 y0 w1 h300 Background000000")
        Backdrop.AddText("x141 y0 w1 h300 BackgroundFF0000")
        Backdrop.AddText("x142 y0 w1 h300 BackgroundFFFFFF")
        Backdrop.AddText("x0 y150 w300 h1 Background0000FF")
        Backdrop.Show("x0 y0 w300 h300 NoActivate")
    } finally {
        CursorFx.RestoreCoordinates(context)
    }
    ParkCursor(150, 150, &cursorX, &cursorY)
    Sleep(100)
    AppState.SpotlightRadius := 80
    AppState.SpotlightSoftness := 20
    AppState.SpotlightAnimation := false

    Zoom.Start()
    Zoom._Update(true)
    Zoom.Stop()
    Spotlight.Start()
    Spotlight._Update(true)
    Spotlight.Stop(true)
    baseline := GdiObjects()

    Zoom.Start()
    Check(Zoom.Active, "zoom starts")
    Check(Zoom.TransitionStart && Zoom.CurrentFactor >= 1 && Zoom.CurrentFactor < AppState.ZoomFactor,
        "zoom starts near 1x instead of jumping to its target")
    initialFactor := Zoom.CurrentFactor
    Sleep(50)
    Check(Zoom.CurrentFactor > initialFactor && Zoom.CurrentFactor < AppState.ZoomFactor,
        "zoom magnification advances while the cursor stays still")
    Sleep(250)
    Check(Zoom.CurrentFactor == AppState.ZoomFactor && !Zoom.TransitionStart,
        "zoom entry reaches the exact configured factor")
    Check((WinGetExStyle(Zoom.HostGui.Hwnd) & 0x08080020) == 0x08080020,
        "zoom host stays layered, click-through and non-activating")
    Spotlight.Start()
    Check(Zoom.Active && Spotlight.Active, "zoom then spotlight coexist")
    Check(Spotlight.OverlayWindows().Length == 2, "both spotlight layers exist")
    Check(IsAbove(Spotlight.DimGui.Hwnd, Zoom.HostGui.Hwnd), "spotlight dim layer is above zoom")
    Spotlight.Stop()
    Check(Zoom.Active && !Spotlight.Active && Spotlight.OverlayWindows().Length == 0,
        "closing spotlight leaves zoom running")

    ; The pixel checks aim at a fixed pattern under the pointer, so they need
    ; the pointer to be where the test asked for it. A locked or virtualised
    ; session can refuse the move; the remaining checks do not depend on it.
    pointerPlaced := Abs(cursorX - 150) <= 2 && Abs(cursorY - 150) <= 2
    if Zoom.PixelScaling && pointerPlaced {
        ParkCursor(150, 150, &cursorX, &cursorY)
        Zoom._Update(true)
        Sleep(60)
        Zoom._Update(true)
        for factor in [2, 3, 5, 16] {
            AppState.ZoomFactor := factor
            Zoom.Refresh()
            Zoom._SourceRect(cursorX, cursorY, factor, &left, &top, &width, &height)
            for pixel in [{source: 140, color: 0x000000}, {source: 141, color: 0x0000FF}, {source: 142, color: 0xFFFFFF}] {
                screenX := (pixel.source - left) * factor
                screenY := (145 - top) * factor
                if screenX < 0 || screenY < 0
                    continue
                loop factor
                    Check(HostPixel(screenX + A_Index - 1, screenY) == pixel.color,
                        Format("integer scaling at {}x ({}, {}) expected {:06X}, got {:06X}; view {}x{}, source {},{}; cursor {},{}; actual factor {}", factor,
                            screenX + A_Index - 1, screenY, pixel.color, HostPixel(screenX + A_Index - 1, screenY),
                            Zoom.ViewW, Zoom.ViewH, left, top, Zoom.LastX, Zoom.LastY, Zoom.ActiveCfg.factor))
            }
        }
        AppState.ZoomFactor := 3
        Zoom.Refresh()
        Zoom.LastFrame := A_TickCount - 100
        previousFrame := Zoom.LastFrame
        Zoom._Update()
        Check(Zoom.LastFrame > previousFrame, "stationary cursor still refreshes the desktop")
        oldColor := HostPixel(150, 30)
        Backdrop.BackColor := "00FF00"
        Sleep(100)
        Zoom._Update(true)
        Check(HostPixel(150, 30) != oldColor, "stationary zoom displays changing content")
        Backdrop.BackColor := "FFFFFF"
        FileAppend("PASS: exact magnified pixel colors and live refresh`n", "*")
    } else if !Zoom.PixelScaling {
        FileAppend("SKIP: pixel scaling requires Windows 10 2004 or later`n", "*")
    } else {
        FileAppend("SKIP: pixel scaling needs the pointer at 150,150, it is at " cursorX "," cursorY "`n", "*")
    }
    Zoom.Stop()
    Check(!Zoom.Active && Zoom.Closing && Zoom.TransitionStart && Zoom.CurrentFactor > 1,
        "closing zoom starts a return transition")
    closingFactor := Zoom.CurrentFactor
    Sleep(50)
    Zoom._Update()
    Check(Zoom.CurrentFactor < closingFactor && Zoom.CurrentFactor > 1,
        "zoom return transition advances while the cursor stays still")
    Sleep(250)
    Zoom._Update()
    Check(!IsObject(Zoom.HostGui) && !Zoom.FrameHdc && Zoom.TimerCallback == "",
        "closing zoom releases the host, frame and timer after the transition")
    Check(!Zoom.Closing && !Zoom.TransitionStart && Zoom.CurrentFactor == 1,
        "closing zoom resets the transition state")
    captureMethod := CursorFx.GetOwnPropDesc("CanExcludeFromCapture")
    CursorFx.DefineProp("CanExcludeFromCapture", {Call: (*) => false})
    try
        Zoom.Start()
    finally
        CursorFx.DefineProp("CanExcludeFromCapture", captureMethod)
    Check(Zoom.Active && Zoom.MagHwnd && !Zoom.PixelScaling,
        "the legacy Magnification renderer starts without capture exclusion")
    SetTimer(Zoom.TimerCallback, 0)
    Zoom.TransitionStart := A_TickCount - Zoom.TransitionDuration // 2
    Zoom._Update()
    matrix := Buffer(36, 0)
    Check(DllCall("magnification\MagGetWindowTransform", "Ptr", Zoom.MagHwnd, "Ptr", matrix),
        "the Magnification renderer exposes its applied transform")
    Check(Zoom.CurrentFactor > 1 && Zoom.CurrentFactor < AppState.ZoomFactor
        && Abs(NumGet(matrix, 0, "Float") - Zoom.CurrentFactor) < 0.001,
        "the Magnification renderer applies the intermediate entry factor")
    Zoom._SourceRect(Zoom.LastX, Zoom.LastY, Zoom.CurrentFactor, &left, &top, &width, &height)
    Check(Zoom.SourceX == left && Zoom.SourceY == top && Zoom.SourceW == width && Zoom.SourceH == height,
        "the Magnification source rectangle uses the same intermediate factor")
    Zoom.TransitionStart := A_TickCount - Zoom.TransitionDuration
    Zoom._Update()
    Check(DllCall("magnification\MagGetWindowTransform", "Ptr", Zoom.MagHwnd, "Ptr", matrix)
        && NumGet(matrix, 0, "Float") == AppState.ZoomFactor && !Zoom.TransitionStart,
        "the stationary Magnification renderer reaches the exact target transform")
    Zoom.Stop(true)
    loop 3 {
        Zoom.Start()
        Zoom.Stop(true)
    }
    Check(!Zoom.Active && !IsObject(Zoom.HostGui), "repeated zoom cycles always close")
    Backdrop.Destroy()
    Backdrop := Gui("+AlwaysOnTop -Caption -DPIScale +ToolWindow")
    button := Backdrop.AddButton("x0 y0 w300 h300", "Click target")
    button.OnEvent("Click", (*) => ClickState.count += 1)
    Backdrop.Show("x0 y0 w300 h300")
    ParkCursor(150, 150, &cursorX, &cursorY)
    Zoom.Start()
    if Abs(cursorX - 150) <= 2 && Abs(cursorY - 150) <= 2 {
        SendEvent("{Click}")
        Sleep(80)
        Check(ClickState.count == 1, "zoom passes a mouse click to the underlying application")
    }
    ; Moving the pointer must not drop click-through: the click still reaches
    ; the application under the zoom overlay.
    if Abs(cursorX - 150) <= 2 && Abs(cursorY - 150) <= 2 {
        ParkCursor(270, 170, &cursorX, &cursorY)
        Sleep(60)
        before := ClickState.count
        SendEvent("{Click}")
        Sleep(80)
        Check(ClickState.count == before + 1, "zoom keeps passing clicks through after the pointer moves")
    }
    Zoom.Stop(true)
    Spotlight.Start()
    Zoom.Start()
    Check(Zoom.Active && Spotlight.Active, "spotlight then zoom coexist")
    Zoom.Stop(true)
    Check(Spotlight.Active, "closing zoom leaves spotlight running")

    for shape in ["circle", "rounded", "square"] {
        for softness in [0, 20] {
            AppState.SpotlightShape := shape
            AppState.SpotlightSoftness := softness
            Spotlight.Refresh()
            Check(Spotlight.Active, "settings refresh keeps spotlight active")
            Check(Spotlight.OverlayWindows().Length == (softness ? 2 : 1), "softness controls feather lifetime")
            originalRegion := Spotlight.HoleRegion
            originalBitmap := Spotlight.FeatherBitmap
            Spotlight._Update()
            Check(Spotlight.HoleRegion == originalRegion && Spotlight.FeatherBitmap == originalBitmap,
                "idle frame reuses region and bitmap")
            AppState.SpotlightAnimation := true
            Spotlight.Refresh()
            Spotlight.Stop()
            Check(!Spotlight.Active && IsObject(Spotlight.DimGui), "closing animation keeps rendering")
            Sleep(50)
            Check(Spotlight.Progress < 1 && Spotlight.Progress > 0, "closing animation expands the hole")
            Check(Spotlight.Expansion > 0 && Spotlight.Expansion < 0.75,
                "closing expands the clear region without requiring full-screen coverage")
            Check(DimAlpha() > 0 && DimAlpha() < Spotlight.ActiveCfg.alpha,
                "dim layer fades while the clear region expands")
            if softness
                Check(NumGet(Spotlight.BlendBuffer, 2, "UChar") > 0
                    && NumGet(Spotlight.BlendBuffer, 2, "UChar") < 255,
                    "feather opacity fades with the dim layer")
            closingOpacity := Spotlight.Opacity
            Spotlight.Start()
            Check(Spotlight.Active, "closing animation can reverse")
            Check(Spotlight.Opacity <= closingOpacity,
                "reversing a fade does not jump straight back to full opacity")
            Sleep(250)
            Check(Spotlight.Progress == 1 && !Spotlight.TransitionStart, "opening animation reaches its endpoint")
            Check(DimAlpha() == Spotlight.ActiveCfg.alpha && Spotlight.Opacity == 1 && Spotlight.Expansion == 0,
                "reversing restores the exact resting geometry and opacity")
            Check(Spotlight.FeatherBitmap == originalBitmap, "animation reuses the feather bitmap")
            Check(!Spotlight.AnimHdc, "animation surface is released after opening")
            Spotlight.Stop()
            SetTimer(Spotlight.TimerCallback, 0)
            Spotlight.TransitionStart := A_TickCount - Spotlight.TransitionDuration + 40
            Spotlight._Update(true)
            Check(Spotlight.Opacity > 0 && Spotlight.Opacity < 0.2 && IsObject(Spotlight.DimGui),
                "near the fade endpoint the expanded mask remains alive at low opacity")
            Check(DimAlpha() < Spotlight.ActiveCfg.alpha * 0.2 && Spotlight.Expansion < 0.75,
                "late exit is visibly fading rather than only clearing the screen")
            Spotlight.TransitionStart := A_TickCount - Spotlight.TransitionDuration
            Spotlight._Update(true)
            Check(!IsObject(Spotlight.DimGui) && !Spotlight.AnimHdc && !Spotlight.ScreenRegion,
                "fade completion releases windows and GDI resources")
            Spotlight.Start()
            Sleep(250)
        }
    }
    AppState.SpotlightActivation := "hold"
    Spotlight.HandleUp()
    Sleep(250)
    Check(!Spotlight.Active && !IsObject(Spotlight.DimGui), "hold release closes spotlight")
    Spotlight.HandleDown()
    Sleep(40)
    AppState.SpotlightAnimation := false
    Spotlight.Refresh()
    Check(Spotlight.Progress == 1 && !Spotlight.TransitionStart, "disabling animation finishes entry immediately")
    Spotlight.HandleUp()
    Check(!IsObject(Spotlight.DimGui), "disabled animation closes immediately")

    AppState.SpotlightAnimation := true
    Spotlight.Prepare()
    preparedBitmap := Spotlight.FeatherBitmap
    Spotlight.Start()
    Check(Spotlight.FeatherBitmap == preparedBitmap,
        "first activation reuses the prebuilt feather bitmap")
    Check(Spotlight.Expansion <= 0.15 && DimAlpha() == Spotlight.ActiveCfg.alpha,
        "opening renders the dim layer immediately with a local clear region")
    firstRegion := DllCall("gdi32\CreateRectRgn", "Int", 0, "Int", 0, "Int", 0, "Int", 0, "Ptr")
    try
        Check(DllCall("user32\GetWindowRgn", "Ptr", Spotlight.DimGui.Hwnd, "Ptr", firstRegion) >= 2,
            "first activation submits a nonempty visible dim region")
    finally
        DllCall("gdi32\DeleteObject", "Ptr", firstRegion)
    Sleep(250)
    Spotlight.Stop()
    Sleep(250)
    Check(!IsObject(Spotlight.DimGui) && Spotlight.FeatherBitmap == preparedBitmap,
        "normal close releases overlay windows and retains the feather cache")
    Spotlight.Start()
    Check(Spotlight.FeatherBitmap == preparedBitmap,
        "reopening reuses the feather cache")
    Spotlight.Stop(true)
    Check(!Spotlight.FeatherBitmap && !Spotlight.FeatherHdc,
        "immediate shutdown releases the cached bitmap and DC")
    AppState.SpotlightRadius := 90
    Spotlight.Refresh()
    Check(Spotlight.FeatherSide == 2 * (90 + AppState.SpotlightSoftness)
        && !IsObject(Spotlight.DimGui),
        "inactive settings refresh prepares the new geometry without showing overlays")
    Spotlight.Start()
    Spotlight.Stop()
    Sleep(250)
    Check(!IsObject(Spotlight.DimGui), "closing during entry still completes the fade")
    Spotlight.Start()
    Spotlight.Stop(true)
    Check(!IsObject(Spotlight.DimGui) && Spotlight.TimerCallback == "", "program exit bypasses animation")
    held := GdiObjects()
    loop 3 {
        Spotlight.Start()
        Spotlight._Update(true)
        Spotlight.Stop(true)
    }
    Check(GdiObjects() == held, "repeated spotlight cycles leak nothing: " (GdiObjects() - held) " per three cycles")
    Check(GdiObjects() - baseline <= 8, "visual effects keep GDI objects bounded: " (GdiObjects() - baseline) " above baseline")
    FileAppend("PASS: " Checks " visual-effect checks (" (A_PtrSize * 8) " bit)`n", "*")
} catch as failure {
    FileAppend("FAIL: " failure.Message " at " failure.Line "`n" failure.Stack "`n", "*")
    ExitApp(1)
}
ExitApp(0)
