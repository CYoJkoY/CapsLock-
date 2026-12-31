#Requires AutoHotkey v2.0

class FileHelper {
    static MARKER_MID := Chr(1)
    static MARKER_END := Chr(2)

    static _simplePatterns := []
    static _regexPatterns := []
    static _regexReady := false

    static BuildIgnoreRegexes() {
        this._simplePatterns := []
        this._regexPatterns := []
        this._regexReady := false

        if !IsObject(AppState.IgnorePatterns) || AppState.IgnorePatterns.Length == 0
            return

        for rawPattern in AppState.IgnorePatterns {
            pattern := Trim(rawPattern)
            if pattern == "" || SubStr(pattern, 1, 1) == "#" || SubStr(pattern, 1, 1) == "!"
                continue

            if InStr(pattern, "**") || InStr(pattern, "?") {
                regexStr := this._GitignoreToRegex(pattern)
                if regexStr != "" {
                    try {
                        RegExMatch("", regexStr)
                        this._regexPatterns.Push({ pattern: pattern, regex: regexStr })
                    }
                }
            } else {
                this._simplePatterns.Push(pattern)
            }
        }
        this._regexReady := true
    }

    static _GitignoreToRegex(pattern) {
        patLen := StrLen(pattern)
        if patLen > 0 && SubStr(pattern, patLen, 1) == "/"
            pattern := SubStr(pattern, 1, patLen - 1)

        if SubStr(pattern, 1, 1) == "^"
            pattern := SubStr(pattern, 2)

        pattern := StrReplace(pattern, "/**/", this.MARKER_MID)
        pattern := StrReplace(pattern, "/**", this.MARKER_END)

        result := ""
        i := 1
        len := StrLen(pattern)

        while i <= len {
            ch := SubStr(pattern, i, 1)
            if ch == this.MARKER_MID || ch == this.MARKER_END {
                result .= "(?:[\\/].*)?"
                i++
                continue
            }
            if ch == "*" {
                if i < len && SubStr(pattern, i + 1, 1) == "*" {
                    prevCh := (i > 1) ? SubStr(pattern, i - 1, 1) : ""
                    nextCh := (i + 2 <= len) ? SubStr(pattern, i + 2, 1) : ""
                    if (prevCh == "" || prevCh == "/") && nextCh == "/" {
                        result .= "(?:.*[\\/])?"
                        i += 3
                        continue
                    } else if i + 1 == len {
                        result .= ".*"
                        i += 2
                        continue
                    }
                }
                result .= "[^\\/]*"
                i++
                continue
            }
            if ch == "?" {
                result .= "[^\\/]"
                i++
                continue
            }
            if ch == "/" {
                result .= "[\\/]"
                i++
                continue
            }
            if ch ~= "[\\.\\^\$\(\)\|\[\]\{\}\+\\\\]"
                result .= "\\" ch
            else
                result .= ch
            i++
        }
        return "^" result "(?:[\\/].*)?$"
    }

    static ShouldIgnore(filePath) {
        if !IsObject(AppState.IgnorePatterns) || AppState.IgnorePatterns.Length == 0
            return false

        if !this._regexReady
            this.BuildIgnoreRegexes()

        normalized := StrReplace(filePath, "\", "/")
        while SubStr(normalized, -1) == "/"
            normalized := SubStr(normalized, 1, StrLen(normalized) - 1)

        SplitPath(filePath, &fileName)

        for pattern in this._simplePatterns {
            try {
                if DllCall("shlwapi\PathMatchSpecW", "str", normalized, "str", pattern, "int")
                    return true
                if DllCall("shlwapi\PathMatchSpecW", "str", fileName, "str", pattern, "int")
                    return true
            }
        }

        for entry in this._regexPatterns {
            try {
                if RegExMatch(normalized, entry.regex)
                    return true
            }
        }
        return false
    }

    static MergeFilteredFiles(filePaths, &failed) {
        failed := 0
        parts := []
        timestamp := FormatTime(, "yyyy-MM-dd HH:mm:ss")
        for filePath in filePaths {
            content := this.ReadFileContentSafe(filePath, &readFailed, &fileSize)
            if readFailed
                failed++
            if content == ""
                continue
            parts.Push(this.BuildFileHeader(filePath, timestamp, fileSize))
            parts.Push(content "`n`n")
        }
        return RTrim(Join(parts, ""), "`n")
    }

    static BuildFileHeader(filePath, timestamp, fileSize) {
        SplitPath(filePath, &fileName)
        sizeStr := this.FormatBytes(fileSize)
        header := "; =========================================================================`n"
        header .= "; FILE: " filePath "`n"
        header .= "; NAME: " fileName " | SIZE: " sizeStr " | TIME: " timestamp "`n"
        header .= "; =========================================================================`n"
        return header
    }

    static ReadFileContentSafe(filePath, &failed, &fileSize := 0) {
        failed := false
        try {
            file := FileOpen(filePath, "r", "UTF-8")
            try {
                fileSize := file.Length
                return file.Read()
            } finally {
                file.Close()
            }
        } catch {
            failed := true
            return ""
        }
    }

    static CollectFilesFromFolder(folderPath, recursive := true, fileList := unset) {
        if !IsSet(fileList)
            fileList := []

        folderPath := RTrim(folderPath, "\/")
        if this.ShouldIgnore(folderPath)
            return fileList

        flags := recursive ? "FR" : "F"
        try {
            loop files, folderPath "\*", flags {
                if !this.ShouldIgnore(A_LoopFileFullPath)
                    fileList.Push(A_LoopFileFullPath)
            }
        }
        return fileList
    }

    static FormatBytes(bytes) {
        if bytes < 1024
            return bytes " B"
        else if bytes < 1048576
            return Round(bytes / 1024, 1) " KB"
        else if bytes < 1073741824
            return Round(bytes / 1048576, 1) " MB"
        else if bytes < 1099511627776
            return Round(bytes / 1073741824, 1) " GB"
        else
            return Round(bytes / 1099511627776, 1) " TB"
    }
}
