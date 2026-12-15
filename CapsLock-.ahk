#Requires AutoHotkey v2.0
#SingleInstance Force
A_HotkeyInterval := 0
Persistent()

FileInstall("lang.csv", A_ScriptDir "\lang.csv", 1)

;@Ahk2Exe-AddResource assets\AlwaysOnTopOn.wav, SND_ON
;@Ahk2Exe-AddResource assets\AlwaysOnTopOff.wav, SND_OFF

#Include "Config\Globals.ahk"
#Include "Core\ApplicationProfiles.ahk"
#Include "Core\AppVersion.ahk"
#Include "Config\Encryption.ahk"
#Include "Config\ConfigManager.ahk"

#Include "Core\MouseControl.ahk"
#Include "Hotkeys\HotkeyBindings.ahk"
#Include "Hotkeys\HotkeyRegistry.ahk"
#Include "Hotkeys\HotkeyActions.ahk"
#Include "Hotkeys\PasteHandler.ahk"
#Include "Hotkeys\HotkeyReference.ahk"

#Include "Utils\Language.ahk"
#Include "Utils\ResourceSound.ahk"
#Include "Utils\MethodsUtils.ahk"
#Include "Utils\DarkInputDialog.ahk"
#Include "Utils\Json.ahk"
#Include "Utils\Hash.ahk"
#Include "Utils\Base64.ahk"
#Include "Utils\Random.ahk"
#Include "Utils\HttpClient.ahk"
#Include "Utils\SecureStorage.ahk"
#Include "Utils\Logger.ahk"

#Include "Core\QuickPhraseStore.ahk"
#Include "Core\CloudSyncIdentity.ahk"
#Include "Core\CloudSyncCredentials.ahk"
#Include "Core\CloudSyncState.ahk"
#Include "Core\CloudSyncModel.ahk"
#Include "Core\CloudSyncSerializer.ahk"
#Include "Core\CloudSyncMerger.ahk"
#Include "Core\CloudSyncStorage.ahk"
#Include "Core\CloudSyncProvider.ahk"
#Include "Core\CloudSyncProviderFactory.ahk"
#Include "Core\CloudSyncCoordinator.ahk"
#Include "Core\Providers\GitHubGistProvider.ahk"
#Include "Core\Providers\GitHubRepositoryProvider.ahk"
#Include "Core\Providers\GoogleOAuth.ahk"
#Include "Core\Providers\GoogleDriveProvider.ahk"
#Include "Core\Providers\OneDriveOAuth.ahk"
#Include "Core\Providers\OneDriveProvider.ahk"
#Include "Core\Providers\WebDavProvider.ahk"
#Include "Core\Clipboard.ahk"
#Include "Core\ClipboardPaste.ahk"
#Include "Core\FileValidation.ahk"
#Include "Core\FileOperations.ahk"
#Include "Core\FileDeleter.ahk"
#Include "Core\ImageToPdf.ahk"
#Include "Core\ImageTools.ahk"
#Include "Core\Cleanup.ahk"
#Include "Core\WindowUtils.ahk"
#Include "Core\WindowFullScreen.ahk"
#Include "Core\TrayHider.ahk"
#Include "Core\CursorFx.ahk"
#Include "Core\Spotlight.ahk"
#Include "Core\Zoom.ahk"
#Include "Core\WindowHole.ahk"
#Include "Core\Pandoc.ahk"

#Include "History\HistoryStorage.ahk"
#Include "History\HistoryMenu.ahk"
#Include "History\HistoryPaste.ahk"
#Include "History\PasteQueue.ahk"
#Include "History\HistoryDelete.ahk"
#Include "History\HistoryQueries.ahk"
#Include "History\FullHistoryGui.ahk"
#Include "History\FullHistoryHandlers.ahk"
#Include "History\CustomMenu.ahk"

#Include "Tray\TrayMenu.ahk"
#Include "Tray\TraySettings.ahk"

#Include "UI\Cheatsheet.ahk"
#Include "UI\OSD.ahk"
#Include "UI\PinIndicator.ahk"
#Include "UI\PreviewGui.ahk"
#Include "UI\Theme.ahk"
#Include "UI\ThemeHelper.ahk"
#Include "UI\WindowIcons.ahk"
#Include "UI\WindowSwitcherGui.ahk"
#Include "UI\CloudSyncGui.ahk"
#Include "UI\CloudSyncConflictGui.ahk"
#Include "UI\QuickPhraseOrder.ahk"
#Include "UI\QuickPhraseGui.ahk"
#Include "UI\ApplicationProfilesGui.ahk"
#Include "UI\HotkeySettingsGui.ahk"
#Include "UI\SettingsGui.ahk"
#Include "UI\ImageToolsGui.ahk"
#Include "UI\CommandPaletteGui.ahk"

if A_IsCompiled {
    try {
        if A_PtrSize == 8
            FileInstall("lib\FileDeleter-x64.dll", A_ScriptDir "\FileDeleter-x64.dll", 1)
        else
            FileInstall("lib\FileDeleter-x86.dll", A_ScriptDir "\FileDeleter-x86.dll", 1)
        FileDeleter.LoadNativeLibrary(A_ScriptDir "\FileDeleter-" (A_PtrSize == 8 ? "x64" : "x86") ".dll")
    }
} else
    FileDeleter.LoadNativeLibrary(A_ScriptDir "\lib\FileDeleter-" (A_PtrSize == 8 ? "x64" : "x86") ".dll")

Logger.Init(AppState.LogDir "\CapsLock-.log")
OnError(CapsLockUnhandledError)
Logger.Info("Application started (v" AppVersion.Current ")")

Language.SetCloudSyncDirtyCallback(ObjBindMethod(CloudSyncCoordinator, "MarkLocalChanged"))

Language.Load()
ConfigManager.Load()
Spotlight.Prepare()
HotkeyRegistry.Initialize()
Theme.Init()
HistoryManager.Load()
QuickPhraseStore.SetOnChange(QuickPhraseRefreshOpenViews)
QuickPhraseStore.Load()
CloudSyncIdentity.Initialize()
CloudSyncState.Initialize()
CloudSyncCoordinator.Initialize()
FileHelper.BuildIgnoreRegexes()
PinIndicator.Init()

if AppState.AutoCleanEnabled
    SetTimer(AutoCleanHistory, 60000)

TraySetup()
OnClipboardChange(ClipboardChanged)

OnExit((*) => (
    Logger.Info("Application shutting down"),
    CloudSyncCoordinator.Shutdown(),
    WindowHole.Stop(),
        Spotlight.Stop(true),
    Zoom.Stop(true),
    MouseControl.Stop(),
    DeactivateShiftLayer(),
    PinIndicator.Clear(),
    RestoreManagedWindows(),
    HistoryManager.ForceSave(),
    CleanupManager.OnExit()
))

CapsLockUnhandledError(err, mode) {
    text := "Unhandled error (" mode "): " err.Message
    try text .= "`n  What: " err.What
    try text .= "`n  File: " err.File " (line " err.Line ")"
    try text .= "`n" err.Stack
    Logger.Error(text)
    return 0
}
