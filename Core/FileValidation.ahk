#Requires AutoHotkey v2.0

class PathDetector {
    static Classify(text) {
        if !(text is String) || text == ""
            return {type: "empty"}

        files := [], folders := []
        allImages := true
        sawPath := false
        loop parse text, "`n" {
            path := Trim(A_LoopField, " `t`r")
            if path == ""
                continue
            if SubStr(path, 1, 1) == '"' && SubStr(path, -1) == '"'
                path := SubStr(path, 2, -1)
            if path == "" || InStr(path, "*") || InStr(path, "?", , SubStr(path, 1, 4) == "\\?\" ? 5 : 1)
                return {type: "plain"}
            attrs := FileExist(path)
            if !attrs
                return {type: "plain"}
            sawPath := true
            if FileHelper.ShouldIgnore(path)
                continue
            if InStr(attrs, "D") {
                folders.Push(path)
            } else {
                files.Push(path)
                if allImages && (InStr(path, A_Temp "\ClipTemp_") || !this.IsImageExtension(path))
                    allImages := false
            }
        }

        if !files.Length && !folders.Length
            return {type: sawPath ? "ignored" : "empty"}
        if folders.Length
            kind := files.Length ? "mixed" : "folder"
        else
            kind := allImages ? "image" : "file"
        return {type: kind, files: files, folders: folders}
    }

    static IsImageExtension(filePath) {
        SplitPath(filePath, , , &ext)
        ext := StrLower(ext)
        for fmt in AppState.ImageFormats
            if ext == fmt
                return true
        return false
    }

    static IsFolderPath(path) => DirExist(path) != ""
}
