#Requires AutoHotkey v2.0

global _DIS_OffHWND  := 20 + A_PtrSize - 4
global _DIS_OffHDC   := _DIS_OffHWND + A_PtrSize
global _DIS_OffRECT  := _DIS_OffHDC  + A_PtrSize

global _ODS_SELECTED    := 0x0001
global _ODS_DISABLED    := 0x0004
global _ODS_FOCUS       := 0x0010
global _ODS_HOTLIGHT    := 0x0040

class ThemeHelper {
    static _btnData         := Map()
    static _brushCache      := Map()
    static _penCache        := Map()
    static _dcBrush         := 0
    static _dcHollowBrush   := 0
    static _hooked          := false
    static _dimControls     := Map()
    static _surfaceControls := Map()
    static _headerSubclasses := Map()
    static _fontCache       := Map()
    static _fontProbe       := Map()

    ; True while the dark palette is active. Shared helpers use this instead of
    ; hard-coding dark-only behaviour so both themes stay consistent.
    static IsDark() => Theme.IsDark()

    ; Maps a semantic uxtheme role to the class name used by the active theme.
    ; Returns an empty string for the light theme, which restores the system
    ; (light) rendering instead of forcing the DarkMode_* classes.
    static ThemeClass(role) {
        if !this.IsDark()
            return ""

        switch role {
            case "explorer":  return "DarkMode_Explorer"
            case "cfd":       return "DarkMode_CFD"
            case "itemsview": return "DarkMode_ItemsView"
            default:          return "DarkMode_Explorer"
        }
    }

    ; Applies (or clears) a uxtheme class on a window/control.
    static _SetWindowTheme(hwnd, themeClass) {
        if (themeClass == "") {
            ; Empty strings restore the default system theme.
            try DllCall("uxtheme\SetWindowTheme", "ptr", hwnd, "wstr", "", "wstr", "")
        } else {
            try DllCall("uxtheme\SetWindowTheme", "ptr", hwnd, "wstr", themeClass, "ptr", 0)
        }
    }

    static StyleGui(myGui) {
        myGui.BackColor := Theme.Background
        myGui.SetFont("s10 c" Theme.Text, this.UIStack())
        myGui.MarginX := Theme.SpaceL
        myGui.MarginY := Theme.SpaceL
    }

    ; Resolve the first installed reading face. AHK passes the whole list to
    ; GDI only for the first name, so pick one concrete family per render.
    static ReadingStack() {
        for face in ["Source Han Sans SC", "Noto Sans CJK SC", "Microsoft YaHei UI", "Segoe UI"]
            if this.HasFont(face)
                return face
        return "Segoe UI"
    }

    static SerifStack() {
        for face in ["Source Han Serif SC", "Noto Serif CJK SC", "Songti SC", "Georgia"]
            if this.HasFont(face)
                return face
        return this.ReadingStack()
    }

    static MonoStack() {
        for face in ["JetBrains Mono", "Cascadia Code", "Consolas"]
            if this.HasFont(face)
                return face
        return this.ReadingStack()
    }

    static UIStack() => this.ReadingStack()

    static HasFont(name) {
        if this._fontProbe.Has(name)
            return this._fontProbe[name]

        found := false
        hdc := 0
        font := 0
        try {
            hdc := DllCall("gdi32\CreateCompatibleDC", "ptr", 0, "ptr")
            if hdc {
                font := DllCall(
                    "gdi32\CreateFontW",
                    "int", -Round(16 * A_ScreenDPI / 96),
                    "int", 0, "int", 0, "int", 0, "int", 400,
                    "uint", 0, "uint", 0, "uint", 0, "uint", -1,
                    "uint", 0, "uint", 0, "uint", 5, "uint", 0,
                    "str", name, "ptr"
                )
                if font {
                    old := DllCall("gdi32\SelectObject", "ptr", hdc, "ptr", font, "ptr")
                    buf := Buffer(64, 0)
                    got := DllCall(
                        "gdi32\GetTextFaceW",
                        "ptr", hdc, "int", 32, "ptr", buf, "int"
                    )
                    found := got > 0 && StrGet(buf, "UTF-16") == name
                    DllCall("gdi32\SelectObject", "ptr", hdc, "ptr", old, "ptr")
                }
            }
        } catch {
            found := false
        }
        if font
            DllCall("gdi32\DeleteObject", "ptr", font)
        if hdc
            DllCall("gdi32\DeleteDC", "ptr", hdc)

        this._fontProbe[name] := found
        return found
    }

    ; Lazily create one serif face for owner-drawn labels (buttons, menu rows).
    static DrawFont(size, weight := 400) {
        key := "ui:" . size . ":" . weight
        if !this._fontCache.Has(key) {
            face := this.ReadingStack()
            this._fontCache[key] := DllCall(
                "gdi32\CreateFontW",
                "int", -Round(size * A_ScreenDPI / 96),
                "int", 0,
                "int", 0,
                "int", 0,
                "int", weight,
                "uint", 0,
                "uint", 0,
                "uint", 0,
                "uint", -1,
                "uint", 0,
                "uint", 0,
                "uint", 5,
                "uint", 0,
                "str", face,
                "ptr"
            )
        }
        return this._fontCache[key]
    }

    static SerifFont(size, weight := 600) {
        key := "serif:" . size . ":" . weight
        if !this._fontCache.Has(key) {
            face := this.SerifStack()
            this._fontCache[key] := DllCall(
                "gdi32\CreateFontW",
                "int", -Round(size * A_ScreenDPI / 96),
                "int", 0,
                "int", 0,
                "int", 0,
                "int", weight,
                "uint", 0,
                "uint", 0,
                "uint", 0,
                "uint", -1,
                "uint", 0,
                "uint", 0,
                "uint", 5,
                "uint", 0,
                "str", face,
                "ptr"
            )
        }
        return this._fontCache[key]
    }

    static _EnsureHooks() {
        if !this._hooked {
            OnMessage(0x002B, _ThemeHelper_DrawItem)
            OnMessage(0x0133, _ThemeHelper_CtlColorStatic)
            this._hooked := true
        }
    }

    static GetBrush(cref) {
        if !this._brushCache.Has(cref)
            this._brushCache[cref] := DllCall("gdi32\CreateSolidBrush", "uint", cref, "ptr")
        return this._brushCache[cref]
    }

    static GetPen(cref, width := 1) {
        key := cref . ":" . width
        if !this._penCache.Has(key)
            this._penCache[key] := DllCall("gdi32\CreatePen", "int", 0, "int", width, "uint", cref, "ptr")
        return this._penCache[key]
    }

    ; GetWindowLongPtr and SetWindowLongPtr only exist in 64-bit user32; the
    ; 32-bit exports are the LONG-sized GetWindowLongW/SetWindowLongW pair. AutoHotkey
    ; resolves neither from a bare name there, so the x86 build used to abort with
    ; "Call to nonexistent function" on the first themed control.
    static _GetWindowStyle(hwnd) {
        static functionName := A_PtrSize == 8 ? "GetWindowLongPtr" : "GetWindowLongW"
        return DllCall(functionName, "ptr", hwnd, "int", -16, "ptr")
    }

    static _SetWindowStyle(hwnd, style) {
        static functionName := A_PtrSize == 8 ? "SetWindowLongPtr" : "SetWindowLongW"
        DllCall(functionName, "ptr", hwnd, "int", -16, "ptr", style)
    }

    static StyleButton(ctrl, style := "secondary", parentBg := "") {
        bgColor := this.ButtonColor(style)
        fgColor := this.ButtonTextColor(style)
        if (parentBg == "")
            parentBg := Theme.Background

        hwnd := ctrl.Hwnd

        try DllCall("uxtheme\SetWindowTheme", "ptr", hwnd, "ptr", 0, "ptr", 0)

        wstyle := this._GetWindowStyle(hwnd)
        this._SetWindowStyle(hwnd, wstyle | 0x0000000B)

        cref := this.RgbToColorRef(bgColor)
        this._btnData[hwnd] := {
            cref: cref,
            fgRef: this.RgbToColorRef(fgColor),
            parentBgRef: this.RgbToColorRef(parentBg),
            parentBg: parentBg,
            style: style,
            text: ctrl.Text
        }

        this._EnsureHooks()
        ctrl.Redraw()
    }

    static SetButtonStyle(ctrl, style, parentBg := "") {
        if !IsObject(ctrl)
            return
        hwnd := ctrl.Hwnd
        bgColor := this.ButtonColor(style)
        fgColor := this.ButtonTextColor(style)
        if (parentBg == "") {
            if this._btnData.Has(hwnd) {
                parentBg := this._btnData[hwnd].parentBg
                parentBgRef := this._btnData[hwnd].parentBgRef
            } else {
                parentBg := Theme.Background
                parentBgRef := this.RgbToColorRef(parentBg)
            }
        } else {
            parentBgRef := this.RgbToColorRef(parentBg)
        }

        cref := this.RgbToColorRef(bgColor)
        this._btnData[hwnd] := {
            cref: cref,
            fgRef: this.RgbToColorRef(fgColor),
            parentBgRef: parentBgRef,
            parentBg: parentBg,
            style: style,
            text: ctrl.Text
        }
        ctrl.Redraw()
    }

    static ButtonColor(style := "secondary") {
        switch style {
            case "primary":    return Theme.Cinnabar
            case "tonal", "nav-active": return Theme.PrimaryContainer
            case "nav":        return Theme.Background
            default:           return Theme.Surface
        }
    }

    ; Filled primary actions use the contrasting on-primary color. Destructive
    ; actions stay low-emphasis and use the semantic error color for their label.
    static ButtonTextColor(style := "secondary") {
        switch style {
            case "primary":               return Theme.OnPrimary
            case "danger":                return Theme.Error
            case "tonal", "nav-active":   return Theme.OnPrimaryContainer
            case "nav":                   return Theme.TextSecondary
            default:                      return Theme.Text
        }
    }

    static RgbToColorRef(colorStr) {
        rgb := Integer(colorStr)
        return ((rgb & 0xFF) << 16) | (rgb & 0xFF00) | ((rgb >> 16) & 0xFF)
    }

    static ShadeColor(cref, state) {
        r := cref & 0xFF
        g := (cref >> 8) & 0xFF
        b := (cref >> 16) & 0xFF
        if (state & _ODS_SELECTED) {
            factor := this.IsDark() ? 0.88 : 0.93
            r := Integer(r * factor)
            g := Integer(g * factor)
            b := Integer(b * factor)
        } else if (state & _ODS_HOTLIGHT) {
            ; A light ink wash keeps hover legible without moving the paper.
            wash := this.IsDark() ? Theme.ControlHover : Theme.Overlay
            wr := wash & 0xFF
            wg := (wash >> 8) & 0xFF
            wb := (wash >> 16) & 0xFF
            mix := this.IsDark() ? 0.45 : 0.55
            r := Integer(r * (1 - mix) + wr * mix)
            g := Integer(g * (1 - mix) + wg * mix)
            b := Integer(b * (1 - mix) + wb * mix)
        }
        return ((b & 0xFF) << 16) | ((g & 0xFF) << 8) | (r & 0xFF)
    }

    static StyleListView(ctrl) {
        if !IsObject(ctrl)
            return

        this.StyleScrollbar(ctrl)
        headerHwnd := SendMessage(0x101F, 0, 0, ctrl.Hwnd)
        if headerHwnd
            this._SetWindowTheme(headerHwnd, this.ThemeClass("itemsview"))
        if headerHwnd && this.IsDark()
            this._InstallHeaderTextColor(ctrl, headerHwnd)
        ctrl.Redraw()
    }

    ; The header control has no text-colour message. Intercept its custom-draw
    ; notifications on the owning ListView instead and paint the label with the
    ; palette text colour. The system header is left untouched in light mode.
    static _InstallHeaderTextColor(ctrl, headerHwnd) {
        hwnd := ctrl.Hwnd
        if this._headerSubclasses.Has(hwnd) {
            this._headerSubclasses[hwnd].header := headerHwnd
            return
        }

        callback := 0
        try {
            callback := CallbackCreate(_ThemeHelper_DrawListViewHeader, "Fast", 6)
            installed := DllCall(
                "comctl32\SetWindowSubclass",
                "ptr", hwnd,
                "ptr", callback,
                "uptr", 1,
                "uptr", callback,
                "int"
            )
        } catch {
            if callback
                try CallbackFree(callback)
            return
        }

        if !installed {
            try CallbackFree(callback)
            return
        }

        ; Keep the callback reference alive for as long as the control exists.
        this._headerSubclasses[hwnd] := {callback: callback, header: headerHwnd}
    }

    static StyleScrollbar(ctrl) {
        if !IsObject(ctrl)
            return

        this._SetWindowTheme(ctrl.Hwnd, this.ThemeClass("explorer"))
        try ctrl.Redraw()
    }

    static StyleEdit(ctrl) {
        if !IsObject(ctrl)
            return

        ; Edit controls without scrollbars use the dark Edit theme. When a
        ; native scrollbar is present, use the Explorer dark theme so the
        ; scrollbar does not fall back to the light system appearance.
        ; The light theme clears both and uses the system appearance.
        style := this._GetWindowStyle(ctrl.Hwnd)
        role := (style & 0x00300000) ? "explorer" : "cfd"

        this._SetWindowTheme(ctrl.Hwnd, this.ThemeClass(role))
        try ctrl.Redraw()
    }

    static StyleComboBox(ctrl) {
        if !IsObject(ctrl)
            return

        ; Apply the same visual family to the ComboBox and its native
        ; drop-down instead of inheriting the contrasting system theme.
        this._SetWindowTheme(ctrl.Hwnd, this.ThemeClass("cfd"))
        try ctrl.Redraw()
    }

    static StyleCheckBox(ctrl, onSurface := false) {
        if !IsObject(ctrl)
            return

        this._SetWindowTheme(ctrl.Hwnd, this.ThemeClass("explorer"))
        if onSurface
            this.MarkSurface(ctrl, Theme.Text, Theme.Surface)
        try ctrl.Redraw()
    }

    ; Match native title-bar chrome to the active palette where supported.
    static ApplyWindowTheme(hwnd) {
        static DWMWA_USE_IMMERSIVE_DARK_MODE := 20
        static DWMWA_WINDOW_CORNER_PREFERENCE := 33
        static DWMWA_BORDER_COLOR := 34
        static DWMWA_CAPTION_COLOR := 35
        static DWMWA_TEXT_COLOR := 36
        static DWMWA_TRANSITIONS_FORCEDISABLED := 3
        static DWMWCP_DONOTROUND := 1

        try DllCall(
            "dwmapi\DwmSetWindowAttribute",
            "ptr", hwnd,
            "int", DWMWA_TRANSITIONS_FORCEDISABLED,
            "int*", 1,
            "int", 4
        )
        try DllCall(
            "dwmapi\DwmSetWindowAttribute",
            "ptr", hwnd,
            "int", DWMWA_USE_IMMERSIVE_DARK_MODE,
            "int*", this.IsDark() ? 1 : 0,
            "int", 4
        )
        try DllCall(
            "dwmapi\DwmSetWindowAttribute",
            "ptr", hwnd,
            "int", DWMWA_WINDOW_CORNER_PREFERENCE,
            "int*", DWMWCP_DONOTROUND,
            "int", 4
        )
        try DllCall(
            "dwmapi\DwmSetWindowAttribute",
            "ptr", hwnd,
            "int", DWMWA_BORDER_COLOR,
            "int*", this.RgbToColorRef(Theme.Outline),
            "int", 4
        )
        try DllCall(
            "dwmapi\DwmSetWindowAttribute",
            "ptr", hwnd,
            "int", DWMWA_CAPTION_COLOR,
            "int*", this.RgbToColorRef(Theme.Surface),
            "int", 4
        )
        try DllCall(
            "dwmapi\DwmSetWindowAttribute",
            "ptr", hwnd,
            "int", DWMWA_TEXT_COLOR,
            "int*", this.RgbToColorRef(Theme.Text),
            "int", 4
        )
    }

    static AddButton(myGui, options, label, style := "secondary", parentBg := "") {
        btn := myGui.Add("Button", options " " this.GetButtonOptions(style), label)
        this.StyleButton(btn, style, parentBg)
        return btn
    }

    static GetButtonOptions(style := "secondary") {
        return "Background" this.ButtonColor(style)
                . " c" this.ButtonTextColor(style)
    }

    static GetEditOptions(extra := "") {
        return "Background" Theme.Control
                . " c" Theme.Text . " Border"
                . (extra ? " " extra : "")
    }

    ; ListView options without grid lines. Used where rows are separated by
    ; custom drawing instead, which keeps dense lists easier to scan.
    static GetLVOptionsPlain(extra := "") {
        return "Background" Theme.Surface
                . " c" Theme.Text
                . (extra ? " " extra : "")
    }

    static GetLVOptions(extra := "") {
        return this.GetLVOptionsPlain("Grid" . (extra ? " " extra : ""))
    }

    static GetCheckBoxOptions(extra := "", onSurface := false) {
        bg := onSurface ? Theme.Surface : Theme.Background
        return "Background" bg
                . " c" Theme.Text . (extra ? " " extra : "")
    }

    ; Draw a restrained neutral divider without introducing decorative color.
    static AddSeparator(myGui, width := 600) {
        return myGui.Add("Text", "w" width " h1 Background" Theme.Outline)
    }

    ; Add a paper-cut container: a hairline rule around the surface, with a
    ; short cinnabar corner tick that reads as a seal without filling space.
    static AddSurfaceCard(myGui, x, y, width, height) {
        borderCtrl := myGui.Add(
            "Text",
            "x" x " y" y " w" width " h" height " Background" Theme.CardLine
        )
        fillCtrl := myGui.Add(
            "Text",
            "x" (x + 1) " y" (y + 1) " w" (width - 2) " h" (height - 2) " Background" Theme.Surface
        )
        this._ApplyRoundedCorners(borderCtrl, Theme.Radius)
        this._ApplyRoundedCorners(fillCtrl, Theme.Radius - 1)
        mark := myGui.Add(
            "Text",
            "x" (x + 1) " y" (y + 1) " w14 h2 Background" Theme.Cinnabar
        )
        return [borderCtrl, fillCtrl, mark]
    }

    ; Clips a control to a rounded rectangle so cards read as surfaces instead
    ; of plain filled boxes. Note the single backslash in the DLL names: in
    ; AutoHotkey v2 "\" is NOT an escape character, so "gdi32\\..." would ask
    ; Windows to load a DLL literally named "gdi32\\" and throw.
    ; Every step is guarded: a missing/zero-sized window or a failed region
    ; leaves the control untouched instead of breaking the caller's thread.
    static _ApplyRoundedCorners(ctrl, radius) {
        hwnd := 0
        try hwnd := ctrl.Hwnd
        catch
            return
        if !hwnd || !IsNumber(radius) || radius <= 0
            return

        rect := Buffer(16, 0)
        try {
            if !DllCall("GetClientRect", "Ptr", hwnd, "Ptr", rect, "Int")
                return
        } catch
            return

        width := NumGet(rect, 8, "Int")
        height := NumGet(rect, 12, "Int")
        if (width <= 0 || height <= 0)
            return

        region := 0
        try {
            region := DllCall(
                "gdi32\CreateRoundRectRgn",
                "Int", 0,
                "Int", 0,
                "Int", width + 1,
                "Int", height + 1,
                "Int", radius * 2,
                "Int", radius * 2,
                "Ptr"
            )
        } catch
            return

        if !region
            return

        ; After a successful SetWindowRgn the system owns the region; only a
        ; failure leaves us responsible for deleting it.
        applied := false
        try applied := DllCall("SetWindowRgn", "Ptr", hwnd, "Ptr", region, "Int", true, "Int")
        catch
            applied := false

        if !applied {
            try DllCall("gdi32\DeleteObject", "Ptr", region)
        }
    }

    ; Creates a 1px horizontal divider inside a surface card.
    static AddCardDivider(myGui, x, y, width) {
        return myGui.Add(
            "Text",
            "x" (x + 1) " y" y " w" (width - 2) " h1 Background" Theme.Outline
        )
    }

    static AddTitle(myGui, text, width := 600) {
        myGui.SetFont("s16 c" Theme.Text, this.SerifStack())
        ctrl := myGui.Add("Text", "w" width, text)
        myGui.SetFont("s10 c" Theme.Text, this.ReadingStack())
        return ctrl
    }

    static AddSubtitle(myGui, text, width := 600) {
        myGui.SetFont("s9 c" Theme.TextSecondary, this.ReadingStack())
        ctrl := myGui.Add("Text", "w" width, text)
        myGui.SetFont("s10 c" Theme.Text, this.ReadingStack())
        this.MarkDim(ctrl)
        return ctrl
    }

    static MarkDim(ctrl, bgColor := "") {
        if !IsObject(ctrl)
            return
        this._EnsureHooks()
        this._dimControls[ctrl.Hwnd] := (bgColor != "") ? bgColor : Theme.Background
    }

    static MarkSurface(ctrl, fgColor := "", bgColor := "") {
        if !IsObject(ctrl)
            return
        this._EnsureHooks()
        if (fgColor == "")
            fgColor := Theme.Text
        if (bgColor == "")
            bgColor := Theme.Surface

        fgRef := this.RgbToColorRef(fgColor)
        bgRef := this.RgbToColorRef(bgColor)
        brush := this.GetBrush(bgRef)

        this._surfaceControls[ctrl.Hwnd] := {
            fgRef: fgRef,
            bgRef: bgRef,
            brush: brush
        }
    }

    ; Release cached GDI objects before rebuilding controls for a new palette.
    static ReleaseResources() {
        for key, pen in this._penCache
            DllCall("gdi32\DeleteObject", "ptr", pen)
        for cref, brush in this._brushCache
            DllCall("gdi32\DeleteObject", "ptr", brush)
        for key, font in this._fontCache
            DllCall("gdi32\DeleteObject", "ptr", font)

        this._dimControls := Map()
        this._surfaceControls := Map()
        this._brushCache := Map()
        this._penCache := Map()
        this._fontCache := Map()
    }

    ; Drop everything derived from the previously active palette. Rebuild
    ; button colour references for live controls before the next redraw. The
    ; draw callback can run while a window is being recreated, so leaving a
    ; live HWND with stale or missing metadata makes theme transitions fragile.
    static RefreshThemeResources() {
        this.ReleaseResources()
        for hwnd, data in this._btnData.Clone() {
            if !WinExist("ahk_id " hwnd) {
                this._btnData.Delete(hwnd)
                continue
            }

            data.cref := this.RgbToColorRef(this.ButtonColor(data.style))
            data.fgRef := this.RgbToColorRef(this.ButtonTextColor(data.style))
            data.parentBgRef := this.RgbToColorRef(data.parentBg)
            this._btnData[hwnd] := data
        }
    }
}

_ThemeHelper_DrawItem(wParam, lParam, msg, hwnd) {
    if (NumGet(lParam + 0, "UInt") != 4)
        return

    itemState := NumGet(lParam + 16, "UInt")
    hwndItem  := NumGet(lParam + _DIS_OffHWND, "Ptr")
    hdc       := NumGet(lParam + _DIS_OffHDC, "Ptr")

    if !ThemeHelper._btnData.Has(hwndItem)
        return

    data := ThemeHelper._btnData[hwndItem]

    rcPtr   := lParam + _DIS_OffRECT
    rcLeft  := NumGet(rcPtr + 0,  "Int")
    rcTop   := NumGet(rcPtr + 4,  "Int")
    rcRight := NumGet(rcPtr + 8,  "Int")
    rcBot   := NumGet(rcPtr + 12, "Int")

    if !ThemeHelper._dcBrush
        ThemeHelper._dcBrush := DllCall("GetStockObject", "Int", 18, "Ptr")

    ; 1. Clear full button bounds with the parent surface background so rounded
    ; corners blend cleanly without square corner artifacts.
    parentBgRef := data.parentBgRef
    DllCall("SetDCBrushColor", "Ptr", hdc, "UInt", parentBgRef)
    DllCall("FillRect", "Ptr", hdc, "Ptr", rcPtr, "Ptr", ThemeHelper._dcBrush)

    style := data.style

    ; 2. Compute tonal fills and state layers by semantic button role.
    if (style == "nav") {
        if (itemState & _ODS_SELECTED)
            fillColor := ThemeHelper.RgbToColorRef(Theme.PrimaryContainer)
        else if (itemState & _ODS_HOTLIGHT)
            fillColor := ThemeHelper.RgbToColorRef(Theme.ControlHover)
        else
            fillColor := parentBgRef
        borderColor := fillColor
    } else if (style == "nav-active") {
        fillColor := ThemeHelper.ShadeColor(ThemeHelper.RgbToColorRef(Theme.PrimaryContainer), itemState)
        borderColor := fillColor
    } else if (style == "primary") {
        fillColor := ThemeHelper.ShadeColor(data.cref, itemState)
        borderColor := (itemState & _ODS_FOCUS)
            ? ThemeHelper.RgbToColorRef(Theme.Primary)
            : fillColor
    } else if (style == "danger") {
        fillColor := ThemeHelper.ShadeColor(data.cref, itemState)
        borderColor := (itemState & (_ODS_FOCUS | _ODS_HOTLIGHT))
            ? ThemeHelper.RgbToColorRef(Theme.Error)
            : ThemeHelper.RgbToColorRef(Theme.Outline)
    } else if (style == "tonal") {
        fillColor := ThemeHelper.ShadeColor(data.cref, itemState)
        borderColor := (itemState & (_ODS_FOCUS | _ODS_HOTLIGHT))
            ? ThemeHelper.RgbToColorRef(Theme.Primary)
            : fillColor
    } else {
        fillColor := ThemeHelper.ShadeColor(data.cref, itemState)
        borderColor := (itemState & (_ODS_FOCUS | _ODS_HOTLIGHT))
            ? ThemeHelper.RgbToColorRef(Theme.Primary)
            : ThemeHelper.RgbToColorRef(Theme.Outline)
    }

    ; 3. Draw a paper-cut rectangle. A 2px corner keeps the silhouette soft at
    ; high DPI while preserving straight rules around content.
    radius := Theme.Radius
    fillBrush := ThemeHelper.GetBrush(fillColor)
    borderPen := ThemeHelper.GetPen(borderColor, Theme.Hairline)

    oldBrush := DllCall("gdi32\SelectObject", "ptr", hdc, "ptr", fillBrush, "ptr")
    oldPen   := DllCall("gdi32\SelectObject", "ptr", hdc, "ptr", borderPen, "ptr")
    DllCall(
        "gdi32\RoundRect",
        "ptr", hdc,
        "int", rcLeft,
        "int", rcTop,
        "int", rcRight,
        "int", rcBot,
        "int", radius,
        "int", radius
    )
    DllCall("gdi32\SelectObject", "ptr", hdc, "ptr", oldBrush, "ptr")
    DllCall("gdi32\SelectObject", "ptr", hdc, "ptr", oldPen, "ptr")

    ; Paper-cut rules: focus gets an indigo inner rule, the active navigation
    ; page gets a cinnabar rail on its leading edge.
    if !ThemeHelper._dcHollowBrush
        ThemeHelper._dcHollowBrush := DllCall("GetStockObject", "Int", 5, "Ptr")

    if (itemState & _ODS_FOCUS) {
        focusPen := ThemeHelper.GetPen(ThemeHelper.RgbToColorRef(Theme.Focus), 1)
        oldPen := DllCall("gdi32\SelectObject", "ptr", hdc, "ptr", focusPen, "ptr")
        oldBrush := DllCall("gdi32\SelectObject", "ptr", hdc, "ptr", ThemeHelper._dcHollowBrush, "ptr")
        DllCall(
            "gdi32\RoundRect",
            "ptr", hdc,
            "int", rcLeft + 2, "int", rcTop + 2,
            "int", rcRight - 2, "int", rcBot - 2,
            "int", 2, "int", 2
        )
        DllCall("gdi32\SelectObject", "ptr", hdc, "ptr", oldBrush, "ptr")
        DllCall("gdi32\SelectObject", "ptr", hdc, "ptr", oldPen, "ptr")
    }

    if (style == "nav" || style == "nav-active") {
        if (style == "nav-active" || (itemState & _ODS_SELECTED)) {
            rail := Buffer(16, 0)
            NumPut("Int", rcLeft + 1, rail, 0)
            NumPut("Int", rcTop + 6, rail, 4)
            NumPut("Int", rcLeft + 1 + Theme.RailWidth, rail, 8)
            NumPut("Int", rcBot - 6, rail, 12)
            DllCall("gdi32\SetDCBrushColor", "ptr", hdc, "uint", ThemeHelper.RgbToColorRef(Theme.Cinnabar))
            DllCall("FillRect", "ptr", hdc, "ptr", rail, "ptr", ThemeHelper._dcBrush)
        }
    }

    ; 4. Draw the label with the UI face; navigation labels stay slightly
    ; quiet, actionable buttons use the ink color.
    if (itemState & _ODS_DISABLED) {
        txtColor := ThemeHelper.RgbToColorRef(Theme.TextMuted)
    } else if (style == "nav" && (itemState & _ODS_HOTLIGHT)) {
        txtColor := ThemeHelper.RgbToColorRef(Theme.Text)
    } else {
        txtColor := data.fgRef
    }

    DllCall("gdi32\SetTextColor", "ptr", hdc, "uint", txtColor)
    DllCall("gdi32\SetBkMode", "ptr", hdc, "int", 1)

    hFont   := ThemeHelper.DrawFont(10, 400)
    oldFont := DllCall("gdi32\SelectObject", "ptr", hdc, "ptr", hFont, "ptr")

    if (style == "nav" || style == "nav-active") {
        txtRect := Buffer(16, 0)
        NumPut("Int", rcLeft + 18, txtRect, 0)
        NumPut("Int", rcTop,       txtRect, 4)
        NumPut("Int", rcRight - 8, txtRect, 8)
        NumPut("Int", rcBot,       txtRect, 12)
        DllCall("user32\DrawTextW", "ptr", hdc, "str", data.text, "int", -1, "ptr", txtRect, "uint", 0x24)
    } else {
        textRect := Buffer(16, 0)
        NumPut("Int", rcLeft + 14, textRect, 0)
        NumPut("Int", rcTop, textRect, 4)
        NumPut("Int", rcRight - 14, textRect, 8)
        NumPut("Int", rcBot, textRect, 12)
        DllCall("user32\DrawTextW", "ptr", hdc, "str", data.text, "int", -1, "ptr", textRect, "uint", 0x25)
    }

    DllCall("gdi32\SelectObject", "ptr", hdc, "ptr", oldFont, "ptr")

    return 1
}

; ListView forwards its header's NM_CUSTOMDRAW notification through WM_NOTIFY.
; Returning CDRF_NOTIFYITEMDRAW here opts into the per-column draw stage, where
; the header text colour can be set before the system draws the label.
_ThemeHelper_DrawListViewHeader(hwnd, msg, wParam, lParam, id, data) {
    if (msg == 0x0082) {
        callback := data
        try callback := ThemeHelper._headerSubclasses[hwnd].callback
        if callback {
            try ThemeHelper._headerSubclasses.Delete(hwnd)
            try DllCall(
                "comctl32\RemoveWindowSubclass",
                "ptr", hwnd,
                "ptr", callback,
                "uptr", id
            )
            ; CallbackFree must not run while its callback is still on the stack.
            SetTimer(() => _ThemeHelper_ReleaseHeaderCallback(callback), -1)
        }
    }

    if (msg == 0x004E && ThemeHelper.IsDark()) {
        state := ""
        try state := ThemeHelper._headerSubclasses[hwnd]
        if IsObject(state) {
            if (
                NumGet(lParam + 0, "Ptr") == state.header
                && NumGet(lParam + A_PtrSize * 2, "Int") == -12
            ) {
                stage := NumGet(lParam + A_PtrSize * 3, "UInt")
                if stage == 1
                    return 0x20

                if stage == 0x10001 {
                    hdcOffset := A_PtrSize * 3 + (A_PtrSize == 8 ? 8 : 4)
                    hdc := NumGet(lParam + hdcOffset, "Ptr")
                    DllCall(
                        "gdi32\SetTextColor",
                        "ptr", hdc,
                        "uint", ThemeHelper.RgbToColorRef(Theme.Text)
                    )
                    DllCall("gdi32\SetBkMode", "ptr", hdc, "int", 1)
                    return 0x2
                }
            }
        }
    }

    return DllCall(
        "comctl32\DefSubclassProc",
        "ptr", hwnd,
        "uint", msg,
        "uptr", wParam,
        "ptr", lParam,
        "ptr"
    )
}

_ThemeHelper_ReleaseHeaderCallback(callback) {
    try CallbackFree(callback)
}

_ThemeHelper_CtlColorStatic(wParam, lParam, msg, hwnd) {
    if ThemeHelper._surfaceControls.Has(lParam) {
        info := ThemeHelper._surfaceControls[lParam]
        DllCall("gdi32\SetTextColor", "ptr", wParam, "uint", info.fgRef)
        DllCall("gdi32\SetBkColor", "ptr", wParam, "uint", info.bgRef)
        return info.brush
    }

    if ThemeHelper._dimControls.Has(lParam) {
        bgHex := ThemeHelper._dimControls[lParam]
        txtRef := ThemeHelper.RgbToColorRef(Theme.TextSecondary)
        bgRef  := ThemeHelper.RgbToColorRef(bgHex)
        DllCall("gdi32\SetTextColor", "ptr", wParam, "uint", txtRef)
        DllCall("gdi32\SetBkColor", "ptr", wParam, "uint", bgRef)
        return ThemeHelper.GetBrush(bgRef)
    }

    return ""
}
