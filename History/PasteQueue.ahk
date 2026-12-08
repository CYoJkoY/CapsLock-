#Requires AutoHotkey v2.0

class PasteQueue {
    static Items := []
    static Position := 0
    static Busy := false
    static ProgressDuration := 4000
    static PasteDelay := 300
    static RestoreDelay := 50

    static IsActive() {
        return this.Position >= 1 && this.Position <= this.Items.Length
    }

    static Start(historyItems) {
        if this.Busy
            return false
        snapshot := this._Snapshot(historyItems)
        if snapshot.Length == 0 {
            ShowToolTip(Lang("MSG_SELECT_ITEM"), 1500)
            return false
        }
        this.Items := snapshot
        this.Position := 1
        this._ShowProgress("QUEUE_READY")
        return true
    }

    static _Snapshot(historyItems) {
        snapshot := []
        if !(historyItems is Array)
            return snapshot
        for item in historyItems {
            if !(item is Map) || !item.Has("text")
                continue
            if Type(item["text"]) == "String" && item["text"] != ""
                snapshot.Push(item["text"])
        }
        return snapshot
    }

    static Next() {
        if !this.IsActive() || this.Busy
            return false
        this.Busy := true
        try {
            if !this._Paste(this.Items[this.Position])
                return false
            this._Advance("QUEUE_PASTED")
            return true
        } catch as err {
            Logger.Warn("Paste queue failed at item " this.Position ": " err.Message)
            this._ShowProgress("QUEUE_FAILED")
            return false
        } finally {
            this.Busy := false
        }
    }

    static Skip() {
        if !this.IsActive() || this.Busy
            return false
        this._Advance("QUEUE_SKIPPED")
        return true
    }

    static Stop() {
        if !this.IsActive() || this.Busy
            return false
        this._ShowProgress("QUEUE_STOPPED")
        this.Items := []
        this.Position := 0
        return true
    }

    static _Advance(messageKey) {
        this.Position++
        if this.IsActive() {
            this._ShowProgress(messageKey)
            return
        }
        this._ShowProgress("QUEUE_COMPLETE")
        this.Items := []
        this.Position := 0
    }

    static _Paste(text) {
        targetHwnd := WinExist("A")
        if !targetHwnd || WindowIsOwnProcess(targetHwnd) {
            this._ShowProgress("QUEUE_TARGET_REQUIRED")
            return false
        }
        backup := ClipboardAll()
        previousIgnore := AppState.IgnoreNextClipChange
        try {
            AppState.IgnoreNextClipChange := true
            A_Clipboard := text
            if !ClipWait(1) || !WinActive("ahk_id " targetHwnd)
                throw Error("Paste target or clipboard is unavailable")
            Send("^v")
            Sleep(this.PasteDelay)
        } finally {
            this._RestoreClipboard(backup, previousIgnore)
        }
        return true
    }

    static _RestoreClipboard(backup, previousIgnore) {
        try {
            AppState.IgnoreNextClipChange := true
            A_Clipboard := backup
            Sleep(this.RestoreDelay)
        } finally {
            AppState.IgnoreNextClipChange := previousIgnore
        }
    }

    static _ShowProgress(messageKey) {
        message := Lang(messageKey, "", this.Position - 1, this.Items.Length)
        if messageKey != "QUEUE_COMPLETE" && messageKey != "QUEUE_STOPPED" {
            message .= "`n" HotkeyRegistry.GetDisplayKey("queueNext") " · " Lang("HOTKEY_QUEUE_NEXT")
            message .= "`n" HotkeyRegistry.GetDisplayKey("queueSkip") " · " Lang("HOTKEY_QUEUE_SKIP")
            message .= "`n" HotkeyRegistry.GetDisplayKey("queueStop") " · " Lang("HOTKEY_QUEUE_STOP")
        }
        ShowToolTip(message, this.ProgressDuration)
    }
}
