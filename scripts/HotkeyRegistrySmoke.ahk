#Requires AutoHotkey v2.0
#SingleInstance Force

; Runtime checks for configurable bindings: canonical suffix parsing, conflict
; rejection, live re-registration, persistence round-trip, and restoring
; defaults. The stubs replace the collaborators the registry only needs when a
; hotkey actually fires.
class AppState {
    static HotkeyBindings := Map()
    static QuickPhraseEnabled := true
    static SpotlightRadius := 80
    static SpotlightSoftness := 20
    static SpotlightDarkness := 55
    static SpotlightShape := "circle"
    static SpotlightActivation := "toggle"
    static SpotlightAnimation := true
    static SpotlightUpdateInterval := 16
    static ZoomFactor := 3
    static ZoomActivation := "toggle"
    static ZoomUpdateInterval := 16
}

class PasteQueue {
    static Active := false
    static IsActive() => this.Active
    static Next(*) {
    }
    static Skip(*) {
    }
    static Stop(*) {
    }
}

class ConfigManager {
    static Save(*) {
    }
}

class HotkeySettingsGui {
    static IsCapturing() {
        return false
    }
}

class FileDeleter {
    static Busy := false

    static IsFileBrowserActive() {
        return false
    }

    static ConfirmDelete() {
    }
}

Join(values, separator := " ") {
    result := ""
    for index, value in values
        result .= (index > 1 ? separator : "") value
    return result
}

JumpToLine(*) {
}

TerminateProcessByPid(*) {
}

RestartExplorer(*) {
}

ToggleAlwaysOnTopWithOSD(*) {
}

CopyAsPlainTextAndAddToHistory(*) {
}

PasteWithCurrentMode(*) {
}

ShowHistoryMenu(*) {
}

ChangeCaseOfLastCopy(*) {
}

ConvertWithPandoc(*) {
}

OpenTempFolder(*) {
}

QuickPhraseHandleHotkey(*) {
}

ToggleMaximizeActive(*) {
}

MinimizeActive(*) {
}

DeactivateShiftLayer(*) {
}

AdjustOpacityShortcut(*) {
}

ToggleGhostOpacity(*) {
}

CapsLockShortcutGroupAvailable(*) {
    return true
}

WindowOpacityHotkeysAvailable(*) {
    return true
}

QuickPhraseUiActive(*) {
    return false
}

class WindowSwitcherGui {
    static Show(*) {
    }
}

class CommandPaletteGui {
    static Show(*) {
    }
}

class HotkeyReferenceGui {
    static Toggle(*) {
    }
}

class SettingsGui {
    static Toggle(*) {
    }
}

class ImageToolsGui {
    static Toggle(*) {
    }
}

Clamp(value, minimum, maximum) => Min(maximum, Max(minimum, value))
Lang(key, fallback := "") => fallback != "" ? fallback : key
ShowToolTip(message, *) => FileAppend(message "`n", "*")

#Include "..\Core\CursorFx.ahk"
#Include "..\Core\Spotlight.ahk"
#Include "..\Core\Zoom.ahk"

OnExit((*) => (Spotlight.Stop(true), Zoom.Stop()))

class WindowHole {
    static HandleXDown(*) {
    }

    static HandleXUp(*) {
    }
}

class WindowFullScreen {
    static Toggle(*) {
    }
}

class TrayHider {
    static HideActive(*) {
    }
}

#Include "..\Hotkeys\HotkeyRegistry.ahk"

Fail(message) {
    FileAppend("FAIL: " message "`n", "*")
    ExitApp(1)
}

Check(condition, message) {
    if !condition
        Fail(message)
}

HotkeyRegistry.Initialize()

SendLevel(1)
SendEvent("g")
Sleep(60)
Check(Spotlight.Active, "G key-down must dispatch to Spotlight")
Check(!HotkeyRegistry._held.Has("spotlight"), "G key-up must release the registry latch")
SendEvent("g")
Sleep(60)
Check(!Spotlight.Active, "a second G press must dispatch again")
SendEvent("z")
Sleep(60)
Check(Zoom.Active, "Z key-down must dispatch to Zoom")
Check(!HotkeyRegistry._held.Has("zoom"), "Z key-up must release the registry latch")
SendEvent("z")
Sleep(60)
Check(!Zoom.Active, "a second Z press must dispatch again")
SendLevel(0)

for id, expected in Map("queueNext", "^v", "queueSkip", "^+v", "queueStop", "^Esc") {
    Check(HotkeyRegistry.GetSuffix(id) == expected, "queue default is incorrect: " id)
    definition := HotkeyRegistry.GetDefinition(id)
    Check(!HotkeyRegistry._IsAvailable(definition), "queue shortcut enabled without queue: " id)
    PasteQueue.Active := true
    Check(HotkeyRegistry._IsAvailable(definition), "queue shortcut disabled with queue: " id)
    PasteQueue.Active := false
    HotkeyRegistry._queueHeld[id] := true
    Check(HotkeyRegistry._IsAvailable(definition), "last queue action must consume repeats until key-up: " id)
    HotkeyRegistry._queueHeld.Delete(id)
}
Check(HotkeyRegistry.SetSuffix("queueNext", "^b"), "queue hotkey should support rebinding")
Check(HotkeyRegistry.GetDisplayKey("queueNext") == "CapsLock + Ctrl + B", "queue display ignored custom binding")
Check(!HotkeyRegistry.SetSuffix("queueSkip", "^b"), "queue hotkey conflict was accepted")
HotkeyRegistry.ResetDefaults()

; Defaults are displayed with the fixed CapsLock prefix.
Check(HotkeyRegistry.GetDisplayKey("fileDelete") == "CapsLock + Shift + D",
    "file deletion should default to CapsLock + Shift + D")
Check(HotkeyRegistry.GetDisplayKey("tempFolder") == "CapsLock + Alt + Q",
    "legacy custom-binding defaults should remain readable")
Check(HotkeyRegistry.Deserialize("version=3|restartTaskManager=+r")["restartExplorer"] == "+r",
    "a saved Task Manager restart binding must migrate to the Explorer restart")
for id in ["spotlight", "zoom"] {
    Check(!HotkeyRegistry.GetDefinition(id).HasProp("paletteOnly"), "visual shortcut should be direct: " id)
    Check(HotkeyRegistry._active.Has(id), "visual shortcut must register by default: " id)
}
Check(HotkeyRegistry.GetSuffix("spotlight") == "g", "spotlight should default to G")
Check(HotkeyRegistry.GetSuffix("zoom") == "z", "zoom should default to Z")
Check(HotkeyRegistry.Deserialize("spotlight=o|zoom=z|killProcess=+k")["killProcess"] == "+k",
    "visual migration must preserve unrelated custom bindings")
migrated := HotkeyRegistry.Deserialize("spotlight=o|zoom=z|killProcess=g|gotoLine=z")
Check(migrated["killProcess"] == "g" && migrated["gotoLine"] == "z",
    "new defaults must not displace existing custom bindings")
Check(migrated["spotlight"] == "o" && migrated["zoom"] == "+z",
    "conflicting new defaults should fall back to free visual combinations")
Check(HotkeyRegistry.Deserialize("spotlight=o|zoom=z")["spotlight"] == "g", "legacy O default must migrate to G")
Check(HotkeyRegistry.Deserialize("spotlight=o|zoom=z")["zoom"] == "z", "saved Z binding must survive migration")
Check(HotkeyRegistry.Deserialize("").Count == 0, "a missing hotkey section should use the current defaults")
Check(HotkeyRegistry.Deserialize("version=2|spotlight=o")["spotlight"] == "g",
    "version 2 O default must migrate to G")
migratedV2 := HotkeyRegistry.Deserialize("version=2|spotlight=o|zoom=z|killProcess=g|gotoLine=z")
Check(migratedV2["killProcess"] == "g" && migratedV2["gotoLine"] == "z"
    && migratedV2["spotlight"] == "o" && migratedV2["zoom"] == "+z",
    "version 2 migration must preserve occupied G/Z and choose free visual bindings")
Check(HotkeyRegistry.Deserialize("version=3|spotlight=o")["spotlight"] == "o",
    "explicit custom O binding in version 3 must remain O")
Check(HotkeyRegistry.Deserialize("version=2|spotlight=!g")["spotlight"] == "!g",
    "version 2 custom spotlight binding must survive")
AppState.HotkeyBindings := HotkeyRegistry.Deserialize("version=2|spotlight=o|zoom=z")
Check(HotkeyRegistry.GetDisplayKey("spotlight") == "CapsLock + G",
    "settings display must use the migrated G binding")
HotkeyRegistry.ResetDefaults()
Check(HotkeyRegistry.Deserialize("spotlight=!g")["spotlight"] == "!g", "custom spotlight binding must survive")
for id in ["pandoc", "tempFolder", "imageTools"] {
    definition := HotkeyRegistry.GetDefinition(id)
    Check(definition.HasProp("paletteOnly"), "low-frequency action should use the command palette: " id)
    Check(!HotkeyRegistry._active.Has(id), "palette-only action must not register a default hotkey: " id)
    for visibleDefinition in HotkeyRegistry.GetSettingsDefinitions()
        Check(visibleDefinition.id != id, "palette-only action should not clutter hotkey settings: " id)
}
for id in ["opacityIncrease", "opacityDecrease", "ghost"] {
    definition := HotkeyRegistry.GetDefinition(id)
    Check(!definition.HasProp("paletteOnly"), "mouse opacity gesture is bound directly: " id)
    Check(HotkeyRegistry._active.Has(id), "mouse opacity gesture registers its default hotkey: " id)
    visible := false
    for visibleDefinition in HotkeyRegistry.GetSettingsDefinitions()
        if visibleDefinition.id == id
            visible := true
    Check(visible, "mouse opacity gesture stays configurable: " id)
}
for id in ["cheatsheetF1", "maximize8", "maximizeNum8", "minimize2", "minimizeNum2",
    "fullscreen8", "fullscreenNum8", "hideTray2", "hideTrayNum2"] {
    Check(HotkeyRegistry.GetDefinition(id).HasProp("legacy"), "duplicate binding should be retained for old configs: " id)
    Check(!HotkeyRegistry._active.Has(id), "legacy alias must not register by default: " id)
}
Check(!HotkeyRegistry.GetDefinition("commandPalette").HasProp("paletteOnly"),
    "the command palette must remain directly accessible")
groupedWords := HotkeyRegistry.GetDisplayKeys(["selectWordLeft", "selectWordRight"])
Check(groupedWords == "CapsLock + Shift + Left / Right",
    "grouped displays should share the CapsLock prefix, got: " groupedWords)
Check(HotkeyRegistry.GetDisplayKey("selectCurrent") == "CapsLock + Space",
    "named keys should display with their conventional names")
Check(HotkeyRegistry.DisplaySuffix("+space") == "CapsLock + Shift + Space",
    "captured suffixes should display named keys in canonical case")
Check(HotkeyRegistry.DisplaySuffix("!lbutton") == "CapsLock + Alt + Left Button",
    "captured mouse suffixes should display their friendly name")
Check(HotkeyRegistry.GetDisplayKey("maximize") == "CapsLock + W",
    "maximize should have one predictable default key")
Check(HotkeyRegistry.GetDisplayKey("fullscreen") == "CapsLock + Shift + W",
    "fullscreen should have one predictable default key")
Check(HotkeyRegistry.GetDisplayKey("hideTray") == "CapsLock + Shift + S",
    "hide-to-tray should have one predictable default key")

Check(HotkeyRegistry.SetSuffix("commandPalette", "F1"),
    "a retired F1 alias should no longer block another action from using that key")
Check(HotkeyRegistry.SetSuffix("maximize", "8"),
    "a retired number-row alias should no longer block another action from using that key")
HotkeyRegistry.ResetDefaults()
Check(HotkeyRegistry.SetSuffix("cheatsheetF1", "!F1"),
    "legacy custom F1 binding should still be configurable")
Check(HotkeyRegistry._active.Has("cheatsheetF1"),
    "an explicitly configured legacy binding should remain active")
Check(HotkeyRegistry.GetSettingsDefinitions().Length > 0,
    "custom legacy bindings should appear in hotkey settings")
HotkeyRegistry.ResetDefaults()

; Canonical modifier order and case folding.
Check(HotkeyRegistry.NormalizeSuffix("Shift+Ctrl+d") == "",
    "AHK-symbol syntax should be required, not written modifier names")
Check(HotkeyRegistry.NormalizeSuffix("+^D") == "^+d",
    "modifiers should be canonicalised to ^!+# order and keys folded to lower case")
Check(HotkeyRegistry.NormalizeSuffix("CapsLock") == "",
    "CapsLock alone must not be assignable")
Check(HotkeyRegistry.NormalizeSuffix("") == "",
    "an empty suffix must be rejected")

; Editing a binding re-registers the live hotkey and updates the display.
Check(HotkeyRegistry.SetSuffix("killProcess", "+k"),
    "rebinding a shortcut to a free combination should succeed")
Check(HotkeyRegistry.GetSuffix("killProcess") == "+k",
    "the new binding should be readable after re-registration")
Check(HotkeyRegistry.GetDisplayKey("killProcess") == "CapsLock + Shift + K",
    "the display should follow the new binding")

; A combination used by another shortcut is rejected and leaves the previous
; binding intact.
Check(!HotkeyRegistry.SetSuffix("killProcess", "t"),
    "rebinding to a combination another shortcut already uses should fail")
Check(HotkeyRegistry.GetSuffix("killProcess") == "+k",
    "a rejected rebind must not change the stored binding")

; The file/desktop delete shortcut deliberately shares Shift+D with the text
; editing shortcut because their availability never overlaps.
Check(HotkeyRegistry.SetSuffix("deleteNextWord", "+d"),
    "Shift+D may be shared by the file-delete and delete-next-word shortcuts")

; Persistence round-trip keeps custom values.
saved := HotkeyRegistry.Serialize()
Check(InStr(saved, "version=3|") == 1, "saved bindings must use migration version 3")
Check(InStr(saved, "killProcess=+k"), "serialized bindings should include the custom value")
Check(HotkeyRegistry.ResetDefaults(), "restoring defaults should succeed")
Check(HotkeyRegistry.GetSuffix("killProcess") == "k",
    "restoring defaults should return the original key")
Check(HotkeyRegistry.GetSuffix("fileDelete") == "+d",
    "restoring defaults should return the file-delete key")
restored := HotkeyRegistry.Deserialize(saved)
Check(restored["killProcess"] == "+k",
    "deserializing saved bindings should restore the custom value")

; Corrupt or conflicting persisted data falls back to a clean default set.
Check(HotkeyRegistry.Deserialize("killProcess=t").Count == 0,
    "a conflicting persisted payload should be rejected")
Check(HotkeyRegistry.Deserialize("unknownShortcut=x|killProcess=+k")["killProcess"] == "+k",
    "unknown ids should be ignored while known ids load")
Check(HotkeyRegistry.Deserialize("killProcess=CapsLock").Count == 0,
    "an unassignable persisted suffix should be rejected")
previousDefaults := HotkeyRegistry.Deserialize("pandoc=p|tempFolder=!q|cheatsheetF1=f1|maximize8=8")
for id in ["pandoc", "tempFolder", "cheatsheetF1", "maximize8"]
    Check(!previousDefaults.Has(id), "serialized legacy defaults should migrate to the simplified layer: " id)
previousCustom := HotkeyRegistry.Deserialize("pandoc=+F2|cheatsheetF1=!f1|maximize8=^8")
for id in ["pandoc", "cheatsheetF1", "maximize8"]
    Check(previousCustom.Has(id), "serialized custom legacy binding should survive migration: " id)

FileAppend("PASS: hotkey rebinding, conflict, persistence, and reset checks succeeded`n", "*")
ExitApp(0)
