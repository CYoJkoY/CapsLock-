#Requires AutoHotkey v2.0

class HistoryManager {
    static savePending := false
    static saveTimer := ""
    static revision := 0
    static MAGIC := "CLH2"

    static Replaced() {
        this.revision++
    }

    static Load() {
        if AppState.MaxHistory == 0 {
            AppState.History := []
            this.Replaced()
            return
        }

        if !FileExist(AppState.HistoryFile)
            return

        history := FileOpen(AppState.HistoryFile, "r")
        if !IsObject(history)
            return

        try {
            magic := Buffer(4, 0)
            magicRead := history.RawRead(magic, 4)
            if magicRead == 4 && StrGet(magic.Ptr, 4, "CP0") == this.MAGIC {
                list := this._ReadDPAPIPayload(history)
            } else {
                list := this._ReadLegacyPayload(history, NumGet(magic, 0, "Int"))
                if IsObject(list)
                    this.savePending := true
            }
        } catch {
            list := []
        }

        history.Close()

        if !IsObject(list)
            list := []

        while list.Length > AppState.MaxHistory
            list.Pop()

        AppState.History := list
        this.Replaced()

        if this.savePending
            this.DoSave()
    }

    static ScheduleSave() {
        if this.saveTimer
            SetTimer(this.saveTimer, 0)

        this.savePending := true
        this.saveTimer := ObjBindMethod(this, "DoSave")

        SetTimer(this.saveTimer, -3000)
    }

    static DoSave() {
        if !this.savePending
            return

        this.savePending := false

        targetPath := AppState.HistoryFile
        tmpPath := targetPath ".tmp"

        SplitPath(targetPath, , &dir)
        if (dir != "" && !DirExist(dir)) {
            try DirCreate(dir)
            catch
                return
        }

        history := ""
        try {
            history := FileOpen(tmpPath, "w", "CP0")
        } catch {
            history := ""
        }

        if !IsObject(history)
            return

        try {
            payload := this._BuildPayload()
            encrypted := DPAPI.Protect(payload)
            magic := Buffer(4, 0)
            StrPut(this.MAGIC, magic.Ptr, 4, "CP0")
            history.RawWrite(magic, magic.Size)
            history.RawWrite(encrypted, encrypted.Size)
            history.Close()
        } catch {
            try history.Close()
            try FileDelete(tmpPath)
        }

        try {
            FileMove(tmpPath, targetPath, true)
        } catch {
        }
    }

    static _ReadLegacyPayload(file, firstInt) {
        count := firstInt

        if count == 0
            return []

        if !IsObject(file)
            return ""

        if count < 0
            return ""

        list := []

        loop count {
            size := file.ReadInt()

            if size <= 0
                return ""

            buf := Buffer(size)

            if file.RawRead(buf, size) != size
                return ""

            CryptBuffer(buf)

            p := 0

            timeLen := NumGet(buf, p, "Int"), p += 4
            timeStr := StrGet(buf.Ptr + p, timeLen, "UTF-8"), p += timeLen

            srcLen := NumGet(buf, p, "Int"), p += 4
            srcStr := StrGet(buf.Ptr + p, srcLen, "UTF-8"), p += srcLen

            txtLen := NumGet(buf, p, "Int"), p += 4
            txtStr := StrGet(buf.Ptr + p, txtLen, "UTF-8")

            list.Push(Map("time", timeStr, "source", srcStr, "text", txtStr))
        }

        return list
    }

    static _ReadDPAPIPayload(file) {
        encrypted := Buffer(file.Length - file.Pos, 0)
        file.RawRead(encrypted, encrypted.Size)
        payload := DPAPI.Unprotect(encrypted)

        if payload.Size < 4
            return []

        count := NumGet(payload, 0, "Int")

        if count <= 0
            return []

        list := []
        p := 4

        loop count {
            if p + 4 > payload.Size
                break

            timeLen := NumGet(payload, p, "Int"), p += 4

            if p + timeLen > payload.Size
                break

            timeStr := StrGet(payload.Ptr + p, timeLen, "UTF-8"), p += timeLen

            if p + 4 > payload.Size
                break

            srcLen := NumGet(payload, p, "Int"), p += 4

            if p + srcLen > payload.Size
                break

            srcStr := StrGet(payload.Ptr + p, srcLen, "UTF-8"), p += srcLen

            if p + 4 > payload.Size
                break

            txtLen := NumGet(payload, p, "Int")
            p += 4

            if p + txtLen > payload.Size
                break

            txtStr := StrGet(payload.Ptr + p, txtLen, "UTF-8")
            p += txtLen

            list.Push(Map("time", timeStr, "source", srcStr, "text", txtStr))
        }

        return list
    }

    static _BuildPayload() {
        chunks := []

        for item in AppState.History {
            timeStr := item["time"]
            srcStr := item["source"]
            txtStr := item["text"]

            timeSize := StrPut(timeStr, "UTF-8")
            srcSize := StrPut(srcStr, "UTF-8")
            txtSize := StrPut(txtStr, "UTF-8")

            total := 4 + timeSize + 4 + srcSize + 4 + txtSize
            buf := Buffer(total, 0)

            p := 0
            NumPut("Int", timeSize, buf, p), p += 4
            StrPut(timeStr, buf.Ptr + p, timeSize, "UTF-8"), p += timeSize
            NumPut("Int", srcSize, buf, p), p += 4
            StrPut(srcStr, buf.Ptr + p, srcSize, "UTF-8"), p += srcSize
            NumPut("Int", txtSize, buf, p), p += 4
            StrPut(txtStr, buf.Ptr + p, txtSize, "UTF-8")

            chunks.Push(buf)
        }

        header := Buffer(4, 0)
        NumPut("Int", AppState.History.Length, header, 0)
        chunks.InsertAt(1, header)

        totalSize := 0
        for chunk in chunks
            totalSize += chunk.Size

        payload := Buffer(totalSize, 0)
        p := 0

        for chunk in chunks {
            DllCall("Kernel32\RtlMoveMemory", "Ptr", payload.Ptr + p, "Ptr", chunk.Ptr, "Ptr", chunk.Size)
            p += chunk.Size
        }

        return payload
    }

    static Add(text, source := "Manual Copy") {
        if AppState.IgnoreNextClipChange {
            AppState.IgnoreNextClipChange := false
            return
        }

        if text == ""
            return

        if AppState.History.Length > 0 && AppState.History[1]["text"] == text
            return

        idx := this._FindDuplicate(text)
        if idx > 0
            AppState.History.RemoveAt(idx)

        timestamp := FormatTime(, "yyyy-MM-dd HH:mm:ss")
        item := Map("time", timestamp, "source", source, "text", text)

        AppState.History.InsertAt(1, item)

        while AppState.History.Length > AppState.MaxHistory
            AppState.History.Pop()

        this.revision++
        this.ScheduleSave()
    }

    static Delete(index) {
        if index >= 1 && index <= AppState.History.Length {
            AppState.History.RemoveAt(index)
            this.revision++
            this.ScheduleSave()
        }
    }

    static Trim(limit) {
        limit := Max(0, Integer(limit))
        if AppState.History.Length <= limit
            return

        while AppState.History.Length > limit
            AppState.History.Pop()

        this.revision++
        this.ScheduleSave()
    }

    static Get(index) {
        if index >= 1 && index <= AppState.History.Length
            return AppState.History[index]

        return ""
    }

    static ForceSave() {
        if this.saveTimer
            SetTimer(this.saveTimer, 0)

        if this.savePending
            this.DoSave()
    }

    static _FindDuplicate(text) {
        for index, item in AppState.History {
            if item["text"] == text
                return index
        }
        return 0
    }
}

ClipboardChanged(DataType) {
    if AppState.IgnoreNextClipChange {
        AppState.IgnoreNextClipChange := false
        return
    }

    if DataType != 1
        return

    text := A_Clipboard

    if InStr(text, A_Temp "\ClipTemp_")
        return

    AppState.LastManualClipboard := text

    if AppState.MaxHistory == 0
        return

    try sourceTitle := WinGetTitle("A")
    catch
        sourceTitle := "Unknown Window"

    HistoryManager.Add(text, sourceTitle)
}
