#Requires AutoHotkey v2.0

; ---------------------------------------------------------------------------
; Dynamic Zoom (CapsLock + Z)
;
; Full-screen magnification: while the effect is running, the whole screen
; shows a magnified view of the desktop immediately around the physical
; cursor. At a factor of n the visible area is the n-th part of the desktop
; that surrounds the pointer, so only the ring of content around the pointer
; is on screen and everything in it is n times bigger.
;
; Why the Windows Magnification API
; ---------------------------------
; The obvious implementation - GetDC(NULL) plus StretchBlt - cannot work here.
; The overlay covers the screen, so the source rectangle lies entirely inside
; the overlay: a plain screen capture would capture the overlay itself and
; feed it straight back into the view.
;
; The Magnification API avoids that class of problem entirely. A magnifier
; control is a live view of the composed desktop that keeps refreshing itself,
; and MagSetWindowFilterList() lets the effect exclude its own window from the
; magnified image, which removes the feedback loop. It also gives the two
; other properties this effect needs without extra work:
;
;   * the content is live, so video, animation and scrolling keep updating
;     while the cursor is still - no polling of the content is required;
;   * magnification is done by the compositor, so the per-frame cost is a
;     single MagSetWindowSource() call, and an idle cursor produces no work at
;     all.
;
; Why the view follows the pointer instead of centring it
; -------------------------------------------------------
; The pointer is drawn by the system at its real screen position, on top of
; the magnified image, and that position is also where mouse input is
; reported. The view therefore has to show the desktop point that is under the
; pointer *at the pointer*, so that what the user aims at is what a click
; hits. The magnifier control maps the top-left corner of its source rectangle
; onto the top-left corner of its client area and scales by the factor, so a
; desktop point p ends up on screen at
;
;     screenX(p) = viewLeft + (p - sourceLeft) * factor
;
; Solving screenX(cursor) = cursor for the source rectangle gives
;
;     sourceLeft = cursor - (cursor - viewLeft) / factor
;
; which is what _SetSource() computes. The same expression keeps the source
; rectangle inside the view for every cursor position (sourceLeft >= viewLeft
; and sourceLeft + viewWidth / factor <= viewRight), so no clamping, no
; unpainted strips and no black edges are needed, and no input transform is
; required either: the pointer never moves relative to the content underneath
; it, so clicks land where they are drawn. Near the edge of the desktop the
; pointer consequently sits off the centre of the screen and the view shows the
; part of the ring that exists on that side - the same trade-off the system
; magnifier makes, and the alternative, centring the pointer and shifting the
; content under it, would make every click land somewhere else.
;
; Requirements
; ------------
; Magnification requires Windows 8 or later and a layered host window. When
; MagInitialize() fails the effect refuses to start and says so, rather than
; silently falling back to a flickering capture loop.
;
; Input behaviour
; ---------------
; The host window and the magnifier control are both click-through, so the
; applications underneath keep receiving mouse and keyboard input normally.
;
; Nothing underneath is modified, so deactivation only has to destroy the two
; windows and release the API - there is no stale frame left behind because
; the effect never wrote to the desktop in the first place.
; ---------------------------------------------------------------------------
class Zoom {
    ; Magnifier window styles.
    static WS_CHILD := 0x40000000
    static WS_VISIBLE := 0x10000000
    static MW_FILTERMODE_EXCLUDE := 0

    ; --- Runtime state ---
    static Active := false
    static HostGui := ""
    static MagHwnd := 0
    static MagInitialized := false
    static PixelScaling := false
    static LastFrame := 0
    static FrameHdc := 0
    static FrameBitmap := 0
    static FramePrevious := 0
    static FrameWidth := 0
    static FrameHeight := 0
    static ActiveCfg := ""
    static TimerCallback := ""
    static LastX := ""
    static LastY := ""
    static CurrentFactor := 1.0
    static Closing := false
    static TransitionFrom := 1.0
    static TransitionTo := 1.0
    static TransitionStart := 0
    static TransitionDuration := 200

    ; The desktop rectangle the view covers (every monitor, in physical
    ; pixels). It is re-read on every update so that a resolution change or a
    ; monitor being plugged in or removed re-lays out the view instead of
    ; leaving a stale overlay behind.
    static ViewX := 0
    static ViewY := 0
    static ViewW := 0
    static ViewH := 0

    ; The source rectangle currently handed to the magnifier control; kept so
    ; that an unchanged frame can be skipped.
    static SourceX := ""
    static SourceY := ""
    static SourceW := 0
    static SourceH := 0

    static IsActive() => this.Active

    ; -----------------------------------------------------------------------
    ; Configuration
    ; -----------------------------------------------------------------------

    static Config() {
        factor := Clamp(this._Int(AppState.ZoomFactor, 3), 2, 16)

        activation := StrLower(Trim(String(AppState.ZoomActivation)))
        if (activation != "hold" && activation != "toggle")
            activation := "toggle"

        interval := Clamp(this._Int(AppState.ZoomUpdateInterval, 16), 8, 100)

        return {
            factor: factor,
            activation: activation,
            interval: interval
        }
    }

    static _Int(value, fallback) {
        try
            return Integer(value)
        catch
            return fallback
    }

    ; -----------------------------------------------------------------------
    ; Hotkey entry points
    ; -----------------------------------------------------------------------

    static HandleDown(*) {
        mode := StrLower(Trim(String(AppState.ZoomActivation)))

        if (mode == "hold")
            this.Start()
        else
            this.Toggle()
    }

    static HandleUp(*) {
        mode := StrLower(Trim(String(AppState.ZoomActivation)))

        if this.Active && mode == "hold"
            this.Stop()
    }

    static Toggle(*) {
        if this.Active
            this.Stop()
        else
            this.Start()
    }

    ; -----------------------------------------------------------------------
    ; Lifecycle
    ; -----------------------------------------------------------------------

    static Start(*) {
        if this.Active
            return
        if this.Closing {
            this.Active := true
            this.Closing := false
            this.ActiveCfg := this.Config()
            this.TransitionFrom := this.CurrentFactor
            this.TransitionTo := this.ActiveCfg.factor
            this.TransitionStart := A_TickCount
            return
        }
        context := CursorFx.EnterPhysicalCoordinates()
        try
            this._Start()
        finally
            CursorFx.RestoreCoordinates(context)
    }

    static _Start() {
        cfg := this.Config()

        this.ViewW := 0
        this.ViewH := 0
        this._ReadView()

        ; The host is created off-screen and only enters the desktop once the
        ; first source rectangle is in place, so it never flashes an empty
        ; black screen at the user.
        host := ""
        try {
            host := CursorFx.CreateOverlay("+E0x80000")
            host.BackColor := "0x000000"

            offScreen := Format(
                "x{} y{} w{} h{} NoActivate",
                this.ViewX - this.ViewW, this.ViewY - this.ViewH, this.ViewW, this.ViewH
            )
            host.Show(offScreen)

            ; The magnifier control may only be hosted in a layered window, and
            ; a layered window has to be made opaque explicitly, otherwise the
            ; desktop underneath shows through the magnified image.
        } catch {
            try {
                if IsObject(host)
                    host.Destroy()
            } catch {
            }
            this._ReleaseMag()
            return
        }

        this.PixelScaling := CursorFx.CanExcludeFromCapture() && CursorFx.SetCaptureExcluded(host.Hwnd, true)
        if !this.PixelScaling
            CursorFx.SetAlpha(host.Hwnd, 255)
        mag := !this.PixelScaling && this._EnsureMag() ? this._CreateMagChild(host.Hwnd, this.ViewW, this.ViewH) : 0

        if !mag && !this.PixelScaling {
            try host.Destroy()
            catch {
            }
            this._ReleaseMag()
            ShowToolTip(
                Lang("MSG_ZOOM_UNAVAILABLE", "Dynamic Zoom needs the Windows Magnification API (Windows 8 or later)."),
                2800
            )
            return
        }

        this.HostGui := host
        this.MagHwnd := mag
        this.ActiveCfg := cfg
        this.LastX := ""
        this.LastY := ""
        this.SourceX := ""
        this.SourceY := ""
        this.LastFrame := 0
        this.CurrentFactor := 1.0
        this.Closing := false
        this.TransitionFrom := 1.0
        this.TransitionTo := cfg.factor
        this.TransitionStart := A_TickCount

        ; Click-through has to be applied to the magnifier control as well: the
        ; host's WS_EX_TRANSPARENT only removes the host from hit-testing, and
        ; the child covers the whole host.
        if mag {
            this._SetChildClickThrough(mag)
            this._SetTransform(this.CurrentFactor)
        }
        this.SyncSpotlight(true)

        this.Active := true
        this.TimerCallback := ObjBindMethod(this, "_Tick")
        SetTimer(this.TimerCallback, cfg.interval)

        try
            this._Update(true)
        catch as caughtError {
            this.Stop()
            throw caughtError
        }
    }

    static Stop(immediate := false) {
        if !this.Active && !this.Closing
            return

        if immediate {
            this._Destroy()
            return
        }

        if this.Closing
            return

        this._AdvanceTransition()
        this.Active := false
        this.Closing := true
        this.TransitionFrom := this.CurrentFactor
        this.TransitionTo := 1.0
        this.TransitionStart := A_TickCount
    }

    static _Destroy() {
        this.Active := false
        this.Closing := false

        try {
            if IsObject(this.TimerCallback)
                SetTimer(this.TimerCallback, 0)
        } catch {
        }
        this.TimerCallback := ""

        this.TransitionStart := 0
        this.CurrentFactor := 1.0
        this.TransitionFrom := 1.0
        this.TransitionTo := 1.0

        ; Destroying the child first stops any further magnification before the
        ; host disappears, so no partially rendered frame can survive.
        if this.MagHwnd {
            try
                DllCall("user32\DestroyWindow", "Ptr", this.MagHwnd)
            catch {
            }
            this.MagHwnd := 0
        }

        if IsObject(this.HostGui) {
            try this.HostGui.Destroy()
            catch {
            }
            this.HostGui := ""
        }

        this._ReleaseMag()
        this._DestroyFrame()
        this.PixelScaling := false

        this.ActiveCfg := ""
        this.LastX := ""
        this.LastY := ""
        this.SourceX := ""
        this.SourceY := ""
        this.SourceW := 0
        this.SourceH := 0
        this.ViewW := 0
        this.ViewH := 0
    }

    ; Re-apply settings while the view is open. Only the factor can change
    ; without the view being rebuilt, and it is applied by re-scaling the
    ; magnifier control and recomputing the source rectangle.
    static Refresh(*) {
        if !this.Active
            return

        cfg := this.Config()
        this.ActiveCfg := cfg
        this.Closing := false
        this.TransitionFrom := cfg.factor
        this.TransitionTo := cfg.factor
        this.TransitionStart := 0
        this.CurrentFactor := cfg.factor
        this._SetTransform(cfg.factor)

        try
            this._Update(true)
        catch as caughtError {
            this.Stop()
            throw caughtError
        }
    }

    ; -----------------------------------------------------------------------
    ; Per-frame update
    ; -----------------------------------------------------------------------

    static _Tick(*) {
        if !this.Active && !this.Closing {
            try {
                if IsObject(this.TimerCallback)
                    SetTimer(this.TimerCallback, 0)
            } catch {
            }
            this.TimerCallback := ""
            return
        }

        try
            this._Update()
        catch as caughtError {
            this.Stop()
            throw caughtError
        }
    }

    static _Update(force := false) {
        if !this.Active && !this.Closing
            return
        context := CursorFx.EnterPhysicalCoordinates()
        try
            this._UpdatePhysical(force)
        finally
            CursorFx.RestoreCoordinates(context)
    }

    static _UpdatePhysical(force) {
        if !CursorFx.CursorPos(&mx, &my)
            return

        resized := this._ReadView()
        transitioning := this._AdvanceTransition()

        stationary := mx == this.LastX && my == this.LastY
        if !force && !resized && !transitioning && stationary && (!this.PixelScaling || A_TickCount - this.LastFrame < 32)
            return

        this.LastX := mx
        this.LastY := my

        if (force || resized)
            this._Layout()

        if this.PixelScaling
            this._DrawPixels(mx, my, this.CurrentFactor)
        else {
            if transitioning
                this._SetTransform(this.CurrentFactor)
            this._SetSource(mx, my, this.CurrentFactor, force || resized || transitioning)
        }

        if this.Closing && !this.TransitionStart
            this._Destroy()
    }

    static _AdvanceTransition() {
        if !this.TransitionStart
            return false

        fraction := Min(1.0, (A_TickCount - this.TransitionStart) / this.TransitionDuration)
        eased := fraction * fraction * (3 - 2 * fraction)
        this.CurrentFactor := this.TransitionFrom
            + (this.TransitionTo - this.TransitionFrom) * eased
        if fraction >= 1
            this.TransitionStart := 0
        return true
    }

    static _SourceRect(mx, my, factor, &left, &top, &width, &height) {
        width := Ceil(this.ViewW / factor)
        height := Ceil(this.ViewH / factor)
        left := Clamp(Round(mx - (mx - this.ViewX) / factor), this.ViewX, this.ViewX + this.ViewW - width)
        top := Clamp(Round(my - (my - this.ViewY) / factor), this.ViewY, this.ViewY + this.ViewH - height)
    }

    static _DrawPixels(mx, my, factor) {
        if !this._EnsureFrame()
            throw OSError(, "CreateDIBSection")
        this._SourceRect(mx, my, factor, &left, &top, &width, &height)
        hwnd := this.HostGui.Hwnd
        desktop := DllCall("user32\GetDC", "Ptr", 0, "Ptr")
        try {
            if !desktop
                throw OSError(, "GetDC")
            if desktop {
                DllCall("gdi32\SetStretchBltMode", "Ptr", this.FrameHdc, "Int", 3)
                if !DllCall("gdi32\StretchBlt", "Ptr", this.FrameHdc, "Int", 0, "Int", 0,
                    "Int", Round(width * factor), "Int", Round(height * factor), "Ptr", desktop,
                    "Int", left, "Int", top, "Int", width, "Int", height, "UInt", 0x00CC0020)
                    throw OSError(, "StretchBlt")
                point := Buffer(8), size := Buffer(8), origin := Buffer(8, 0)
                NumPut("Int", this.ViewX, "Int", this.ViewY, point)
                NumPut("Int", this.ViewW, "Int", this.ViewH, size)
                if !DllCall("user32\UpdateLayeredWindow", "Ptr", hwnd, "Ptr", 0, "Ptr", point,
                    "Ptr", size, "Ptr", this.FrameHdc, "Ptr", origin, "UInt", 0, "Ptr", 0, "UInt", 4)
                    throw OSError(, "UpdateLayeredWindow")
                this.LastFrame := A_TickCount
            }
        } finally {
            if desktop
                DllCall("user32\ReleaseDC", "Ptr", 0, "Ptr", desktop)
        }
    }

    static _EnsureFrame() {
        if this.FrameHdc && this.FrameWidth == this.ViewW && this.FrameHeight == this.ViewH
            return true
        this._DestroyFrame()
        header := Buffer(40, 0), bits := 0
        NumPut("UInt", 40, "Int", this.ViewW, "Int", -this.ViewH, "UShort", 1, "UShort", 32, header)
        this.FrameHdc := DllCall("gdi32\CreateCompatibleDC", "Ptr", 0, "Ptr")
        this.FrameBitmap := DllCall("gdi32\CreateDIBSection", "Ptr", this.FrameHdc,
            "Ptr", header, "UInt", 0, "Ptr*", &bits, "Ptr", 0, "UInt", 0, "Ptr")
        if !this.FrameHdc || !this.FrameBitmap {
            this._DestroyFrame()
            return false
        }
        this.FramePrevious := DllCall("gdi32\SelectObject", "Ptr", this.FrameHdc, "Ptr", this.FrameBitmap, "Ptr")
        this.FrameWidth := this.ViewW, this.FrameHeight := this.ViewH
        return true
    }

    static _DestroyFrame() {
        if this.FrameHdc {
            if this.FramePrevious
                DllCall("gdi32\SelectObject", "Ptr", this.FrameHdc, "Ptr", this.FramePrevious)
            DllCall("gdi32\DeleteDC", "Ptr", this.FrameHdc)
        }
        if this.FrameBitmap
            DllCall("gdi32\DeleteObject", "Ptr", this.FrameBitmap)
        this.FrameHdc := 0, this.FrameBitmap := 0, this.FramePrevious := 0
        this.FrameWidth := 0, this.FrameHeight := 0
    }

    ; Read the bounding rectangle of every monitor. Returns true when it
    ; differs from the one the current view was built for.
    static _ReadView() {
        x := 0
        y := 0
        w := 0
        h := 0
        CursorFx.VirtualScreen(&x, &y, &w, &h)

        changed := (w != this.ViewW || h != this.ViewH || x != this.ViewX || y != this.ViewY)

        this.ViewX := x
        this.ViewY := y
        this.ViewW := w
        this.ViewH := h

        return changed
    }

    ; Size the host and the magnifier control to the view rectangle and put
    ; the view in place. The magnifier control fills the host's client area, so
    ; its client origin is the view origin and the mapping in _SetSource()
    ; holds.
    static _Layout() {
        if IsObject(this.HostGui) {
            try
                this.HostGui.Move(this.ViewX, this.ViewY, this.ViewW, this.ViewH)
            catch {
            }
        }

        if this.MagHwnd {
            try
                DllCall(
                    "user32\SetWindowPos",
                    "Ptr", this.MagHwnd,
                    "Ptr", 0,
                    "Int", 0, "Int", 0,
                    "Int", this.ViewW, "Int", this.ViewH,
                    "UInt", 0x0002 | 0x0004 | 0x0010   ; SWP_NOMOVE|SWP_NOZORDER|SWP_NOACTIVATE
                )
            catch {
            }
        }
    }

    ; -----------------------------------------------------------------------
    ; Magnification API
    ; -----------------------------------------------------------------------

    static _EnsureMag() {
        if this.MagInitialized
            return true

        try {
            if !DllCall("LoadLibrary", "Str", "magnification.dll", "Ptr")
                return false

            if !DllCall("magnification\MagInitialize", "Int")
                return false
        } catch
            return false

        this.MagInitialized := true
        return true
    }

    static _ReleaseMag() {
        if !this.MagInitialized
            return

        try
            DllCall("magnification\MagUninitialize", "Int")
        catch {
        }

        this.MagInitialized := false
    }

    static _CreateMagChild(hostHwnd, width, height) {
        hInst := 0
        try
            hInst := DllCall("kernel32\GetModuleHandleW", "Ptr", 0, "Ptr")
        catch
            hInst := 0

        style := this.WS_CHILD | this.WS_VISIBLE

        try {
            return DllCall(
                "user32\CreateWindowExW",
                "UInt", 0,
                "Str", "Magnifier",
                "Str", "MagnifierWindow",
                "UInt", style,
                "Int", 0,
                "Int", 0,
                "Int", width,
                "Int", height,
                "Ptr", hostHwnd,
                "Ptr", 0,
                "Ptr", hInst,
                "Ptr", 0,
                "Ptr"
            )
        } catch
            return 0
    }

    static _SetChildClickThrough(hwnd) {
        try {
            exStyle := DllCall("user32\GetWindowLongPtrW", "Ptr", hwnd, "Int", -20, "Ptr")
            exStyle := exStyle | 0x20        ; WS_EX_TRANSPARENT
            DllCall("user32\SetWindowLongPtrW", "Ptr", hwnd, "Int", -20, "Ptr", exStyle, "Ptr")
        } catch {
        }
    }

    static SyncSpotlight(raise := false) {
        if !IsObject(this.HostGui)
            return
        windows := Spotlight.OverlayWindows()
        if this.MagHwnd
            this._ApplyFilter(windows)
        if raise {
            for hwnd in windows
                DllCall("user32\SetWindowPos", "Ptr", hwnd, "Ptr", -1,
                    "Int", 0, "Int", 0, "Int", 0, "Int", 0, "UInt", 0x13)
        }
    }

    static _ApplyFilter(windows) {
        exclude := Buffer((windows.Length + 1) * A_PtrSize)
        NumPut("Ptr", this.HostGui.Hwnd, exclude)
        for index, hwnd in windows
            NumPut("Ptr", hwnd, exclude, index * A_PtrSize)

        try
            return DllCall(
                "magnification\MagSetWindowFilterList",
                "Ptr", this.MagHwnd,
                "UInt", this.MW_FILTERMODE_EXCLUDE,
                "Int", windows.Length + 1,
                "Ptr", exclude.Ptr,
                "Int"
            ) != 0
        catch
            return false
    }

    static _SetTransform(factor) {
        if !this.MagHwnd
            return false

        matrix := Buffer(36, 0)
        NumPut("Float", factor, matrix, 0)
        NumPut("Float", factor, matrix, 16)
        NumPut("Float", 1.0, matrix, 32)

        try
            return DllCall(
                "magnification\MagSetWindowTransform",
                "Ptr", this.MagHwnd,
                "Ptr", matrix.Ptr,
                "Int"
            ) != 0
        catch
            return false
    }

    ; Point the magnifier control at the region of the desktop to show. The
    ; visible region is the view divided by the factor, held still under the
    ; cursor (see the header comment for the derivation).
    static _SetSource(mx, my, factor, force := false) {
        if !this.MagHwnd
            return

        this._SourceRect(mx, my, factor, &left, &top, &width, &height)

        if (!force) {
            if (left == this.SourceX && top == this.SourceY
                && width == this.SourceW && height == this.SourceH)
                return
        }

        rect := Buffer(16, 0)
        NumPut("Int", left, rect, 0)
        NumPut("Int", top, rect, 4)
        NumPut("Int", left + width, rect, 8)
        NumPut("Int", top + height, rect, 12)

        applied := false
        if A_PtrSize == 8
            applied := DllCall("magnification\MagSetWindowSource", "Ptr", this.MagHwnd, "Ptr", rect, "Int")
        else
            applied := DllCall("magnification\MagSetWindowSource", "Ptr", this.MagHwnd,
                "Int", left, "Int", top, "Int", left + width, "Int", top + height, "Int")

        if !applied
            return

        this.SourceX := left
        this.SourceY := top
        this.SourceW := width
        this.SourceH := height

        ; Ask the control for a frame of the new rectangle. The image is erased
        ; by the control itself, so the background is not painted over it.
        try
            DllCall("user32\InvalidateRect", "Ptr", this.MagHwnd, "Ptr", 0, "Int", 0)
    }

}
