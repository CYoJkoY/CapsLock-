#Requires AutoHotkey v2.0

; ---------------------------------------------------------------------------
; Built-in hotkey reference (cheatsheet).
;
; CapsLock + H toggles the overlay, Esc or a second CapsLock + H closes it.
; The rows come from Hotkeys\HotkeyReference.ahk (single source of truth),
; the list is searchable, rows with an attached action can be launched with
; a double-click, and every string goes through the language resources.
; ---------------------------------------------------------------------------
class HotkeyReferenceGui {
    static gui        := ""
    static listView   := ""
    static searchBox  := ""
    static statusBar  := ""
    static searchY    := 0
    static rows       := []
    static visible    := []

    ; --- Layout constants (kept in sync with History\FullHistoryGui.ahk) ---
    static MARGIN        := 16
    static SEPARATOR_H   := 2
    static SEARCH_AREA_H := 34
    static STATUS_H      := 28
    static GAP           := 10

    static Toggle() {
        if IsObject(this.gui) {
            try {
                if WinExist("ahk_id " this.gui.Hwnd) {
                    this.Close()
                    return
                }
            } catch {
            }
            this.Close()
        }

        this.Show()
    }

    static Show() {
        margin := this.MARGIN

        myGui := Gui("+Resize +DPIScale +MinSize620x360", Lang("CHEAT_TITLE"))
        ThemeHelper.StyleGui(myGui)
        myGui.OnEvent("Close", (*) => HotkeyReferenceGui.Close())
        myGui.OnEvent("Escape", (*) => HotkeyReferenceGui.Close())
        myGui.OnEvent("Size", (g, minmax, w, h) => HotkeyReferenceGui.Resize(g, w, h))

        titleCtrl := ThemeHelper.AddTitle(myGui, Lang("CHEAT_TITLE"), 640)
        titleCtrl.Move(margin, margin)
        titleCtrl.GetPos(, &titleY, , &titleH)

        subtitleCtrl := ThemeHelper.AddSubtitle(myGui, Lang("CHEAT_HINT"), 640)
        subtitleCtrl.Move(margin, titleY + titleH + 4)
        subtitleCtrl.GetPos(, &subtitleY, , &subtitleH)

        sepY := subtitleY + subtitleH + this.GAP
        separatorCtrl := ThemeHelper.AddSeparator(myGui, 640)
        separatorCtrl.Move(margin, sepY)

        searchY := sepY + this.SEPARATOR_H + this.GAP
        this.searchY := searchY
        lvY := searchY + this.SEARCH_AREA_H + this.GAP

        myGui.SetFont("s10 c" Theme.TextMuted, ThemeHelper.ReadingStack())
        search := myGui.Add(
            "Edit",
            "x" margin " y" (searchY - 2) " w640 " ThemeHelper.GetEditOptions("r1")
        )
        myGui.SetFont("s10 c" Theme.Text, ThemeHelper.ReadingStack())
        search.OnEvent("Change", (*) => HotkeyReferenceGui.Refresh())

        lv := myGui.Add(
            "ListView",
            "x" margin " y" lvY " r16 w640 " ThemeHelper.GetLVOptions(),
            [Lang("CHEAT_COL_CATEGORY"), Lang("CHEAT_COL_SHORTCUT"), Lang("CHEAT_COL_ACTION")]
        )
        lv.ModifyCol(1, 110)
        lv.ModifyCol(2, 190)
        lv.ModifyCol(3, 320)
        lv.OnEvent("DoubleClick", (lvObj, row) => HotkeyReferenceGui.RunEntry(row))
        ThemeHelper.StyleListView(lv)

        myGui.SetFont("s8 c" Theme.TextMuted, ThemeHelper.ReadingStack())
        status := myGui.Add("Text", "x" margin " y+10 w640", "")
        myGui.SetFont("s10 c" Theme.Text, ThemeHelper.ReadingStack())

        this.gui := myGui
        this.listView := lv
        this.searchBox := search
        this.statusBar := status

        ThemeHelper.ApplyWindowTheme(myGui.Hwnd)
        myGui.Show("w672 h560")
        this.Refresh()
    }

    static Refresh() {
        lv := this.listView
        if !IsObject(lv)
            return

        ; Localized rows are built once per opening so the overlay always
        ; reflects the language that is active at that moment.
        if this.rows.Length == 0 {
            for entry in HotkeyReference.Entries() {
                this.rows.Push({
                    cat: Lang(entry.cat),
                    keys: entry.keys,
                    desc: Lang(entry.desc, entry.HasProp("descDefault") ? entry.descDefault : entry.desc),
                    action: entry.action
                })
            }
        }

        filter := ""
        try filter := StrLower(Trim(this.searchBox.Text))
        catch
            filter := ""

        this.visible := []

        SendMessage(0x000B, 0, 0, lv.Hwnd)
        lv.Delete()

        for row in this.rows {
            if filter != "" && !InStr(StrLower(row.cat " " row.keys " " row.desc), filter)
                continue

            this.visible.Push(row)
            lv.Add(, row.cat, row.keys, row.desc)
        }

        SendMessage(0x000B, 1, 0, lv.Hwnd)

        if IsObject(this.statusBar)
            this.statusBar.Text := Lang("CHEAT_STATUS", "", this.visible.Length, this.rows.Length)
    }

    ; Double-click: close the overlay first, then run the action so the
    ; target window is the one that was active before the cheatsheet.
    static RunEntry(row) {
        if row == 0 || row > this.visible.Length
            return

        entry := this.visible[row]

        if !IsObject(entry.action) {
            ShowToolTip(Lang("MSG_CHEAT_NO_ACTION"), 1500)
            return
        }

        action := entry.action
        this.Close()
        SetTimer(() => action.Call(), -150)
    }

    static Resize(g, w, h) {
        if !IsObject(g) || !IsObject(this.listView)
            return

        margin := this.MARGIN
        if !this.searchY
            return

        searchY := this.searchY
        lvY := searchY + this.SEARCH_AREA_H + this.GAP
        lvH := h - lvY - this.STATUS_H - this.GAP * 2
        if lvH < 120
            lvH := 120

        if IsObject(this.searchBox)
            this.searchBox.Move(margin, searchY - 2, w - margin * 2)

        this.listView.Move(margin, lvY, w - margin * 2, lvH)

        if IsObject(this.statusBar)
            this.statusBar.Move(margin, lvY + lvH + this.GAP, w - margin * 2)
    }

    static Close() {
        if IsObject(this.gui)
            try this.gui.Destroy()

        this.gui := ""
        this.listView := ""
        this.searchBox := ""
        this.statusBar := ""
        this.searchY := 0
        this.rows := []
        this.visible := []
    }
}
