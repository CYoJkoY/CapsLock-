#Requires AutoHotkey v2.0

; ---------------------------------------------------------------------------
; Spotlight (issue #75)
;
; A screen-sized translucent dark layer with a clear region that follows the
; physical cursor, so attention stays on the area around the pointer while the
; rest of the desktop remains visible through the dim layer.
;
; Rendering model
; ---------------
; Two overlay windows cooperate so the effect is both cheap and artifact free:
;
;   1. Dim layer   - a full-screen black window at constant alpha, clipped by a
;                    window region that removes the cut-out shape at the
;                    cursor. Because the hole is a *region*, the area inside it
;                    is genuinely absent from the window: fully clear and fully
;                    hit-test transparent, not merely "less dark".
;
;   2. Feather layer - a small square window, sized to the cut-out plus the
;                    softness, carrying a per-pixel alpha bitmap that ramps
;                    from transparent at the clear radius to the full dim
;                    alpha at the outer edge. It is rendered once per
;                    configuration change and then only *moved*, which is what
;                    keeps a soft edge affordable.
;
; The two are exact complements: the dim layer's hole ends at the outer radius,
; and the feather's alpha drops to zero at the same radius, so the sum of the
; two is continuous across the seam and no ring artifact appears.
;
; Input behaviour
; ---------------
; Both windows are WS_EX_TRANSPARENT (hit-testing skips them) and
; WS_EX_NOACTIVATE (showing them cannot take focus), so mouse and keyboard
; input reaches the applications underneath unchanged. No window beneath the
; overlay is modified in any way, so deactivation only has to destroy the two
; overlays.
; ---------------------------------------------------------------------------
class Spotlight {
    ; --- Runtime state ---
    static Active := false
    static DimGui := ""
    static FeatherGui := ""
    static ActiveCfg := ""
    static TimerCallback := ""
    static LastX := ""
    static LastY := ""

    ; --- Cached GDI state ---
    static HoleRegion := 0
    static HoleSignature := ""
    static HoleRegionX := 0
    static HoleRegionY := 0
    static ScreenRegion := 0
    static ViewX := 0
    static ViewY := 0
    static ViewW := 0
    static ViewH := 0

    static FeatherHdc := 0
    static FeatherBitmap := 0
    static FeatherPrevBitmap := 0
    static FeatherSignature := ""
    static FeatherSide := 0

    static BlendBuffer := ""
    static PointZero := ""

    static Progress := 1.0
    static Opacity := 1.0
    static OpacityFrom := 1.0
    static Expansion := 0.0
    static ExpansionFrom := 0.0
    static ExpansionTo := 0.0
    static TransitionFrom := 0
    static TransitionTo := 1
    static TransitionStart := 0
    static TransitionDuration := 200
    static AnimHdc := 0
    static AnimBitmap := 0
    static AnimPrevious := 0
    static AnimWidth := 0
    static AnimHeight := 0

    ; Corner radius of the rounded shape, as a fraction of its half-size.
    static RoundedCornerRatio := 0.45

    static IsActive() => this.Active

    ; -----------------------------------------------------------------------
    ; Configuration
    ; -----------------------------------------------------------------------

    ; Every value is clamped here, so a hand-edited Config.ini can never put
    ; the renderer into a state it cannot draw.
    static Config() {
        radius := Clamp(this._Int(AppState.SpotlightRadius, 180), 40, 900)
        softness := Clamp(this._Int(AppState.SpotlightSoftness, 60), 0, 250)
        darkness := Clamp(this._Int(AppState.SpotlightDarkness, 55), 5, 95)

        shape := StrLower(Trim(String(AppState.SpotlightShape)))
        if (shape != "circle" && shape != "rounded" && shape != "square")
            shape := "circle"

        interval := Clamp(this._Int(AppState.SpotlightUpdateInterval, 16), 8, 100)
        animated := AppState.SpotlightAnimation ? true : false

        return {
            radius: radius,
            softness: softness,
            darkness: darkness,
            shape: shape,
            interval: interval,
            animated: animated,
            alpha: Round(darkness / 100 * 255),
            outer: radius + softness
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
        mode := StrLower(Trim(String(AppState.SpotlightActivation)))

        if (mode == "hold")
            this.Start()
        else
            this.Toggle()
    }

    static HandleUp(*) {
        mode := StrLower(Trim(String(AppState.SpotlightActivation)))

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
        context := CursorFx.EnterPhysicalCoordinates()
        try
            this._Start()
        finally
            CursorFx.RestoreCoordinates(context)
    }

    static Prepare(*) {
        cfg := this.Config()
        if cfg.softness <= 0 {
            this._DestroyFeatherBitmap()
            return true
        }
        return this._BuildFeatherBitmap(cfg)
    }

    static _Start() {
        if IsObject(this.DimGui) {
            this.Active := true
            this._Transition(1)
            return
        }
        cfg := this.Config()

        vx := 0
        vy := 0
        vw := 0
        vh := 0
        CursorFx.VirtualScreen(&vx, &vy, &vw, &vh)

        if (vw <= 0 || vh <= 0)
            return

        outer := cfg.outer
        side := outer * 2

        if !this._EnsureBuffers()
            return

        dim := ""
        try {
            dim := CursorFx.CreateOverlay("+E0x80000")
            dim.BackColor := "0x000000"
            CursorFx.SetCaptureExcluded(dim.Hwnd, CursorFx.CanExcludeFromCapture())
            CursorFx.SetAlpha(dim.Hwnd, 0)
            dim.Show("x" vx " y" vy " w" vw " h" vh " NoActivate")
        } catch {
            try {
                if IsObject(dim)
                    dim.Destroy()
            } catch {
            }
            return
        }

        this.DimGui := dim
        this.FeatherGui := ""
        this.ActiveCfg := cfg
        this.LastX := ""
        this.LastY := ""
        this.ViewW := 0
        this.ViewH := 0

        if (cfg.softness > 0) {
            feather := ""
            try {
                feather := CursorFx.CreateOverlay("+E0x80000")
                CursorFx.SetCaptureExcluded(feather.Hwnd, CursorFx.CanExcludeFromCapture())
                feather.Show("x" (vx - side) " y" vy " w" side " h" side " NoActivate")
            } catch {
                feather := ""
            }

            if IsObject(feather) {
                if this._PrepareFeather(feather, cfg)
                    this.FeatherGui := feather
                else
                    try feather.Destroy()
            }
        }

        this.Active := true
        this.Progress := cfg.animated ? 0.0 : 1.0
        this.Opacity := 1.0
        this.Expansion := cfg.animated ? 0.15 : 0.0
        this._Transition(1)
        this.TimerCallback := ObjBindMethod(this, "_Tick")
        SetTimer(this.TimerCallback, cfg.interval)
        this._Update(true)
        Zoom.SyncSpotlight(true)
    }

    ; Tear the effect down. Nothing underneath the overlay was ever modified,
    ; so removing the two windows fully restores the desktop.
    static Stop(immediate := false) {
        if immediate {
            this._Destroy(true)
            return
        }

        if !this.Active
            return

        cfg := IsObject(this.ActiveCfg) ? this.ActiveCfg : this.Config()
        this.Active := false
        if cfg.animated {
            this._Transition(0)
            return
        }

        this._Destroy()
    }

    static _Destroy(releaseCache := false) {
        try {
            if IsObject(this.TimerCallback)
                SetTimer(this.TimerCallback, 0)
        } catch {
        }
        this.TimerCallback := ""
        this.TransitionStart := 0

        if IsObject(this.FeatherGui) {
            try this.FeatherGui.Destroy()
            catch {
            }
            this.FeatherGui := ""
        }

        if IsObject(this.DimGui) {
            try this.DimGui.Destroy()
            catch {
            }
            this.DimGui := ""
        }

        if releaseCache
            this._DestroyFeatherBitmap()
        this._DestroyAnimationSurface()

        if this.HoleRegion {
            try DllCall("gdi32\DeleteObject", "Ptr", this.HoleRegion)
            catch {
            }
            this.HoleRegion := 0
            this.HoleSignature := ""
        }
        if this.ScreenRegion
            DllCall("gdi32\DeleteObject", "Ptr", this.ScreenRegion)
        this.ScreenRegion := 0

        this.Active := false
        this.ActiveCfg := ""
        this.LastX := ""
        this.LastY := ""
        Zoom.SyncSpotlight()
    }

    ; Re-apply the current settings without blinking the effect off and on.
    static Refresh(*) {
        if !IsObject(this.DimGui) {
            this.Prepare()
            return
        }

        cfg := this.Config()
        this.ActiveCfg := cfg
        if !cfg.animated {
            this.Progress := this.Active ? 1.0 : 0.0
            this.Opacity := this.Progress
            this.Expansion := 0.0
            this.TransitionStart := 0
            if !this.Active {
                this._Destroy()
                return
            }
        }

        ; Force the cached hole region to be rebuilt with the new geometry.
        this.HoleSignature := ""

        side := cfg.outer * 2

        if (cfg.softness <= 0) {
            if IsObject(this.FeatherGui) {
                try this.FeatherGui.Destroy()
                catch {
                }
                this.FeatherGui := ""
            }
            this._DestroyFeatherBitmap()
        } else {
            if !IsObject(this.FeatherGui) {
                try {
                    this.FeatherGui := CursorFx.CreateOverlay("+E0x80000")
                    CursorFx.SetCaptureExcluded(this.FeatherGui.Hwnd, CursorFx.CanExcludeFromCapture())
                } catch {
                    this.FeatherGui := ""
                }
            }

            if IsObject(this.FeatherGui) {
                ; Re-showing with explicit geometry resizes the window, which
                ; UpdateLayeredWindow has to match.
                try
                    this.FeatherGui.Show("x-4000 y-4000 w" side " h" side " NoActivate")
                catch {
                }

                if !this._PrepareFeather(this.FeatherGui, cfg) {
                    try this.FeatherGui.Destroy()
                    catch {
                    }
                    this.FeatherGui := ""
                }
            }
        }

        this._Update(true)
        Zoom.SyncSpotlight(true)
    }

    ; -----------------------------------------------------------------------
    ; Per-frame update
    ; -----------------------------------------------------------------------

    static _Tick(*) {
        if !IsObject(this.DimGui) {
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
        catch {
        }
    }

    static _Update(force := false) {
        if !IsObject(this.DimGui)
            return
        context := CursorFx.EnterPhysicalCoordinates()
        try
            this._UpdatePhysical(force)
        finally
            CursorFx.RestoreCoordinates(context)
    }

    static _Transition(target) {
        this._AdvanceTransition()
        this.TransitionFrom := this.Progress
        this.OpacityFrom := this.Opacity
        this.ExpansionFrom := this.Expansion
        this.ExpansionTo := target == 1 ? 0.0 : this.Expansion + 0.75
        this.TransitionTo := target
        this.TransitionStart := this.Progress == target && this.Opacity == target
            && this.Expansion == this.ExpansionTo ? 0 : A_TickCount
    }

    static _AdvanceTransition() {
        if !this.TransitionStart
            return false
        fraction := Min(1.0, (A_TickCount - this.TransitionStart) / this.TransitionDuration)
        eased := fraction * fraction * (3 - 2 * fraction)
        this.Progress := this.TransitionFrom + (this.TransitionTo - this.TransitionFrom) * eased
        this.Opacity := this.OpacityFrom + (this.TransitionTo - this.OpacityFrom) * eased
        this.Expansion := this.ExpansionFrom + (this.ExpansionTo - this.ExpansionFrom) * eased
        if fraction >= 1
            this.TransitionStart := 0
        return true
    }

    static _UpdatePhysical(force) {
        transitioning := this._AdvanceTransition()
        if !this.Active && !this.TransitionStart && this.Opacity <= 0 {
            this._Destroy()
            return
        }
        if !CursorFx.CursorPos(&mx, &my)
            return

        CursorFx.VirtualScreen(&vx, &vy, &vw, &vh)
        resized := vx != this.ViewX || vy != this.ViewY || vw != this.ViewW || vh != this.ViewH
        if resized {
            this.ViewX := vx, this.ViewY := vy, this.ViewW := vw, this.ViewH := vh
            this.DimGui.Move(vx, vy, vw, vh)
            if this.ScreenRegion
                DllCall("gdi32\DeleteObject", "Ptr", this.ScreenRegion)
            this.ScreenRegion := DllCall("gdi32\CreateRectRgn", "Int", 0, "Int", 0, "Int", vw, "Int", vh, "Ptr")
        }

        ; Frame pacing: an idle cursor produces no work at all, so leaving the
        ; effect on costs nothing while the pointer is still.
        if (!force && !resized && !transitioning && mx == this.LastX && my == this.LastY)
            return

        this.LastX := mx
        this.LastY := my

        cfg := IsObject(this.ActiveCfg) ? this.ActiveCfg : this.Config()
        outer := Round(cfg.outer * (1 + this.Expansion))
        CursorFx.SetAlpha(this.DimGui.Hwnd, Round(cfg.alpha * this.Opacity))
        NumPut("UChar", Round(255 * this.Opacity), this.BlendBuffer, 2)

        if IsObject(this.DimGui) {
            geometry := {outer: outer, shape: cfg.shape}
            region := this._BuildDimRegion(mx, my, geometry)

            if region {
                applied := false
                try
                    applied := DllCall(
                        "user32\SetWindowRgn",
                        "Ptr", this.DimGui.Hwnd,
                        "Ptr", region,
                        "Int", 1,
                        "Int"
                    ) != 0
                catch
                    applied := false

                ; The system owns the region only once SetWindowRgn succeeds.
                if !applied
                    try DllCall("gdi32\DeleteObject", "Ptr", region)
            }
        }

        if IsObject(this.FeatherGui) {
            if outer != cfg.outer
                this._DrawTransitionFeather(mx, my, outer)
            else if transitioning || force || resized
                this._PresentFeather(this.FeatherHdc, mx - outer, my - outer, outer * 2, outer * 2)
            else
                this.FeatherGui.Move(mx - outer, my - outer)
        }
        if !this.TransitionStart && this.Active && this.AnimHdc
            this._DestroyAnimationSurface()
    }

    static OverlayWindows() {
        windows := []
        if IsObject(this.DimGui)
            windows.Push(this.DimGui.Hwnd)
        if IsObject(this.FeatherGui)
            windows.Push(this.FeatherGui.Hwnd)
        return windows
    }

    static _PresentFeather(hdc, x, y, width, height) {
        point := Buffer(8), size := Buffer(8)
        NumPut("Int", x, "Int", y, point)
        NumPut("Int", width, "Int", height, size)
        return DllCall("user32\UpdateLayeredWindow", "Ptr", this.FeatherGui.Hwnd,
            "Ptr", 0, "Ptr", point, "Ptr", size, "Ptr", hdc, "Ptr", this.PointZero,
            "UInt", 0, "Ptr", this.BlendBuffer, "UInt", 2, "Int")
    }

    static _DrawTransitionFeather(mx, my, outer) {
        if !this._EnsureAnimationSurface()
            return
        left := Max(this.ViewX, mx - outer), top := Max(this.ViewY, my - outer)
        width := Min(this.ViewX + this.ViewW, mx + outer) - left
        height := Min(this.ViewY + this.ViewH, my + outer) - top
        if width <= 0 || height <= 0
            return
        DllCall("gdi32\IntersectClipRect", "Ptr", this.AnimHdc, "Int", 0, "Int", 0, "Int", width, "Int", height)
        DllCall("gdi32\SetStretchBltMode", "Ptr", this.AnimHdc, "Int", 3)
        DllCall("gdi32\StretchBlt", "Ptr", this.AnimHdc,
            "Int", mx - outer - left, "Int", my - outer - top, "Int", outer * 2, "Int", outer * 2,
            "Ptr", this.FeatherHdc, "Int", 0, "Int", 0, "Int", this.FeatherSide, "Int", this.FeatherSide,
            "UInt", 0x00CC0020)
        DllCall("gdi32\SelectClipRgn", "Ptr", this.AnimHdc, "Ptr", 0)
        this._PresentFeather(this.AnimHdc, left, top, width, height)
    }

    static _EnsureAnimationSurface() {
        if this.AnimHdc && this.AnimWidth == this.ViewW && this.AnimHeight == this.ViewH
            return true
        this._DestroyAnimationSurface()
        header := Buffer(40, 0), bits := 0
        NumPut("UInt", 40, "Int", this.ViewW, "Int", -this.ViewH,
            "UShort", 1, "UShort", 32, header)
        this.AnimHdc := DllCall("gdi32\CreateCompatibleDC", "Ptr", 0, "Ptr")
        this.AnimBitmap := DllCall("gdi32\CreateDIBSection", "Ptr", this.AnimHdc,
            "Ptr", header, "UInt", 0, "Ptr*", &bits, "Ptr", 0, "UInt", 0, "Ptr")
        if !this.AnimHdc || !this.AnimBitmap {
            this._DestroyAnimationSurface()
            return false
        }
        this.AnimPrevious := DllCall("gdi32\SelectObject", "Ptr", this.AnimHdc, "Ptr", this.AnimBitmap, "Ptr")
        this.AnimWidth := this.ViewW, this.AnimHeight := this.ViewH
        return true
    }

    static _DestroyAnimationSurface() {
        if this.AnimHdc {
            if this.AnimPrevious
                DllCall("gdi32\SelectObject", "Ptr", this.AnimHdc, "Ptr", this.AnimPrevious)
            DllCall("gdi32\DeleteDC", "Ptr", this.AnimHdc)
        }
        if this.AnimBitmap
            DllCall("gdi32\DeleteObject", "Ptr", this.AnimBitmap)
        this.AnimHdc := 0, this.AnimBitmap := 0, this.AnimPrevious := 0
        this.AnimWidth := 0, this.AnimHeight := 0
    }

    ; -----------------------------------------------------------------------
    ; Dim layer region
    ; -----------------------------------------------------------------------

    ; Full virtual screen minus the cut-out at the cursor, in window-relative
    ; coordinates (the overlay sits at the virtual screen origin).
    static _BuildDimRegion(mx, my, cfg) {
        vx := 0
        vy := 0
        vw := 0
        vh := 0
        CursorFx.VirtualScreen(&vx, &vy, &vw, &vh)

        hx := mx - vx
        hy := my - vy
        outer := cfg.outer
        corner := Round(outer * this.RoundedCornerRatio)
        signature := cfg.shape "|" outer

        if (!this.HoleRegion || this.HoleSignature != signature) {
            if this.HoleRegion
                DllCall("gdi32\DeleteObject", "Ptr", this.HoleRegion)

            this.HoleRegion := CursorFx.CreateShapeRegion(
                cfg.shape,
                hx - outer, hy - outer, hx + outer, hy + outer,
                corner
            )
            this.HoleSignature := signature
            this.HoleRegionX := hx
            this.HoleRegionY := hy
        } else if (hx != this.HoleRegionX || hy != this.HoleRegionY) {
            ; Moving an existing region is far cheaper than rebuilding it.
            DllCall(
                "gdi32\OffsetRgn",
                "Ptr", this.HoleRegion,
                "Int", hx - this.HoleRegionX,
                "Int", hy - this.HoleRegionY,
                "Int"
            )
            this.HoleRegionX := hx
            this.HoleRegionY := hy
        }

        if !this.HoleRegion
            return 0

        screen := this.ScreenRegion
        if !screen
            return 0

        combined := DllCall("gdi32\CreateRectRgn", "Int", 0, "Int", 0, "Int", 0, "Int", 0, "Ptr")
        if !combined {
            return 0
        }

        ; RGN_DIFF: the screen rectangle with the cut-out removed.
        DllCall(
            "gdi32\CombineRgn",
            "Ptr", combined,
            "Ptr", screen,
            "Ptr", this.HoleRegion,
            "Int", 4,
            "Int"
        )
        return combined
    }

    ; -----------------------------------------------------------------------
    ; Feather layer
    ; -----------------------------------------------------------------------

    static _EnsureBuffers() {
        if IsObject(this.BlendBuffer) && IsObject(this.PointZero)
            return true

        try {
            ; BLENDFUNCTION for UpdateLayeredWindow:
            ;   BlendOp = AC_SRC_OVER, SourceConstantAlpha = 255 (use the
            ;   per-pixel values), AlphaFormat = AC_SRC_ALPHA.
            blend := Buffer(8, 0)
            NumPut("UChar", 0, blend, 0)
            NumPut("UChar", 0, blend, 1)
            NumPut("UChar", 255, blend, 2)
            NumPut("UChar", 1, blend, 3)

            this.BlendBuffer := blend
            this.PointZero := Buffer(8, 0)
            return true
        } catch
            return false
    }

    static _PrepareFeather(feather, cfg) {
        if !this._BuildFeatherBitmap(cfg)
            return false

        try {
            if !DllCall(
                "user32\UpdateLayeredWindow",
                "Ptr", feather.Hwnd,
                "Ptr", 0,                   ; hdcDst  - default palette
                "Ptr", 0,                   ; pptDst  - keep current position
                "Ptr", 0,                   ; psize   - keep current size
                "Ptr", this.FeatherHdc,
                "Ptr", this.PointZero.Ptr,  ; pptSrc  - (0, 0)
                "UInt", 0,                  ; crKey
                "Ptr", this.BlendBuffer.Ptr,
                "UInt", 2,                  ; ULW_ALPHA
                "Int"
            )
                return false
        } catch
            return false

        this.FeatherSide := cfg.outer * 2
        return true
    }

    static _BuildFeatherBitmap(cfg) {
        side := cfg.outer * 2
        if (side < 8)
            side := 8

        signature := cfg.shape "|" cfg.radius "|" cfg.softness "|" cfg.alpha "|" side

        ; The gradient only depends on the configuration, so a cursor move
        ; never has to repaint it.
        if (signature == this.FeatherSignature && this.FeatherBitmap)
            return true

        this._DestroyFeatherBitmap()

        hdcScreen := 0
        hdc := 0
        bmp := 0

        try {
            hdcScreen := DllCall("user32\GetDC", "Ptr", 0, "Ptr")
            hdc := DllCall("gdi32\CreateCompatibleDC", "Ptr", hdcScreen, "Ptr")
            if !hdc
                throw Error("CreateCompatibleDC failed")

            stride := side * 4

            ; Zero-filled: for a black overlay the premultiplied RGB is zero
            ; everywhere, so only the alpha byte ever needs writing.
            pixels := Buffer(stride * side, 0)
            this._PaintFeather(pixels, side, cfg)

            bmi := Buffer(40, 0)
            NumPut("UInt", 40, bmi, 0)   ; biSize
            NumPut("Int", side, bmi, 4)   ; biWidth
            NumPut("Int", -side, bmi, 8)   ; biHeight (negative = top-down)
            NumPut("UShort", 1, bmi, 12)  ; biPlanes
            NumPut("UShort", 32, bmi, 14)  ; biBitCount
            NumPut("UInt", 0, bmi, 16)  ; biCompression = BI_RGB

            bmp := DllCall("gdi32\CreateCompatibleBitmap", "Ptr", hdc, "Int", side, "Int", side, "Ptr")
            if !bmp
                throw Error("CreateCompatibleBitmap failed")

            if !DllCall(
                "gdi32\SetDIBits",
                "Ptr", hdc,
                "Ptr", bmp,
                "UInt", 0,
                "UInt", side,
                "Ptr", pixels.Ptr,
                "Ptr", bmi.Ptr,
                "UInt", 0,                  ; DIB_RGB_COLORS
                "Int"
            )
                throw Error("SetDIBits failed")

            prev := DllCall("gdi32\SelectObject", "Ptr", hdc, "Ptr", bmp, "Ptr")

            this.FeatherHdc := hdc
            this.FeatherBitmap := bmp
            this.FeatherPrevBitmap := prev
            this.FeatherSignature := signature
            this.FeatherSide := side
            return true
        } catch {
            if bmp
                try DllCall("gdi32\DeleteObject", "Ptr", bmp)
            if hdc
                try DllCall("gdi32\DeleteDC", "Ptr", hdc)

            this.FeatherHdc := 0
            this.FeatherBitmap := 0
            this.FeatherPrevBitmap := 0
            this.FeatherSignature := ""
            this.FeatherSide := 0
            return false
        } finally {
            if hdcScreen
                try DllCall("user32\ReleaseDC", "Ptr", 0, "Ptr", hdcScreen)
        }
    }

    static _DestroyFeatherBitmap() {
        ; Restore the previous bitmap first: a DC still holding a selected
        ; bitmap cannot be deleted safely.
        if this.FeatherHdc {
            if this.FeatherPrevBitmap
                try DllCall("gdi32\SelectObject", "Ptr", this.FeatherHdc, "Ptr", this.FeatherPrevBitmap, "Ptr")
            try DllCall("gdi32\DeleteDC", "Ptr", this.FeatherHdc)
        }

        if this.FeatherBitmap
            try DllCall("gdi32\DeleteObject", "Ptr", this.FeatherBitmap)

        this.FeatherHdc := 0
        this.FeatherBitmap := 0
        this.FeatherPrevBitmap := 0
        this.FeatherSignature := ""
        this.FeatherSide := 0
    }

    ; Writes the radial alpha ramp. Only rows and columns that intersect the
    ; feather band are visited, which keeps the rebuild to a few tens of
    ; thousands of pixels instead of the whole square.
    static _PaintFeather(pixels, side, cfg) {
        radius := cfg.radius
        softness := cfg.softness
        alpha := cfg.alpha
        shape := cfg.shape
        outer := cfg.outer

        stride := side * 4
        centre := outer
        cornerOuter := Round(outer * this.RoundedCornerRatio)

        loop side {
            py := A_Index - 1
            dy := py - centre

            outerHalf := CursorFx.HalfWidthAt(shape, outer, cornerOuter, dy)
            if (outerHalf < 0)
                continue

            xFrom := Max(0, Ceil(centre - outerHalf))
            xTo := Min(side - 1, Floor(centre + outerHalf))
            if (xTo < xFrom)
                continue

            rowBase := py * stride

            loop (xTo - xFrom + 1) {
                px := xFrom + A_Index - 1
                dx := px - centre

                m := this._BandParameter(shape, dx, dy, outer, radius, softness, cornerOuter)

                ; m <= 0 is the fully clear core, m > 1 is outside the band and
                ; already handled by the dim layer.
                if (m <= 0 || m > 1)
                    continue

                ; Smoothstep keeps the ramp from showing a visible crease at
                ; either end of the band.
                eased := m * m * (3 - 2 * m)
                a := Round(alpha * eased)

                if (a <= 0)
                    continue
                if (a > 255)
                    a := 255

                NumPut("UChar", a, pixels, rowBase + px * 4 + 3)
            }
        }
    }

    ; Normalized position inside the feather band: 0 on the clear boundary,
    ; 1 on the outer boundary.
    ;
    ; For every shape the inner boundary is the outer boundary offset inward by
    ; exactly "softness": a circle stays a circle, a square stays a square, and
    ; a rounded rectangle keeps its family with its corners reduced by the same
    ; amount. That is what makes the bitmap and the dim-layer hole agree.
    static _BandParameter(shape, dx, dy, outer, radius, softness, cornerOuter) {
        if (shape == "circle")
            return (Sqrt(dx * dx + dy * dy) - radius) / softness

        adx := Abs(dx)
        ady := Abs(dy)

        if (shape == "square")
            return (Max(adx, ady) - radius) / softness

        ; rounded: signed distance to the outer rounded rectangle.
        ux := Max(adx - (outer - cornerOuter), 0)
        uy := Max(ady - (outer - cornerOuter), 0)
        sd := Sqrt(ux * ux + uy * uy) - cornerOuter

        return 1 + sd / softness
    }
}
