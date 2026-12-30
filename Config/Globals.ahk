#Requires AutoHotkey v2.0

class AppState {
    ; --- Core Data ---
    static History := []
    static MaxHistory := 10000
    static TargetWindow := 0

    ; --- Quick Phrase ---
    static QuickPhraseEnabled := true
    static QuickPhraseFile := A_ScriptDir "\configs\QuickPhrases.ini"
    static QuickPhraseContentDir := A_ScriptDir "\configs\QuickPhrases"
    static QuickPhraseGui := ""
    static QuickPhraseManagerGui := ""
    static QuickPhraseVariableGui := ""
    static QuickPhraseTransactionActive := false
    static QuickPhraseExternalTarget := ""

    ; --- Settings ---
    static DisabledHotkeyProcesses := []
    static DisabledHotkeyGroups := Map()
    static HotkeyBindings := Map()
    static PasteMode := 1
    static DeleteMode := 1
    static DeleteDelay := 10
    static CleanupInterval := 30
    static ThemeMode := "dark"

    ; --- Runtime State ---
    static LastManualClipboard := ""
    static CopyingPlainText := false
    static Pasting := false
    static InternalClipboardSequence := 0
    static TempFileCounter := 0

    static NextTempFile(prefix, extension, suffix := "") {
        static session := DllCall("GetCurrentProcessId", "UInt") "_" A_TickCount
        suffix := RegExReplace(suffix, '[\\/:*?"<>|]', "_")
        if !RegExMatch(extension, "^[A-Za-z0-9]{1,16}$") || !RegExMatch(prefix, "^[A-Za-z0-9_]{1,40}$")
            throw ValueError("Invalid temporary file name", -1, prefix "." extension)

        loop 10000 {
            counter := ++this.TempFileCounter
            base := A_Temp "\" prefix "_" session "_" counter
            budget := 240 - StrLen(base) - StrLen(extension) - 1
            if budget < 0
                throw ValueError("Temporary directory path is too long", -1, A_Temp)
            candidate := base (budget ? SubStr(suffix, 1, budget) : "") "." extension
            if !FileExist(candidate)
                return candidate
        }
        throw Error("Unable to allocate a unique temporary file", -1, prefix)
    }

    static ClipboardSequence() => DllCall("GetClipboardSequenceNumber", "UInt")

    static WriteClipboard(value) {
        previous := Critical("On")
        try {
            A_Clipboard := value
            this.MarkInternalClipboardChange()
            return true
        } finally {
            Critical(previous)
        }
    }

    static MarkInternalClipboardChange() {
        return this.InternalClipboardSequence := this.ClipboardSequence()
    }

    static IsInternalClipboardChange(sequence) {
        return sequence != 0 && sequence == this.InternalClipboardSequence
    }
    static FullHistoryGui := ""
    static SettingsGui := ""
    static MenuPosX := 0
    static MenuPosY := 0
    static ImageMagickExe := ""

    ; --- Shift layer indicator ---
    static ShiftLayerTimer := ""

    ; --- Language ---
    static CurrentLanguage := ""

    ; --- Paths ---
    static ConfigFile := A_ScriptDir "\configs\Config.ini"
    static HistoryFile := A_ScriptDir "\configs\ClipHistory.bin"
    static LogDir := A_ScriptDir "\configs\logs"
    ; Legacy-only: the single-byte key that obfuscated clipboard history files
    ; written before the DPAPI format. New writes never use it.
    static ENCRYPT_KEY := 0x5A
    static _init := DirExist(A_ScriptDir "\configs") ? "" : DirCreate(A_ScriptDir "\configs")

    ; --- UI Constants ---
    static MAX_VISIBLE_MENU := 12
    static MAX_FULL_HISTORY_DISPLAY := 50

    ; --- File Types ---
    static TextFormats := [
        "txt", "log", "md", "rtf",
        "tex", "wri", "ini", "cfg",
        "json", "xml", "yaml", "yml",
        "toml", "properties", "env",
        "c", "cpp", "cxx", "h", "js",
        "ts", "html", "htm", "css", "php",
        "jsp", "asp", "apsx", "vue", "scss",
        "sass", "less", "py", "java", "go",
        "rs", "rb", "kt", "sql", "r",
        "lua", "vb", "bat", "cmd", "sh", "ps1",
        "gd", "gdshader", "tres", "tscn"
    ]

    static ImageFormats := [
        "png", "jpg", "jpeg", "bmp",
        "gif", "tiff", "tif", "webp",
        "ico", "heic"
    ]

    ; --- Paste heuristics ---
    static TextInputControls := [
        "Edit", "RichEdit", "RichEdit20A", "RichEdit20W", "RICHEDIT50W",
        "Scintilla", "TMemo", "TSyntaxMemo", "AkelEditA", "AkelEditW",
        "TJvRichEdit", "TEdit", "EditControl"
    ]

    ; --- Ignore / Auto Clean ---
    static IgnorePatterns := []
    static AutoCleanEnabled := false
    static MaxHistoryItems := 500

    ; --- Window Hole ---
    static WindowHoleDiameter := 360
    static WindowHoleShape := "circle"
    static WindowHoleActivation := "hold"
    static WindowHoleUpdateInterval := 30
    static WindowHoleFallbackToMinimize := true
    static WindowHoleAllowedExecutables := []
    static WindowHoleExcludedExecutables := []
    static WindowHoleAllowedClasses := []
    static WindowHoleExcludedClasses := []

    ; --- Window Switcher ---
    static WindowSwitcherShowIcons := true
    static WindowSwitcherIconSize := 24
    static WindowSwitcherDensity := "normal"
    static WindowSwitcherShowProcess := true
    static WindowSwitcherHighlightRow := true

    static WindowSwitcherIconSizes := [16, 20, 24, 32]
    static WindowSwitcherDensities := ["compact", "normal", "spacious"]

    ; --- Always-on-top indicator ---
    ; Persistent pin badge on the windows CapsLock + T pinned. Windows that are
    ; topmost for any other reason are not badged. Without the badge the pinned
    ; state is only visible for the lifetime of the OSD toast.
    static AlwaysOnTopIndicator := true

    ; --- Spotlight (CapsLock + G) ---
    static SpotlightRadius := 180          ; clear radius in px (40 - 900)
    static SpotlightSoftness := 60         ; feather width in px (0 - 250)
    static SpotlightDarkness := 55         ; dim opacity in % (5 - 95)
    static SpotlightShape := "circle"      ; circle | rounded | square
    static SpotlightActivation := "toggle" ; hold | toggle
    static SpotlightAnimation := true
    static SpotlightUpdateInterval := 16   ; cursor tracking period in ms

    static SpotlightShapes := ["circle", "rounded", "square"]
    static SpotlightActivations := ["hold", "toggle"]

    ; --- Dynamic Zoom (CapsLock + Z) ---
    static ZoomFactor := 3                 ; magnification factor (2 - 16)
    static ZoomActivation := "toggle"      ; hold | toggle
    static ZoomUpdateInterval := 16        ; cursor tracking period in ms

    static ZoomActivations := ["hold", "toggle"]

    ; --- Mouse Control ---
    static MouseControlSpeedPercent := 100
    static MouseControlSpeedMin := 20
    static MouseControlSpeedMax := 300

    ; --- Pandoc Settings ---
    static PandocExe := ""
    static PandocOutputFormat := "docx"

    ; --- Cloud Sync ---
    static CloudSyncEnabled := false
    static CloudSyncProvider := "gist"
    static CloudSyncTarget := ""
    static CloudSyncAutoEnabled := false
    static CloudSyncInterval := 30
    static CloudSyncDeviceName := ""
    static CloudSyncGitHubOwner := ""
    static CloudSyncGitHubRepository := ""
    static CloudSyncGitHubBranch := "main"
    static CloudSyncGitHubPath := "CapsLockSync/capslock-sync.json"
    static CloudSyncWebDavUrl := ""
    static CloudSyncWebDavPath := "capslock-sync.json"
    static CloudSyncGoogleClientId := ""
    static CloudSyncOneDriveClientId := ""
    static CloudSyncOneDriveTenant := "common"
    static CloudSyncOneDrivePath := "CapsLock-/capslock-sync.json"
    static CloudSyncState := "disabled"
    static CloudSyncLastSuccess := ""
    static CloudSyncConflict := false
    static CloudSyncApplying := false
    static CloudSyncLocalDirty := false
    static CloudSyncLastError := ""

    static CloudSyncDir := A_ScriptDir "\configs\CloudSync"
    static CloudSyncStateFile := A_ScriptDir "\configs\CloudSync\state.ini"
    static CloudSyncBaseFile := A_ScriptDir "\configs\CloudSync\base.json"
    static CloudSyncCredentialFile := A_ScriptDir "\configs\CloudSync\credentials.dat"
    static CloudSyncBackupDir := A_ScriptDir "\configs\CloudSync\backups"
    static CloudSyncConflictDir := A_ScriptDir "\configs\CloudSync\conflicts"
    static CloudSyncStagingDir := A_ScriptDir "\configs\CloudSync\staging"

    ; --- Pandoc format lists ---
    static PandocInputFormats := [
        "asciidoc", "biblatex", "bibtex", "bits", "commonmark", "commonmark_x",
        "creole", "csljson", "csv", "djot", "docbook", "docx", "dokuwiki",
        "endnotexml", "epub", "fb2", "gfm", "haddock", "html", "ipynb", "jats",
        "jira", "json", "latex", "man", "markdown", "markdown_github",
        "markdown_mmd", "markdown_phpextra", "markdown_strict", "mdoc",
        "mediawiki", "muse", "native", "odt", "opml", "org", "pod", "pptx", "ris",
        "rst", "rtf", "t2t", "textile", "tikiwiki", "tsv", "twiki", "typst",
        "vimwiki", "xlsx", "xml"
    ]

    static PandocOutputFormats := [
        "ansi", "asciidoc", "asciidoc_legacy", "asciidoctor", "bbcode",
        "bbcode_fluxbb", "bbcode_hubzilla", "bbcode_phpbb", "bbcode_steam",
        "bbcode_xenforo", "beamer", "biblatex", "bibtex", "chunkedhtml",
        "commonmark", "commonmark_x", "context", "csljson", "djot", "docbook",
        "docbook4", "docbook5", "docx", "dokuwiki", "dzslides", "epub", "epub2",
        "epub3", "fb2", "gfm", "haddock", "html", "html4", "html5", "icml",
        "ipynb", "jats", "jats_archiving", "jats_articleauthoring",
        "jats_publishing", "jira", "json", "latex", "man", "markdown",
        "markdown_mmd", "markdown_phpextra", "markdown_strict", "markua", "mediawiki",
        "ms", "muse", "native", "odt", "opendocument", "opml", "org", "pdf", "plain",
        "pptx", "revealjs", "rst", "rtf", "s5", "slideous", "slidy", "t2t", "tei",
        "texinfo", "textile", "typst", "vimdoc", "xml", "xwiki", "zimwiki"
    ]
}
