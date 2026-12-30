#Requires AutoHotkey v2.0

class CleanupManager {
    static _pending := Map()
    static _timer := ""
    static _interval := 0

    static ScheduleDeletion(filePath) {
        if !this._IsTemporaryFile(filePath)
            return
        handle := this._OpenFile(filePath, 0)
        if handle == -1
            return
        try identity := this._Identity(handle)
        finally DllCall("CloseHandle", "Ptr", handle)
        if identity == ""
            return
        previous := Critical("On")
        try {
            if AppState.DeleteMode == 3
                return
            this._pending[filePath] := {deadline: this._Now() + AppState.DeleteDelay * 1000, identity: identity}
            if this._timer == "" {
                this._timer := ObjBindMethod(this, "ProcessPending")
                this._interval := this._Period()
                SetTimer(this._timer, this._interval)
            }
        } finally {
            Critical(previous)
        }
    }

    static ProcessPending(exiting := false) {
        if AppState.DeleteMode == 3
            return
        now := this._Now()
        expired := Map()
        for path, entry in this._pending {
            if exiting || AppState.DeleteMode == 2 || now >= entry.deadline
                expired[path] := entry
        }
        for path, entry in expired {
            previous := Critical("On")
            try {
                if AppState.DeleteMode == 3 || this._pending.Get(path, "") != entry
                    continue
                if !exiting && AppState.DeleteMode == 1 && entry.deadline > now
                    continue
                if this._DeleteIfUnchanged(path, entry.identity)
                    this._pending.Delete(path)
            } finally {
                Critical(previous)
            }
        }

        if this._pending.Count == 0
            this._StopTimer()
    }

    static OnExit() {
        if AppState.DeleteMode == 3
            return
        this._StopTimer()
        this.ProcessPending(true)
        this._pending.Clear()
    }

    static SetMode(mode) {
        mode := Clamp(mode, 1, 3)
        oldMode := AppState.DeleteMode
        AppState.DeleteMode := mode
        if mode == 3 {
            this._StopTimer()
            this._pending.Clear()
            return
        }
        if !this._pending.Count
            return
        if oldMode != mode && mode == 1 {
            deadline := this._Now() + AppState.DeleteDelay * 1000
            for path, entry in this._pending
                entry.deadline := deadline
        }
        period := this._Period()
        if oldMode != mode || this._interval != period {
            this._interval := period
            SetTimer(this._timer, period)
        }
    }

    static _Now() => DllCall("GetTickCount64", "Int64")

    static _Period() => AppState.DeleteMode == 1 ? 1000 : AppState.CleanupInterval * 1000

    static _StopTimer() {
        if this._timer != "" {
            SetTimer(this._timer, 0)
            this._timer := ""
        }
    }

    static _OpenFile(path, access) {
        return DllCall("CreateFileW", "Str", path, "UInt", access, "UInt", 7, "Ptr", 0,
            "UInt", 3, "UInt", 0x00200000, "Ptr", 0, "Ptr")
    }

    static _DeleteIfUnchanged(filePath, identity) {
        handle := this._OpenFile(filePath, 0x10000)
        if handle == -1
            return A_LastError == 2 || A_LastError == 3
        try {
            current := this._Identity(handle)
            if current == ""
                return false
            if current != identity
                return true
            disposition := Buffer(1, 1)
            return DllCall("SetFileInformationByHandle", "Ptr", handle, "Int", 4, "Ptr", disposition, "UInt", 1)
        } finally {
            DllCall("CloseHandle", "Ptr", handle)
        }
    }

    static _Identity(handle) {
        info := Buffer(52)
        if !DllCall("GetFileInformationByHandle", "Ptr", handle, "Ptr", info)
            return ""
        return NumGet(info, 28, "UInt") ":" NumGet(info, 44, "UInt") ":" NumGet(info, 48, "UInt")
    }

    static _IsTemporaryFile(filePath) {
        prefix := A_Temp "\"
        if StrLower(SubStr(filePath, 1, StrLen(prefix))) != StrLower(prefix)
            return false
        return RegExMatch(SubStr(filePath, StrLen(prefix) + 1), '^(ClipTemp|Pandoc)_[^\\/:*?"<>|]+$') != 0
    }
}
