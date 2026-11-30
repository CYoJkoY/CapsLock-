#Requires AutoHotkey v2.0

class Logger {
    static File := ""
    static MaxBytes := 1048576
    static _busy := false

    static Init(filePath) {
        this.File := String(filePath)

        if this.File == ""
            return

        dir := ""
        SplitPath(this.File, , &dir)

        if dir != "" && !DirExist(dir)
            try DirCreate(dir)
    }

    static Info(message) {
        this._Write("INFO", message)
    }

    static Warn(message) {
        this._Write("WARN", message)
    }

    static Error(message) {
        this._Write("ERROR", message)
    }

    static _Write(level, message) {
        if this.File == "" || this._busy
            return

        this._busy := true

        try {
            if FileExist(this.File) && FileGetSize(this.File) >= this.MaxBytes
                this._Rotate()

            timestamp := FormatTime(, "yyyy-MM-dd HH:mm:ss")
            text := "[" timestamp "] [" level "] " this._Flatten(message) "`r`n"
            FileAppend(text, this.File, "UTF-8-RAW")
        } catch {
        } finally {
            this._busy := false
        }
    }

    static _Rotate() {
        backupPath := this.File ".1"

        if FileExist(backupPath)
            FileDelete(backupPath)

        FileMove(this.File, backupPath)
    }

    static _Flatten(message) {
        text := StrReplace(String(message), "`r`n", " ")
        text := StrReplace(text, "`n", " ")
        text := StrReplace(text, "`r", " ")
        return text
    }
}
