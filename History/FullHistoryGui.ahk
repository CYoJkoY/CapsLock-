#Requires AutoHotkey v2.0

ShowFullHistoryGui(ItemName?, ItemPos?, MyMenu?) {
    AppState.TargetWindow := WinExist("A")
    AppState.MAX_FULL_HISTORY_DISPLAY := 50

    if IsObject(AppState.FullHistoryGui) {
        try {
            if WinExist("ahk_id " AppState.FullHistoryGui.Hwnd) {
                WinActivate("ahk_id " AppState.FullHistoryGui.Hwnd)
                RefreshFullHistoryList()
                return
            }
        } catch {
            AppState.FullHistoryGui := ""
        }
    }

    myGui := Gui("+Resize +MinSize680x500", Lang("GUI_FULL_TITLE"))
    ThemeHelper.StyleGui(myGui)
    myGui.OnEvent("Close", (*) => CloseFullHistoryGui(myGui))
    myGui.OnEvent("Escape", (*) => HandleFullHistoryEscape(myGui))
    myGui.OnEvent("Size", ResizeFullHistoryGui)

    margin := 16
    separatorH := 2
    searchAreaH := 34
    gap := 10

    titleCtrl := ThemeHelper.AddTitle(myGui, Lang("GUI_FULL_TITLE"), 640)
    titleCtrl.Move(margin, margin)
    titleCtrl.GetPos(, &titleY, , &titleH)

    subtitleCtrl := ThemeHelper.AddSubtitle(
        myGui,
        Lang("GUI_FULL_SUBTITLE", "", Lang("GUI_FULL_SUBTITLE_0")),
        640
    )
    subtitleCtrl.Move(margin, titleY + titleH + 4)
    subtitleCtrl.GetPos(, &subtitleY, , &subtitleH)

    sep1Y := subtitleY + subtitleH + gap
    separatorCtrl := ThemeHelper.AddSeparator(myGui, 640)
    separatorCtrl.Move(margin, sep1Y)

    searchY := sep1Y + separatorH + gap
    myGui.SearchY := searchY
    lvY := searchY + searchAreaH + gap

    myGui.SetFont("s10 c" Theme.TextMuted, ThemeHelper.ReadingStack())
    searchIcon := myGui.Add("Text", "x" margin " y" searchY, "")
    myGui.SetFont("s10 c" Theme.Text, ThemeHelper.ReadingStack())
    searchBox := myGui.Add(
        "Edit",
        "x" (margin + 22) " y" (searchY - 2) " w604 " ThemeHelper.GetEditOptions("r1")
    )
    ; EM_SETCUEBANNER exposes the multi-word-search hint in the native Edit control.
    searchHint := Lang("GUI_FULL_SEARCH_PLACEHOLDER", "Search multiple words")
    DllCall("SendMessageW", "Ptr", searchBox.Hwnd, "UInt", 0x1501, "Ptr", 1, "Str", searchHint, "Ptr")
    searchBox.OnEvent("Change", (*) => (
        AppState.MAX_FULL_HISTORY_DISPLAY := 50,
        RefreshFullHistoryList()
    ))
    myGui.SearchBox := searchBox
    myGui.SearchIcon := searchIcon

    lv := myGui.Add(
        "ListView",
        "x" margin " y" lvY " r18 w640 Checked Multi " ThemeHelper.GetLVOptions(),
        ["#", "Content", "Time"]
    )
    lv.ModifyCol(1, "Integer")
    lv.ModifyCol(1, 50)
    lv.ModifyCol(3, 80)
    lv.OnEvent("DoubleClick", OnFullHistoryDoubleClick)
    lv.OnEvent("ContextMenu", OnFullHistoryContextMenu)
    lv.OnEvent("ItemCheck", OnItemCheck)
    myGui.ListView := lv
    ThemeHelper.StyleListView(lv)

    ThemeHelper.AddSeparator(myGui, 640)

    btnPaste := ThemeHelper.AddButton(myGui, "Default w120", Lang("GUI_FULL_PASTE_FILE"), "primary")
    btnPaste.OnEvent("Click", (*) => PasteSelectedFromFullHistory())
    myGui.btnPaste := btnPaste

    btnPasteText := ThemeHelper.AddButton(myGui, "x+8 yp w120", Lang("GUI_FULL_PASTE_TEXT"))
    btnPasteText.OnEvent("Click", (*) => PasteSelectedFromFullHistoryText())
    myGui.btnPasteText := btnPasteText

    btnQueue := ThemeHelper.AddButton(myGui, "x+8 yp w140", Lang("GUI_FULL_QUEUE"))
    btnQueue.OnEvent("Click", (*) => QueueSelectedFromFullHistory())
    myGui.btnQueue := btnQueue

    btnClose := ThemeHelper.AddButton(myGui, "x+8 yp w80", Lang("GUI_FULL_CLOSE"))
    btnClose.OnEvent("Click", (*) => CloseFullHistoryGui(myGui))
    myGui.btnClose := btnClose

    chkSelectAll := myGui.Add(
        "CheckBox",
        "x16 y+16 " ThemeHelper.GetCheckBoxOptions(),
        Lang("GUI_FULL_SELECT_ALL")
    )
    chkSelectAll.OnEvent("Click", OnSelectAllClicked)
    myGui.chkSelectAll := chkSelectAll

    btnDelete := ThemeHelper.AddButton(myGui, "x+12 yp w100", Lang("GUI_FULL_DELETE_SELECTED"), "danger")
    btnDelete.OnEvent("Click", OnDeleteSelected)
    myGui.btnDeleteSelected := btnDelete

    btnLoadMore := ThemeHelper.AddButton(myGui, "x+12 yp w100", Lang("GUI_FULL_LOAD_MORE", "", "Load More"))
    btnLoadMore.OnEvent("Click", LoadMoreFullHistoryEntries)
    myGui.btnLoadMore := btnLoadMore

    myGui.SetFont("s8 c" Theme.TextMuted, ThemeHelper.ReadingStack())
    statusBar := myGui.Add(
        "Text",
        "x16 y+12 w640",
        Lang("GUI_FULL_STATUS", "", "Ready") " | "
        . Lang("GUI_FULL_TIP", "", "Tip: Use checkboxes to select multiple items")
    )
    myGui.SetFont("s10 c" Theme.Text, ThemeHelper.ReadingStack())
    myGui.StatusBar := statusBar

    AppState.FullHistoryGui := myGui
    ThemeHelper.ApplyWindowTheme(myGui.Hwnd)
    myGui.Show("w680 h580")
    RefreshFullHistoryList()
}

CloseFullHistoryGui(myGui) {
    AppState.MAX_FULL_HISTORY_DISPLAY := 50
    try myGui.Destroy()
    AppState.FullHistoryGui := ""
    AppState.TargetWindow := 0
}

LoadMoreFullHistoryEntries(args*) {
    AppState.MAX_FULL_HISTORY_DISPLAY += 50
    RefreshFullHistoryList(true)
}

RefreshFullHistoryList(isIncremental := false) {
    myGui := AppState.FullHistoryGui
    if !IsObject(myGui)
        return

    lv := myGui.ListView
    filter := Trim(myGui.SearchBox.Text)
    maxDisplay := AppState.MAX_FULL_HISTORY_DISPLAY

    currentRevision := HistoryManager.revision
    needRebuild := !isIncremental
        || !myGui.HasProp("cachedMatching")
        || (myGui.HasProp("lastFilter") && !(myGui.lastFilter == filter))
        || !myGui.HasProp("lastHistoryRevision")
        || myGui.lastHistoryRevision != currentRevision

    preservedCheckedIndices := Map()
    preservedSelectedIndex := 0
    if needRebuild {
        ; Numeric history indices are safe to reuse only while the underlying
        ; history revision is unchanged. Capture visible checks and the highlighted
        ; row before deleting rows.
        canPreserveSelection := myGui.HasProp("lastHistoryRevision")
            && myGui.lastHistoryRevision == currentRevision
            && myGui.HasProp("cachedMatching")
        if canPreserveSelection {
            checkedRow := 0
            while checkedRow := lv.GetNext(checkedRow, "Checked") {
                historyIndexText := lv.GetText(checkedRow, 1)
                if historyIndexText ~= "^\d+$"
                    preservedCheckedIndices[Integer(historyIndexText)] := true
            }

            highlightedRow := lv.GetNext(0, "Focused")
            if !highlightedRow
                highlightedRow := lv.GetNext(0)
            if highlightedRow {
                highlightedIndexText := lv.GetText(highlightedRow, 1)
                if highlightedIndexText ~= "^\d+$"
                    preservedSelectedIndex := Integer(highlightedIndexText)
            }
        }

        matching := HistorySearch(filter)

        myGui.cachedMatching := matching
        myGui.lastFilter := filter
        myGui.lastHistoryRevision := currentRevision
        myGui.displayedCount := 0

        SendMessage(0x000B, 0, 0, lv.Hwnd)
        lv.Delete()
    } else {
        SendMessage(0x000B, 0, 0, lv.Hwnd)
    }

    matching := myGui.cachedMatching
    totalMatching := matching.Length
    prevDisplayed := myGui.HasProp("displayedCount") ? myGui.displayedCount : 0

    pageRange := HistoryPageRange(totalMatching, prevDisplayed, maxDisplay)
    selectedDisplayRow := 0
    if pageRange.start <= pageRange.end {
        loop pageRange.end - pageRange.start + 1 {
            index := matching[pageRange.start + A_Index - 1]
            item := AppState.History[index]
            row := lv.Add(, index, HistoryPreviewText(item["text"]), SubStr(item["time"], 12, 5))
            if preservedCheckedIndices.Has(index)
                lv.Modify(row, "Check")
            if needRebuild && index == preservedSelectedIndex
                selectedDisplayRow := row
        }
        myGui.displayedCount := pageRange.end
    }

    ; Keep keyboard selection useful after filtering without taking focus
    ; away from the search Edit control.
    if needRebuild && lv.GetCount() > 0 {
        if !selectedDisplayRow
            selectedDisplayRow := 1
        lv.Modify(selectedDisplayRow, "Select")
    }

    SendMessage(0x000B, 1, 0, lv.Hwnd)
    DllCall("InvalidateRect", "Ptr", lv.Hwnd, "Ptr", 0, "Int", 1)

    if needRebuild {
        lv.ModifyCol(2, "AutoHdr")
        if lv.GetCount() > 0
            SendMessage(0x1017, 0, 0, lv.Hwnd)
    }

    if myGui.HasProp("StatusBar") {
        displayCount := Min(maxDisplay, totalMatching)
        statusKey := filter ? "GUI_FULL_STATUSBAR_FILTERED" : "GUI_FULL_STATUSBAR"
        myGui.StatusBar.Text := lang(statusKey, , totalMatching, displayCount)
    }

    UpdateFullHistorySelectAll(myGui)
}

ResizeFullHistoryGui(guiObj, minmax, width, height) {
    if !IsObject(guiObj) || !IsObject(guiObj.ListView)
        return

    margin := 16
    separatorH := 2
    searchAreaH := 34
    btnAreaH := 40
    toolAreaH := 36
    statusH := 24
    gap := 10

    if !guiObj.HasProp("SearchY")
        return

    searchY := guiObj.SearchY
    if guiObj.HasProp("SearchIcon")
        try guiObj.SearchIcon.Move(margin, searchY)
    if guiObj.HasProp("SearchBox")
        try guiObj.SearchBox.Move(margin + 22, searchY - 2, width - margin * 2 - 22)

    lvY := searchY + searchAreaH + gap
    lvH := height - lvY - btnAreaH - toolAreaH - statusH - gap * 3
    if lvH < 100
        lvH := 100
    guiObj.ListView.Move(margin, lvY, width - margin * 2, lvH)

    btnY := lvY + lvH + gap
    btnPaste := guiObj.btnPaste
    btnPasteText := guiObj.btnPasteText
    btnQueue := guiObj.btnQueue
    btnClose := guiObj.btnClose
    if IsObject(btnPaste) && IsObject(btnPasteText) && IsObject(btnQueue) && IsObject(btnClose) {
        btnPaste.GetPos(, , &w1)
        btnPasteText.GetPos(, , &w2)
        btnClose.GetPos(, , &w3)
        btnQueue.GetPos(, , &queueWidth)
        spacing := 8
        totalBtnWidth := w1 + w2 + queueWidth + w3 + spacing * 3
        startX := width - totalBtnWidth - margin
        btnPaste.Move(startX, btnY)
        btnPasteText.Move(startX + w1 + spacing, btnY)
        btnQueue.Move(startX + w1 + spacing + w2 + spacing, btnY)
        btnClose.Move(startX + w1 + w2 + queueWidth + spacing * 3, btnY)
    }

    toolY := btnY + btnAreaH + gap
    chkSelectAll := guiObj.chkSelectAll
    btnDelete := guiObj.btnDeleteSelected
    btnLoadMore := guiObj.btnLoadMore
    if IsObject(chkSelectAll) && IsObject(btnDelete) && IsObject(btnLoadMore) {
        chkSelectAll.GetPos(, , &w4)
        btnDelete.GetPos(, , &w5)
        btnLoadMore.GetPos(, , &w6)
        spacing := 12
        totalWidth2 := w4 + w5 + w6 + spacing * 2
        startX2 := width - totalWidth2 - margin
        chkSelectAll.Move(startX2, toolY)
        btnDelete.Move(startX2 + w4 + spacing, toolY)
        btnLoadMore.Move(startX2 + w4 + spacing + w5 + spacing, toolY)
    }

    if guiObj.HasProp("StatusBar")
        try guiObj.StatusBar.Move(margin, height - statusH - 8, width - margin * 2, statusH)
}
