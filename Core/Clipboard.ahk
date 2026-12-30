#Requires AutoHotkey v2.0

class ClipboardHelper {
    static SetClipboardFile(filePath) {
        return this.SetClipboardFiles([filePath])
    }

    static SetClipboardFiles(fileArray) {
        if fileArray.Length == 0
            return false

        static DROPFILES_SIZE := 20

        totalBytes := DROPFILES_SIZE + 2

        for path in fileArray
            totalBytes += (StrLen(path) + 1) * 2

        buf := Buffer(totalBytes, 0)

        NumPut("UInt", DROPFILES_SIZE, buf, 0)
        NumPut("UInt", 1, buf, 16)

        offset := DROPFILES_SIZE

        for path in fileArray {
            StrPut(path, buf.Ptr + offset, StrLen(path) + 1, "UTF-16")
            offset += (StrLen(path) + 1) * 2
        }

        hMem := DllCall("GlobalAlloc", "UInt", 0x42, "Ptr", buf.Size, "Ptr")
        if !hMem
            return false
        try {
            pMem := DllCall("GlobalLock", "Ptr", hMem, "Ptr")
            if !pMem
                return false
            try
                DllCall("RtlMoveMemory", "Ptr", pMem, "Ptr", buf.Ptr, "Ptr", buf.Size)
            finally
                DllCall("GlobalUnlock", "Ptr", hMem)
            if !this.OpenClipboard()
                return false
            try {
                if !DllCall("EmptyClipboard")
                    return false
                try {
                    if !DllCall("SetClipboardData", "UInt", 0xF, "Ptr", hMem, "Ptr")
                        return false
                    hMem := 0
                    return true
                } finally {
                    AppState.MarkInternalClipboardChange()
                }
            } finally {
                this.CloseClipboard()
            }
        } finally {
            if hMem
                DllCall("GlobalFree", "Ptr", hMem)
        }
    }

    static ClearClipboard() {
        if this.OpenClipboard() {
            try {
                if DllCall("EmptyClipboard")
                    AppState.MarkInternalClipboardChange()
            } finally {
                this.CloseClipboard()
            }
        }
    }

    ; Copy selected text as plain text.
    static CopyAsPlainText() {
        if AppState.CopyingPlainText || AppState.Pasting
            return ""
        AppState.CopyingPlainText := true
        restoreSequence := 0
        try {
            before := AppState.ClipboardSequence()
            bak := ClipboardAll()
            if before != AppState.ClipboardSequence()
                return ""
            AppState.WriteClipboard("")
            restoreSequence := AppState.InternalClipboardSequence
            Send("^c")

            if !ClipWait(1)
                return ""
            readSequence := AppState.ClipboardSequence()
            if DllCall("IsClipboardFormatAvailable", "UInt", 15) || (text := A_Clipboard) == ""
                return ""
            if readSequence != AppState.ClipboardSequence()
                return ""

            AppState.WriteClipboard(text)
            restoreSequence := 0
            return text
        } catch {
            return ""
        } finally {
            try {
                if restoreSequence && restoreSequence == AppState.ClipboardSequence()
                    AppState.WriteClipboard(bak)
            }
            AppState.CopyingPlainText := false
        }
    }

    static OpenClipboard() {
        loop 3 {
            if DllCall("OpenClipboard", "Ptr", A_ScriptHwnd)
                return true

            Sleep(50)
        }

        return false
    }

    static CloseClipboard() {
        DllCall("CloseClipboard")
    }
}
