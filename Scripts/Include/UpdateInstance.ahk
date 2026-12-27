#Requires AutoHotkey v1.1
#SingleInstance, force
#NoEnv
SetBatchLines, -1

;-------------------------------------------------------------------------------
; UpdateInstance.ahk - Standalone tool to manage MuMu instances
;   - lists all existing MuMu instances and starts/stops/clones/renames/deletes them
;   - applies default optimal bot settings to existing or cloned instances
;   - adds a new empty instance, applies the default settings for its Android version
;     and installs an apk from the apks folder
;   - selects outdated running instances and updates APKs (auto-booting stopped targets)
;-------------------------------------------------------------------------------

#Include %A_ScriptDir%\Config.ahk
#Include %A_ScriptDir%\Profiler.ahk
#Include %A_ScriptDir%\MumuHelper.ahk
#Include %A_ScriptDir%\Utils.ahk
#Include %A_ScriptDir%\UiTheme.ahk

global botConfig := new BotConfig()
botConfig.loadSettingsToConfig("ALL")

; Folder holding the apks to install: <repo>\apks
SplitPath, A_ScriptDir, , scriptsDir
SplitPath, scriptsDir, , repoDir
global apkFolder := repoDir . "\apks"
FileCreateDir, %apkFolder%

; Set while the apks folder holds no apk; only Add/Update/Select Outdated are disabled.
global apksMissing := false

; The game whose installed version is shown; cached per instance index as {version, tick}.
global gamePackage := "jp.pokemon.pokemontcgp"
global appVersions := {}
global versionCacheMs := 30000
global g_pendingRefresh := false
global g_statusHoldUntilTick := 0

if (getMuMuFolder() = "")
    ExitApp

BuildMainGui()
RefreshInstanceList()
return

;-------------------------------------------------------------------------------
; GUI
;-------------------------------------------------------------------------------

BuildMainGui() {
    global InstanceList, ToggleButton, RefreshButton, CloneButton, RenameButton, DeleteButton
        , AddButton, UpdateApkButton, SelectOutdatedButton, ApplySettingsButton, StatusText, hInstLV
    Gui, Main:New, , MuMu Instance Manager
    Gui, Main:Color, 0B0C0E, 15171B
    Gui, Main:Font, s9 Norm cWhite, Segoe UI
    Gui, Main:Add, ListView, vInstanceList +HwndhInstLV gOnListEvent w560 h310 NoSortHdr -E0x200 +Border Background15171B cE8E8E8, Index|Name|Android Version|Status|App Version
    Gui, Main:Add, Button, vToggleButton gOnToggleInstance Disabled xm y+8 w104 h26 BackgroundTrans, Start
    Gui, Main:Add, Button, vRefreshButton gOnRefresh x+10 w104 h26 BackgroundTrans, Refresh
    Gui, Main:Add, Button, vCloneButton gOnCloneInstance Disabled x+10 w104 h26 BackgroundTrans, Clone...
    Gui, Main:Add, Button, vRenameButton gOnRenameInstance Disabled x+10 w104 h26 BackgroundTrans, Rename
    Gui, Main:Add, Button, vDeleteButton gOnDeleteInstance Disabled x+10 w104 h26 BackgroundTrans, Delete
    Gui, Main:Add, Button, vAddButton gOnAddInstance xm y+6 w132 h26 BackgroundTrans, Add Instance
    Gui, Main:Add, Button, vUpdateApkButton gOnUpdateApk Disabled x+10 w132 h26 BackgroundTrans, Update APK
    Gui, Main:Add, Button, vSelectOutdatedButton gOnSelectOutdated x+10 w132 h26 BackgroundTrans, Select Outdated
    Gui, Main:Add, Button, vApplySettingsButton gOnApplySettings Disabled x+10 w134 h26 BackgroundTrans, Apply Bot Settings
    Gui, Main:Add, Progress, xm y+8 w560 h1 Background22262E c22262E Disabled, 100
    Gui, Main:Font, s8 Norm c95A1A8, Segoe UI
    Gui, Main:Add, Text, vStatusText xm y+6 w560 h18 Background0B0C0E, Loading instances...
    Gui, Main:Font, s9 Norm cWhite, Segoe UI
    Ui_ApplyDarkTheme("Main")
    Gui, Main:Show
    Ui_LockListViewHeader(hInstLV)
    SetTimer, OnRefresh, 5000
}

SetStatus(text) {
    GuiControl, Main:, StatusText, %text%
}

MainGuiClose:
MainGuiEscape:
    ExitApp
return

OnRefresh:
    RefreshInstanceList()
return

OnListEvent:
    if (A_GuiEvent = "I" || A_GuiEvent = "Normal")
        UpdateToggleButton()
return

OnToggleInstance:
    ToggleSelectedInstance()
return

OnCloneInstance:
    targets := GetSelectedInstances()
    if (targets.Length() != 1)
        return
    cloneSource := targets[1]
    Gui, Cln:New, +OwnerMain +ToolWindow, Clone Instance
    Gui, Cln:Color, 0B0C0E, 15171B
    Gui, Cln:Font, s9 Norm cD8DEE9, Segoe UI
    Gui, Cln:Add, Text, w280, % "Source: " . cloneSource.name . "  (index " . cloneSource.index . ", Android " . cloneSource.android . ")"
    if (cloneSource.status != "Stopped") {
        Gui, Cln:Font, s8 Norm cF5B942, Segoe UI
        Gui, Cln:Add, Text, w280 y+4, Note: source is running. Cloning works best while stopped.
        Gui, Cln:Font, s9 Norm cD8DEE9, Segoe UI
    }
    Gui, Cln:Add, Text, y+10, Number of clones (1-20):
    Gui, Cln:Font, s9 Norm cWhite, Segoe UI
    Gui, Cln:Add, Edit, vClnCount w80 Background15171B cWhite Number, 1
    Gui, Cln:Add, UpDown, Range1-20, 1
    Gui, Cln:Add, Checkbox, vClnApplySettings Checked y+10 w280 cD8DEE9, Apply Bot Settings to cloned instances
    Gui, Cln:Font, s9 Bold cWhite, Segoe UI
    Gui, Cln:Add, Button, gOnCloneConfirm Default xm y+14 w130 h28 BackgroundTrans, Clone
    Gui, Cln:Font, s9 Norm cWhite, Segoe UI
    Gui, Cln:Add, Button, gClnGuiClose x+20 w130 h28 BackgroundTrans, Cancel
    Gui, Main:+Disabled
    SetTimer, OnRefresh, Off
    Ui_ApplyDarkTheme("Cln")
    Gui, Cln:Show
return

ClnGuiClose:
ClnGuiEscape:
    Gui, Main:-Disabled
    Gui, Cln:Destroy
    Gui, Main:Show
    SetTimer, OnRefresh, 5000
return

OnCloneConfirm:
    Gui, Cln:Submit, NoHide
    cloneCount := ClnCount + 0
    applySettings := ClnApplySettings ? true : false
    Gui, Main:-Disabled
    Gui, Cln:Destroy
    Gui, Main:Show
    SetTimer, OnRefresh, 5000
    if (cloneCount < 1 || cloneCount > 20) {
        MsgBox, 48, Clone Instance, Please enter a number between 1 and 20.
        return
    }
    CloneInstances(cloneSource, cloneCount, applySettings)
return

OnRenameInstance:
    targets := GetSelectedInstances()
    if (targets.Length() != 1)
        return
    renameTarget := targets[1]
    Gui, Ren:New, +OwnerMain +ToolWindow, Rename Instance
    Gui, Ren:Color, 0B0C0E, 15171B
    Gui, Ren:Font, s9 Norm cD8DEE9, Segoe UI
    Gui, Ren:Add, Text, w260, % "Rename instance index " . renameTarget.index . ":"
    Gui, Ren:Font, s9 Norm cWhite, Segoe UI
    Gui, Ren:Add, Edit, vRenName w260 Background15171B cWhite, % renameTarget.name
    Gui, Ren:Font, s9 Bold cWhite, Segoe UI
    Gui, Ren:Add, Button, gOnRenameConfirm Default xm y+12 w120 h28 BackgroundTrans, Rename
    Gui, Ren:Font, s9 Norm cWhite, Segoe UI
    Gui, Ren:Add, Button, gRenGuiClose x+20 w120 h28 BackgroundTrans, Cancel
    Gui, Main:+Disabled
    SetTimer, OnRefresh, Off
    Ui_ApplyDarkTheme("Ren")
    Gui, Ren:Show
return

RenGuiClose:
RenGuiEscape:
    Gui, Main:-Disabled
    Gui, Ren:Destroy
    Gui, Main:Show
    SetTimer, OnRefresh, 5000
return

OnRenameConfirm:
    Gui, Ren:Submit, NoHide
    newName := Trim(RenName)
    Gui, Main:-Disabled
    Gui, Ren:Destroy
    Gui, Main:Show
    SetTimer, OnRefresh, 5000
    if (newName = "") {
        MsgBox, 48, Rename Instance, Please enter a name.
        return
    }
    if (newName = renameTarget.name)
        return
    for _, inst in GetInstances() {
        if (inst.name = newName && inst.index != renameTarget.index) {
            MsgBox, 48, Rename Instance, An instance named "%newName%" already exists.
            return
        }
    }
    SetStatus("Renaming """ . renameTarget.name . """ to """ . newName . """...")
    out := MuMuManagerCommand("rename -v " . MuMuQuoteArg(renameTarget.index) . " -n " . MuMuQuoteArg(newName), true)
    if (InStr(out, """errcode""") && !RegExMatch(out, """errcode""\s*:\s*0\b"))
        MsgBox, 48, Rename Instance, % "Rename failed:`n" . out
    g_statusHoldUntilTick := 0
    RefreshInstanceList()
return

OnDeleteInstance:
    DeleteSelectedInstances()
return

OnSelectOutdated:
    SelectOutdatedInstances()
return

OnApplySettings:
    ApplySettingsToSelectedInstances()
return

OnUpdateApk:
    updateTargets := GetSelectedInstances()
    apkList := GetApks()
    if (updateTargets.Length() = 0 || apkList.Length() = 0)
        return
    targetNames := ""
    stoppedCount := 0
    for _, target in updateTargets {
        targetNames .= (targetNames = "" ? "" : ", ") . target.name
        if (target.status != "Running")
            stoppedCount++
    }
    dlgText := "Update the APK on " . updateTargets.Length() . " instance(s) (data is kept):`n" . targetNames
    if (stoppedCount > 0)
        dlgText .= "`n`n" . stoppedCount . " stopped/starting instance(s) will be booted automatically first."
    Gui, Upd:New, +OwnerMain +ToolWindow, Update APK
    Gui, Upd:Color, 0B0C0E, 15171B
    Gui, Upd:Font, s9 Norm cD8DEE9, Segoe UI
    Gui, Upd:Add, Text, w280, % dlgText
    Gui, Upd:Font, s9 Norm cWhite, Segoe UI
    Gui, Upd:Add, DropDownList, vUpdApk Choose1 AltSubmit w280 Background15171B cWhite, % ApkDropDownItems(apkList)
    Gui, Upd:Font, s9 Bold cWhite, Segoe UI
    Gui, Upd:Add, Button, gOnUpdateConfirm Default xm y+12 w130 h28 BackgroundTrans, Update
    Gui, Upd:Font, s9 Norm cWhite, Segoe UI
    Gui, Upd:Add, Button, gUpdGuiClose x+20 w130 h28 BackgroundTrans, Cancel
    Gui, Main:+Disabled
    SetTimer, OnRefresh, Off
    Ui_ApplyDarkTheme("Upd")
    Gui, Upd:Show
return

UpdGuiClose:
UpdGuiEscape:
    Gui, Main:-Disabled
    Gui, Upd:Destroy
    Gui, Main:Show
    SetTimer, OnRefresh, 5000
return

OnUpdateConfirm:
    Gui, Upd:Submit, NoHide
    updateApkPath := apkList[UpdApk]
    Gui, Main:-Disabled
    Gui, Upd:Destroy
    Gui, Main:Show
    SetTimer, OnRefresh, 5000
    UpdateApks(updateTargets, updateApkPath)
return

OnAddInstance:
    apkList := GetApks()
    if (apkList.Length() = 0)
        return
    Gui, Add:New, +OwnerMain +ToolWindow, Add Instance
    Gui, Add:Color, 0B0C0E, 15171B
    Gui, Add:Font, s9 Norm cD0D0D0, Segoe UI
    Gui, Add:Add, Text, , Android version:
    Gui, Add:Font, s9 Norm cWhite, Segoe UI
    Gui, Add:Add, DropDownList, vAddBase Choose1 w260 Background15171B cWhite, Android 12|Android 15
    Gui, Add:Font, s9 Norm cD0D0D0, Segoe UI
    Gui, Add:Add, Text, , APK to install:
    Gui, Add:Font, s9 Norm cWhite, Segoe UI
    Gui, Add:Add, DropDownList, vAddApk Choose1 AltSubmit w260 Background15171B cWhite, % ApkDropDownItems(apkList)
    Gui, Add:Font, s9 Norm cD0D0D0, Segoe UI
    Gui, Add:Add, Text, , New instance name:
    Gui, Add:Font, s9 Norm cWhite, Segoe UI
    Gui, Add:Add, Edit, vAddName w260 Background15171B cWhite, % SuggestInstanceName(GetInstances())
    Gui, Add:Font, s9 Bold cWhite, Segoe UI
    Gui, Add, Button, gOnAddConfirm Default w120 h28 BackgroundTrans, Create
    Gui, Add:Font, s9 Norm cWhite, Segoe UI
    Gui, Add, Button, gAddGuiClose x+20 w120 h28 BackgroundTrans, Cancel
    Gui, Main:+Disabled
    SetTimer, OnRefresh, Off
    Ui_ApplyDarkTheme("Add")
    Gui, Add:Show
return

AddGuiClose:
AddGuiEscape:
    Gui, Main:-Disabled
    Gui, Add:Destroy
    Gui, Main:Show
    SetTimer, OnRefresh, 5000
return

OnAddConfirm:
    Gui, Add:Submit, NoHide
    newName := Trim(AddName)
    androidMajor := RegExReplace(AddBase, "\D")
    addApkPath := apkList[AddApk]
    Gui, Main:-Disabled
    Gui, Add:Destroy
    Gui, Main:Show
    SetTimer, OnRefresh, 5000
    if (newName = "") {
        MsgBox, 48, Add Instance, Please enter a name for the new instance.
        return
    }
    AddInstance(androidMajor, newName, addApkPath)
return

;-------------------------------------------------------------------------------
; MuMu operations
;-------------------------------------------------------------------------------

; Returns an array of {index, name, android, running, processStarted} objects, sorted by index.
GetInstances() {
    instances := []
    output := MuMuManagerCommand("info -v all", true)
    if (output = "")
        return instances

    pos := 1
    while (foundPos := RegExMatch(output, "s)""([^""]+)""\s*:\s*\{(.*?)\}", match, pos)) {
        body := match2
        instance := {}
        instance.index := match1
        instance.name := MuMuJsonStringValue(body, "name")
        instance.android := MuMuJsonStringValue(body, "android_version")
        instance.running := RegExMatch(body, """is_android_started""\s*:\s*true") ? true : false
        instance.processStarted := RegExMatch(body, """is_process_started""\s*:\s*true") ? true : false
        instances.Push(instance)
        pos := foundPos + StrLen(match)
    }

    ; Info is keyed alphabetically ("10" before "2"), so sort numerically.
    sorted := []
    for _, instance in instances {
        i := sorted.MaxIndex() ? sorted.MaxIndex() : 0
        while (i >= 1 && sorted[i].index + 0 > instance.index + 0)
            i--
        sorted.InsertAt(i + 1, instance)
    }
    return sorted
}

; Returns the installed game version of a running instance ("" if unknown). Cached
; for versionCacheMs so the periodic refresh doesn't query every instance each time.
GetAppVersion(index) {
    if (appVersions.HasKey(index) && A_TickCount - appVersions[index].tick < versionCacheMs)
        return appVersions[index].version
    output := MuMuManagerCommand("control -v " . MuMuQuoteArg(index) . " app info -i " . gamePackage, true)
    version := ""
    if (RegExMatch(output, "s)""" . gamePackage . """\s*:\s*\{[^}]*""version""\s*:\s*""([^""]*)""", match))
        version := match1
    appVersions[index] := {version: version, tick: A_TickCount}
    return version
}

; Fetches installed game versions for all running instances whose cache expired,
; using a single batched MuMuManager call (~1.5s for 11 VMs vs ~25s individually).
GetAppVersionsBatch(instances) {
    global appVersions, versionCacheMs, gamePackage
    now := A_TickCount
    needIndexes := []
    for _, inst in instances {
        if (!inst.running)
            continue
        if (appVersions.HasKey(inst.index) && now - appVersions[inst.index].tick < versionCacheMs)
            continue
        needIndexes.Push(inst.index)
    }
    if (needIndexes.Length() = 0)
        return
    if (needIndexes.Length() = 1) {
        GetAppVersion(needIndexes[1])
        return
    }
    csv := ""
    for _, idx in needIndexes
        csv .= (csv = "" ? "" : ",") . idx
    output := MuMuManagerCommand("control -v " . MuMuQuoteArg(csv) . " app info -i " . gamePackage, true)
    if (output = "")
        return
    ; Split top-level "<idx>": { blocks (2-space indent in MuMuManager JSON output).
    starts := []
    pos := 1
    while (p := RegExMatch(output, "m)^ {0,2}""(\d+)""\s*:\s*\{", m, pos)) {
        starts.Push({idx: m1, pos: p})
        pos := p + StrLen(m)
    }
    parsedAny := false
    for i, entry in starts {
        endPos := (i < starts.Length()) ? starts[i + 1].pos : (StrLen(output) + 1)
        slice := SubStr(output, entry.pos, endPos - entry.pos)
        version := ""
        if (RegExMatch(slice, "s)""" . gamePackage . """\s*:\s*\{[^}]*""version""\s*:\s*""([^""]*)""", vm))
            version := vm1
        appVersions[entry.idx] := {version: version, tick: now}
        parsedAny := true
    }
    if (!parsedAny) {
        for _, idx in needIndexes
            GetAppVersion(idx)
    }
}

RefreshInstanceList() {
    global hInstLV, g_pendingRefresh, g_statusHoldUntilTick
    static refreshing := false
    if (refreshing) {
        g_pendingRefresh := true
        return
    }
    refreshing := true
    SetTimer, OnRefresh, Off
    try {
        CheckApkFolder()
        instances := GetInstances()
        GetAppVersionsBatch(instances)
        Gui, Main:Default
        selected := {}
        for _, target in GetSelectedInstances()
            selected[target.index] := true
        GuiControl, Main:-Redraw, InstanceList
        LV_Delete()
        for _, instance in instances {
            status := instance.running ? "Running" : (instance.processStarted ? "Starting" : "Stopped")
            version := (instance.running && appVersions.HasKey(instance.index)) ? appVersions[instance.index].version : ""
            LV_Add(selected.HasKey(instance.index) ? "Select" : "", instance.index, instance.name, instance.android, status, version)
        }
        Ui_FitListViewCols(hInstLV, [52, 0, 114, 78, 96], 2)
        GuiControl, Main:+Redraw, InstanceList
        if (A_TickCount >= g_statusHoldUntilTick) {
            sbMsg := instances.Length() . " instance(s)"
            if (apksMissing)
                sbMsg .= "  |  No APKs in apks\ (Add/Update disabled)"
            SetStatus(sbMsg)
        }
        UpdateToggleButton()
    } finally {
        refreshing := false
        if (g_pendingRefresh) {
            g_pendingRefresh := false
            RefreshInstanceList()
        } else {
            SetTimer, OnRefresh, 5000
        }
    }
}

; Returns the selected list rows as an array of {index, name, android, status, version} objects.
GetSelectedInstances() {
    Gui, Main:Default
    targets := []
    row := 0
    while (row := LV_GetNext(row)) {
        LV_GetText(index, row, 1)
        LV_GetText(name, row, 2)
        LV_GetText(android, row, 3)
        LV_GetText(status, row, 4)
        LV_GetText(version, row, 5)
        targets.Push({index: index, name: name, android: android, status: status, version: version})
    }
    return targets
}

; Enables/disables action buttons based on selection and APK availability.
; Empty apks\ only disables APK-dependent actions (Add Instance, Update APK, Select Outdated).
UpdateToggleButton() {
    global apksMissing
    Gui, Main:Default
    targets := GetSelectedInstances()
    stopped := 0
    for _, target in targets {
        if (target.status = "Stopped")
            stopped++
    }

    if (targets.Length() = 0 || (stopped > 0 && stopped < targets.Length()))
        GuiControl, Main:Disable, ToggleButton
    else
        GuiControl, Main:Enable, ToggleButton
    GuiControl, Main:, ToggleButton, % (stopped > 0 ? "Start" : "Stop")

    singleAction := (targets.Length() = 1) ? "Enable" : "Disable"
    GuiControl, Main:%singleAction%, CloneButton
    GuiControl, Main:%singleAction%, RenameButton

    anyAction := (targets.Length() > 0) ? "Enable" : "Disable"
    GuiControl, Main:%anyAction%, DeleteButton
    GuiControl, Main:%anyAction%, ApplySettingsButton

    apkOnly := apksMissing ? "Disable" : "Enable"
    GuiControl, Main:%apkOnly%, AddButton
    GuiControl, Main:%apkOnly%, SelectOutdatedButton

    if (!apksMissing && targets.Length() > 0)
        GuiControl, Main:Enable, UpdateApkButton
    else
        GuiControl, Main:Disable, UpdateApkButton
}

ToggleSelectedInstance() {
    targets := GetSelectedInstances()
    for _, target in targets {
        if (target.status = "Stopped") {
            SetStatus("Starting """ . target.name . """...")
            MuMuManagerCommand("control launch -v " . MuMuQuoteArg(target.index))
        } else {
            SetStatus("Stopping """ . target.name . """...")
            MuMuManagerCommand("control shutdown -v " . MuMuQuoteArg(target.index))
        }
    }
    g_statusHoldUntilTick := 0
    RefreshInstanceList()
}

; Suggests the lowest unused positive integer as a name.
SuggestInstanceName(instances) {
    used := {}
    for _, instance in instances
        used["" . instance.name] := true
    n := 1
    while (used.HasKey("" . n))
        n++
    return "" . n
}

; Default settings for new instances, taken from the reference instances for each
; Android version. Per-instance values (name, imei) and the host specific network
; bridge adapter are intentionally left out.
GetDefaultSettings(androidMajor) {
    a12 := {}
    a12["apk_asscciation"] := "true"
    a12["app_keptlive"] := "false"
    a12["dynamic_adjust_frame_rate"] := "false"
    a12["dynamic_low_frame_rate_limit"] := "30"
    a12["force_discrete_graphics"] := "true"
    a12["gpu_mode"] := "middle"
    a12["gpu_model.custom"] := "Adreno (TM) 640"
    a12["joystick_auto_connect"] := "false"
    a12["max_frame_rate"] := "30"
    a12["mini_disk"] := "false"
    a12["mouse_style"] := "true"
    a12["net_bridge_dns1"] := ""
    a12["net_bridge_dns2"] := ""
    a12["net_bridge_gateway"] := ""
    a12["net_bridge_ip_addr"] := ""
    a12["net_bridge_ip_mode"] := "dhcp"
    a12["net_bridge_open"] := "false"
    a12["net_bridge_subnet_mask"] := ""
    a12["performance_cpu.custom"] := "2"
    a12["performance_mem.custom"] := "2.000000"
    a12["performance_mode"] := "custom"
    a12["phone_brand"] := "Samsung"
    a12["phone_miit"] := "SM-F731B"
    a12["phone_model"] := "Galaxy Z Flip5"
    a12["phone_number"] := ""
    a12["quit_confirm"] := "false"
    a12["renderer_mode"] := "vk"
    a12["renderer_strategy"] := "auto"
    a12["resolution_dpi.custom"] := "220.000000"
    a12["resolution_height.custom"] := "960.000000"
    a12["resolution_mode"] := "custom"
    a12["resolution_width.custom"] := "540.000000"
    a12["root_permission"] := "false"
    a12["screen_brightness"] := "50"
    a12["show_frame_rate"] := "false"
    a12["system_disk_readonly"] := "true"
    a12["system_volume_close"] := "true"
    a12["vertical_sync"] := "false"
    a12["window_auto_rotate"] := "false"
    a12["window_save_rect"] := "true"
    a12["window_size_fixed"] := "false"
    a15 := {}
    a15["apk_asscciation"] := "true"
    a15["app_keptlive"] := "false"
    a15["dynamic_adjust_frame_rate"] := "false"
    a15["dynamic_low_frame_rate_limit"] := "15"
    a15["force_discrete_graphics"] := "true"
    a15["gpu_mode"] := "middle"
    a15["gpu_model.custom"] := "Adreno (TM) 640"
    a15["joystick_auto_connect"] := "false"
    a15["max_frame_rate"] := "30"
    a15["mini_disk"] := "false"
    a15["mouse_style"] := "true"
    a15["net_bridge_dns1"] := ""
    a15["net_bridge_dns2"] := ""
    a15["net_bridge_gateway"] := ""
    a15["net_bridge_ip_addr"] := ""
    a15["net_bridge_ip_mode"] := "dhcp"
    a15["net_bridge_open"] := "false"
    a15["net_bridge_subnet_mask"] := ""
    a15["performance_cpu.custom"] := "2"
    a15["performance_mem.custom"] := "2.000000"
    a15["performance_mode"] := "custom"
    a15["phone_brand"] := "Samsung"
    a15["phone_miit"] := "SM-G9980"
    a15["phone_model"] := "Galaxy S21 Ultra 5G"
    a15["phone_number"] := ""
    a15["quit_confirm"] := "false"
    a15["renderer_mode"] := "vk"
    a15["renderer_strategy"] := "auto"
    a15["resolution_dpi.custom"] := "220.000000"
    a15["resolution_height.custom"] := "960.000000"
    a15["resolution_mode"] := "custom"
    a15["resolution_width.custom"] := "540.000000"
    a15["root_permission"] := "false"
    a15["screen_brightness"] := "50"
    a15["show_frame_rate"] := "false"
    a15["system_disk_readonly"] := "true"
    a15["system_volume_close"] := "true"
    a15["vertical_sync"] := "false"
    a15["window_auto_rotate"] := "false"
    a15["window_save_rect"] := "true"
    a15["window_size_fixed"] := "false"
    return (androidMajor = "15") ? a15 : a12
}

; Returns the full paths of all apks in the apks folder, newest first.
GetApks() {
    apks := []
    Loop, Files, %apkFolder%\*.apk
    {
        ; Insert sorted by modification time, newest first.
        position := apks.Length() + 1
        for index, existing in apks {
            FileGetTime, existingTime, %existing%, M
            if (A_LoopFileTimeModified > existingTime) {
                position := index
                break
            }
        }
        apks.InsertAt(position, A_LoopFileFullPath)
    }
    return apks
}

; Drop down list entries (apk file names) for the given apk paths.
ApkDropDownItems(apks) {
    items := ""
    for _, apkPath in apks {
        SplitPath, apkPath, apkName
        items .= (items = "" ? "" : "|") . apkName
    }
    return items
}

; The mod menu apk needs the overlay permission.
IsModMenuApk(apkPath) {
    SplitPath, apkPath, apkName
    return InStr(apkName, "MODMENU") ? true : false
}

; Updates apksMissing flag without disabling the whole manager window.
; APK-dependent buttons are toggled by UpdateToggleButton().
CheckApkFolder() {
    global apksMissing
    apksMissing := (GetApks().Length() = 0)
}

; Extracts a dotted version string (e.g. "1.8.1") from an APK filename or path.
ExtractApkVersion(pathOrName) {
    SplitPath, pathOrName, fileName
    if (RegExMatch(fileName, "(\d+\.\d+\.\d+(?:\.\d+)?)", m))
        return m1
    if (RegExMatch(fileName, "(\d+\.\d+)", m))
        return m1
    return ""
}

; Compares two dot-separated numeric version strings. Returns -1, 0, or 1.
CompareSemVer(v1, v2) {
    p1 := StrSplit(Trim(v1), ".")
    p2 := StrSplit(Trim(v2), ".")
    maxLen := Max(p1.Length(), p2.Length())
    Loop, %maxLen% {
        a := (A_Index <= p1.Length() && p1[A_Index] != "") ? (p1[A_Index] + 0) : 0
        b := (A_Index <= p2.Length() && p2[A_Index] != "") ? (p2[A_Index] + 0) : 0
        if (a < b)
            return -1
        if (a > b)
            return 1
    }
    return 0
}

; Writes GetDefaultSettings(androidMajor) to a temp UTF-8 (no BOM) file and applies it.
ApplyDefaultSettingsToIndex(index, androidMajor) {
    settings := GetDefaultSettings(androidMajor)
    settingsJson := ""
    for key, value in settings
        settingsJson .= (settingsJson = "" ? "" : ",`n") . "  """ . key . """: """ . value . """"
    settingsJson := "{`n" . settingsJson . "`n}`n"
    settingsFile := A_Temp . "\ptcgpb_instance_settings_" . index . ".json"
    FileDelete, %settingsFile%
    FileOpen(settingsFile, "w", "UTF-8-RAW").Write(settingsJson)
    applied := MuMuManagerCommand("setting -v " . MuMuQuoteArg(index) . " --path " . MuMuQuoteArg(settingsFile))
    FileDelete, %settingsFile%
    return applied
}

DeleteSelectedInstances() {
    targets := GetSelectedInstances()
    if (targets.Length() = 0)
        return
    nonStopped := ""
    nameList := ""
    for _, target in targets {
        nameList .= (nameList = "" ? "" : "`n") . "- " . target.name . " (index " . target.index . ")"
        if (target.status != "Stopped")
            nonStopped .= (nonStopped = "" ? "" : ", ") . target.name
    }
    if (nonStopped != "") {
        MsgBox, 48, Delete Instance, % "Please stop these instance(s) before deleting:`n" . nonStopped
        return
    }
    MsgBox, 308, Delete Instance, % "Permanently delete " . targets.Length() . " instance(s)? This cannot be undone.`n`n" . nameList
    IfMsgBox, No
        return
    SetTimer, OnRefresh, Off
    failed := ""
    for _, target in targets {
        SetStatus("Deleting """ . target.name . """...")
        out := MuMuManagerCommand("delete -v " . MuMuQuoteArg(target.index), true)
        if (InStr(out, """errcode""") && !RegExMatch(out, """errcode""\s*:\s*0\b"))
            failed .= (failed = "" ? "" : "`n") . target.name . ": " . Trim(out, " `r`n")
    }
    SetTimer, OnRefresh, 5000
    RefreshInstanceList()
    if (failed != "")
        MsgBox, 48, Delete Instance, % "Some instances could not be deleted:`n`n" . failed
}

CloneInstances(source, cloneCount, applySettings := true) {
    SetTimer, OnRefresh, Off
    beforeInstances := GetInstances()
    beforeIndexes := {}
    for _, inst in beforeInstances
        beforeIndexes[inst.index] := true

    SetStatus("Cloning """ . source.name . """ (" . cloneCount . " copy/copies)...")
    out := MuMuManagerCommand("clone -v " . MuMuQuoteArg(source.index) . " -n " . cloneCount, true)

    afterInstances := GetInstances()
    newIndexes := []
    for _, inst in afterInstances {
        if (!beforeIndexes.HasKey(inst.index))
            newIndexes.Push(inst.index)
    }

    if (newIndexes.Length() = 0) {
        SetTimer, OnRefresh, 5000
        RefreshInstanceList()
        MsgBox, 48, Clone Instance, % "Cloning failed:`n" . out
        return
    }

    androidMajor := InStr(source.android, "15") ? "15" : "12"
    curInstances := afterInstances
    createdNames := ""
    settingsFailed := 0
    for _, newIdx in newIndexes {
        newName := SuggestInstanceName(curInstances)
        SetStatus("Configuring clone index " . newIdx . " as """ . newName . """...")
        MuMuManagerCommand("rename -v " . MuMuQuoteArg(newIdx) . " -n " . MuMuQuoteArg(newName))
        if (applySettings) {
            if (!ApplyDefaultSettingsToIndex(newIdx, androidMajor))
                settingsFailed++
        }
        curInstances.Push({index: newIdx, name: newName, android: source.android, running: false, processStarted: false})
        createdNames .= (createdNames = "" ? "" : ", ") . newName
    }

    SetTimer, OnRefresh, 5000
    RefreshInstanceList()
    msg := "Created " . newIndexes.Length() . " clone(s) from """ . source.name . """: " . createdNames
    if (applySettings)
        msg .= (settingsFailed > 0) ? ("`nApplied Bot Settings (" . settingsFailed . " reported an error).") : "`nApplied optimal Bot Settings."
    MsgBox, % (settingsFailed > 0 ? 48 : 64), Clone Instance, % msg
}

ApplySettingsToSelectedInstances() {
    targets := GetSelectedInstances()
    if (targets.Length() = 0)
        return
    MsgBox, 36, Apply Bot Settings, % "Apply optimal bot settings (540x960, 220 DPI, Vulkan, auto renderer, 30 FPS) to " . targets.Length() . " selected instance(s)?"
    IfMsgBox, No
        return
    SetTimer, OnRefresh, Off
    okCount := 0
    failCount := 0
    runningCount := 0
    for _, target in targets {
        androidMajor := InStr(target.android, "15") ? "15" : "12"
        SetStatus("Applying bot settings to """ . target.name . """...")
        if (ApplyDefaultSettingsToIndex(target.index, androidMajor))
            okCount++
        else
            failCount++
        if (target.status != "Stopped")
            runningCount++
    }
    SetTimer, OnRefresh, 5000
    RefreshInstanceList()
    msg := "Applied bot settings to " . okCount . "/" . targets.Length() . " instance(s)."
    if (failCount > 0)
        msg .= "`n" . failCount . " instance(s) reported an error."
    if (runningCount > 0)
        msg .= "`n" . runningCount . " running instance(s) need a restart for changes to take effect."
    MsgBox, % (failCount > 0 ? 48 : 64), Apply Bot Settings, % msg
}

SelectOutdatedInstances() {
    apkList := GetApks()
    targetVer := (apkList.Length() > 0) ? ExtractApkVersion(apkList[1]) : ""
    Gui, Main:Default
    rowCount := LV_GetCount()
    if (targetVer = "") {
        Loop, %rowCount% {
            LV_GetText(ver, A_Index, 5)
            if (ver != "" && (targetVer = "" || CompareSemVer(ver, targetVer) > 0))
                targetVer := ver
        }
    }
    if (targetVer = "") {
        SetStatus("Could not determine target APK version (no semver in filename or running instances)")
        return
    }
    LV_Modify(0, "-Select")
    selectedCount := 0
    stoppedCount := 0
    isTargetSemver := RegExMatch(targetVer, "^\d+\.\d+") ? true : false
    Loop, %rowCount% {
        LV_GetText(status, A_Index, 4)
        LV_GetText(ver, A_Index, 5)
        if (status != "Running") {
            stoppedCount++
            continue
        }
        if (ver = "")
            continue
        isOutdated := (isTargetSemver && RegExMatch(ver, "^\d+\.\d+")) ? (CompareSemVer(ver, targetVer) < 0) : (ver != targetVer)
        if (isOutdated) {
            LV_Modify(A_Index, "Select")
            selectedCount++
        }
    }
    UpdateToggleButton()
    g_statusHoldUntilTick := A_TickCount + 8000
    SetStatus("Selected " . selectedCount . " outdated running instance(s) (target v" . targetVer . "); " . stoppedCount . " stopped")
}

; Waits until Android has booted in the instance. Returns true when it is up.
WaitForAndroid(index, timeoutSeconds := 180) {
    deadline := A_TickCount + timeoutSeconds * 1000
    while (A_TickCount < deadline) {
        output := MuMuManagerCommand("info -v " . MuMuQuoteArg(index), true)
        if (RegExMatch(output, """is_android_started""\s*:\s*true"))
            return true
        Sleep, 2000
    }
    return false
}

; Runs an adb command in the instance through MuMuManager and returns its output.
MuMuAdb(index, cmd) {
    return MuMuManagerCommand("adb -v " . MuMuQuoteArg(index) . " -c " . MuMuQuoteArg(cmd), true)
}

; Waits until Android reports boot completed and the instance has been up for at least
; minSeconds. Returns true when that is the case, false on timeout.
WaitForInstanceUptime(index, minSeconds, timeoutSeconds := 120) {
    deadline := A_TickCount + timeoutSeconds * 1000
    while (A_TickCount < deadline) {
        MuMuAdb(index, "connect")
        booted := Trim(MuMuAdb(index, "shell getprop sys.boot_completed"), "`r`n ")
        uptime := RegExMatch(MuMuAdb(index, "shell cat /proc/uptime"), "^\s*(\d+)", match) ? match1 + 0 : 0
        if (booted = "1" && uptime >= minSeconds)
            return true
        Sleep, 2000
    }
    return false
}

; Allows the app to draw over other apps. Returns "" on success, otherwise an error message.
; Right after the first install of an app the system does not keep the setting yet if
; it is applied early in the boot, so with settleSeconds > 0 the call waits that long,
; then until the instance has been up for a while, and only counts the permission as
; applied once it still reads back as allowed a few seconds later.
GrantOverlayPermission(index, package, settleSeconds := 0) {
    if (settleSeconds > 0) {
        Sleep, % settleSeconds * 1000
        WaitForInstanceUptime(index, 25)
    }

    MuMuAdb(index, "connect")
    attempts := settleSeconds > 0 ? 6 : 1
    output := ""
    Loop, %attempts% {
        MuMuAdb(index, "shell cmd appops set " . package . " SYSTEM_ALERT_WINDOW allow")
        output := MuMuAdb(index, "shell cmd appops get " . package . " SYSTEM_ALERT_WINDOW")
        if (InStr(output, "SYSTEM_ALERT_WINDOW: allow")) {
            if (settleSeconds <= 0)
                return ""
            ; Still applied after a short pause? Then it is really kept.
            Sleep, 4000
            output := MuMuAdb(index, "shell cmd appops get " . package . " SYSTEM_ALERT_WINDOW")
            if (InStr(output, "SYSTEM_ALERT_WINDOW: allow"))
                return ""
        }
        if (A_Index < attempts)
            Sleep, 3000
    }
    return "Could not enable the overlay permission for " . package . ":`n" . output
}

; Kernel boot id of a running instance. It changes with every reboot, so it proves a
; restart really happened. Returns "" if it can't be read.
GetBootId(index) {
    MuMuAdb(index, "connect")
    output := MuMuAdb(index, "shell cat /proc/sys/kernel/random/boot_id")
    return RegExMatch(output, "[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}", bootId) ? bootId : ""
}

; Stops the instance and launches it again. Returns true once Android has booted.
HardRestartInstance(index) {
    MuMuManagerCommand("control -v " . MuMuQuoteArg(index) . " shutdown")
    deadline := A_TickCount + 60000
    while (A_TickCount < deadline) {
        output := MuMuManagerCommand("info -v " . MuMuQuoteArg(index), true)
        if (!RegExMatch(output, """is_process_started""\s*:\s*true"))
            break
        Sleep, 2000
    }
    MuMuManagerCommand("control -v " . MuMuQuoteArg(index) . " launch")
    return WaitForAndroid(index)
}

; Restarts the instances with the given indexes (comma separated) so the freshly
; installed apk is used, and waits until each one has really rebooted. An instance that
; ignores the restart is stopped and launched again.
; Returns "" on success, otherwise an error message.
RestartInstances(indexes) {
    pending := {}
    Loop, Parse, indexes, `,
        pending[A_LoopField] := GetBootId(A_LoopField)

    output := MuMuManagerCommand("control -v " . MuMuQuoteArg(indexes) . " restart", true)
    if (!(RegExMatch(output, """errcode""\s*:\s*(-?\d+)", match) && match1 = 0))
        return "Restarting failed:`n" . output

    deadline := A_TickCount + 90000
    while (A_TickCount < deadline && pending.Count() > 0) {
        Sleep, 3000
        done := []
        for index, oldId in pending {
            newId := GetBootId(index)
            ; Without a readable boot id before the restart we can't verify it.
            if (oldId = "" || (newId != "" && newId != oldId))
                done.Push(index)
        }
        for _, index in done
            pending.Delete(index)
    }

    failed := ""
    for index, _ in pending {
        SetStatus("Instance " . index . " ignored the restart, stopping and launching it again...")
        if (!HardRestartInstance(index))
            failed .= (failed = "" ? "" : ", ") . index
    }
    return failed = "" ? "" : "Instance " . failed . " could not be restarted."
}

; Installs the apk in a running instance and restarts it. Android installs over an
; existing app as an update, so app data is kept. When grantOverlay is set, the
; app's overlay permission is enabled after the restart.
; Returns "" on success, otherwise an error message.
InstallApkOnRunning(index, apkPath, grantOverlay := false, overlaySettleSeconds := 0) {
    SetStatus("Installing " . apkPath . "...")
    output := MuMuManagerCommand("control -v " . MuMuQuoteArg(index) . " app install --apk " . MuMuQuoteArg(apkPath), true)
    if (!RegExMatch(output, """package""\s*:\s*""([^""]+)""", match))
        return "Installing the apk failed:`n" . output
    package := match1

    SetStatus("Restarting instance " . index . "...")
    restartError := RestartInstances(index)
    if (restartError != "")
        return restartError

    ; The overlay permission is applied after the restart: when it is set right after
    ; the first install of the app it is gone again after the restart.
    if (grantOverlay) {
        SetStatus("Enabling overlay permission...")
        return GrantOverlayPermission(index, package, overlaySettleSeconds)
    }
    return ""
}

; Launches the instance, waits for Android to boot and installs the apk.
; Returns "" on success, otherwise an error message.
InstallApk(index, apkPath, grantOverlay := false, overlaySettleSeconds := 0) {
    SetStatus("Launching instance " . index . "...")
    MuMuManagerCommand("control -v " . MuMuQuoteArg(index) . " launch")
    if (!WaitForAndroid(index))
        return "Instance " . index . " did not finish booting in time."
    return InstallApkOnRunning(index, apkPath, grantOverlay, overlaySettleSeconds)
}

; Launches the game once in a running instance to test the installation. The boot
; screen counts as reached once the game stayed in the foreground for bootSeconds
; (so it got past its splash screens and did not crash). If the game sends the user
; to the "Display over other apps" settings page the overlay permission is applied
; again and the game is started once more (up to 2 times).
; Returns "" on success, otherwise an error message.
LaunchGameOnce(index, timeoutSeconds := 90, bootSeconds := 15) {
    global gamePackage

    MuMuAdb(index, "connect")
    retries := 0
    startGame := true
    deadline := A_TickCount + timeoutSeconds * 1000
    focusedSince := 0
    while (A_TickCount < deadline) {
        if (startGame) {
            MuMuAdb(index, "shell am start -n " . gamePackage . "/com.unity3d.player.UnityPlayerActivity")
            startGame := false
            focusedSince := 0
        }
        Sleep, 2000
        focus := MuMuAdb(index, "shell dumpsys window | grep mCurrentFocus")
        if (InStr(focus, "OverlaySettingsActivity")) {
            if (retries >= 2)
                return "The game keeps asking for the overlay permission."
            retries++
            SetStatus("Overlay permission was not kept, applying it again...")
            MuMuAdb(index, "shell am force-stop " . gamePackage)
            MuMuAdb(index, "shell input keyevent 3")
            if (GrantOverlayPermission(index, gamePackage, 1) != "")
                return "Could not enable the overlay permission for " . gamePackage . "."
            startGame := true
            deadline := A_TickCount + timeoutSeconds * 1000
        } else if (InStr(focus, gamePackage)) {
            if (!focusedSince)
                focusedSince := A_TickCount
            else if (A_TickCount - focusedSince >= bootSeconds * 1000)
                return ""
        } else
            focusedSince := 0
    }
    return "The game did not reach its boot screen in time."
}

; Path of MuMuManager.exe, or "" if MuMu was not found.
MuMuManagerPath() {
    mumuFolder := getMuMuFolder()
    for _, subFolder in ["\shell", "\nx_main"] {
        managerPath := mumuFolder . subFolder . "\MuMuManager.exe"
        if (FileExist(managerPath))
            return managerPath
    }
    return ""
}

; Updates the apk on several running instances. The installs run simultaneously;
; the overlay permission (Mod Menu) is granted afterwards.
UpdateApks(targets, apkPath) {
    if (!FileExist(apkPath)) {
        MsgBox, 48, Update APK, The apk %apkPath% no longer exists.
        return
    }
    managerPath := MuMuManagerPath()
    if (managerPath = "") {
        MsgBox, 48, Update APK, MuMuManager.exe was not found.
        return
    }

    SetTimer, OnRefresh, Off
    results := {}
    bootedTargets := []
    stoppedTargets := []
    staggerMs := Max(3, botConfig.get("instanceLaunchDelay") + 0) * 1000
    for _, target in targets {
        if (target.status != "Running")
            stoppedTargets.Push(target)
    }
    for i, target in stoppedTargets {
        SetStatus("Booting """ . target.name . """ before APK update...")
        MuMuManagerCommand("control -v " . MuMuQuoteArg(target.index) . " launch")
        bootedTargets.Push(target)
        if (i < stoppedTargets.Length())
            Sleep, %staggerMs%
    }
    for _, target in bootedTargets {
        SetStatus("Waiting for """ . target.name . """ to finish booting...")
        if (!WaitForAndroid(target.index, 180))
            results[target.index] := "boot timed out"
    }

    jobs := []
    for _, target in targets {
        if (results.HasKey(target.index))
            continue
        ; Make sure the instance is booted before launching parallel install.
        if (!WaitForAndroid(target.index, 1)) {
            results[target.index] := "not running"
            continue
        }
        outFile := A_Temp . "\ptcgpb_install_" . target.index . ".txt"
        FileDelete, %outFile%
        command := ComSpec . " /c """"" . managerPath . """ control -v " . target.index . " app install --apk """ . apkPath . """ > """ . outFile . """ 2>&1"""
        Run, %command%, , Hide, pid
        jobs.Push({target: target, pid: pid, outFile: outFile})
    }

    SetStatus("Installing on " . jobs.Length() . " instance(s)...")
    deadline := A_TickCount + 600000
    Loop {
        pending := 0
        for _, job in jobs {
            Process, Exist, % job.pid
            if (ErrorLevel)
                pending++
        }
        if (pending = 0 || A_TickCount > deadline)
            break
        Sleep, 500
    }

    restartIndexes := ""
    for _, job in jobs {
        target := job.target
        FileRead, output, % job.outFile
        FileDelete, % job.outFile
        if (!RegExMatch(output, """package""\s*:\s*""([^""]+)""", match)) {
            results[target.index] := "install failed: " . Trim(output, " `r`n")
            continue
        }
        appVersions.Delete(target.index)
        results[target.index] := "updated"
        restartIndexes .= (restartIndexes = "" ? "" : ",") . target.index
        if (IsModMenuApk(apkPath)) {
            if (!IsObject(overlayTargets))
                overlayTargets := []
            overlayTargets.Push({index: target.index, name: target.name, pkg: match1})
        }
    }

    ; Restart all updated instances so they run the new apk.
    if (restartIndexes != "") {
        SetStatus("Restarting updated instances...")
        restartError := RestartInstances(restartIndexes)
        for _, target in targets {
            if (results[target.index] = "updated")
                results[target.index] := restartError = "" ? "updated and restarted" : "updated, but " . restartError
        }
    }

    ; Apply ModMenu overlay permission AFTER restart (Android drops it on reboot after first install).
    if (IsObject(overlayTargets)) {
        for _, ov in overlayTargets {
            SetStatus("Enabling overlay permission on """ . ov.name . """...")
            overlayError := GrantOverlayPermission(ov.index, ov.pkg)
            if (overlayError != "")
                results[ov.index] .= ", " . overlayError
        }
    }

    SetTimer, OnRefresh, 5000
    RefreshInstanceList()
    SplitPath, apkPath, apkName
    summary := ""
    failed := false
    for _, target in targets {
        result := results.HasKey(target.index) ? results[target.index] : "no result"
        if (result != "updated and restarted")
            failed := true
        summary .= target.name . ": " . result . "`n"
    }
    MsgBox, % failed ? 48 : 64, Update APK, % apkName . "`n`n" . summary
}

; Creates an empty instance with the given Android version (12 or 15), applies
; the default settings to it and installs the given apk.
AddInstance(androidMajor, newName, apkPath) {
    if (!FileExist(apkPath)) {
        MsgBox, 48, Add Instance, The apk %apkPath% no longer exists.
        return
    }

    for _, instance in GetInstances() {
        if (instance.name = newName) {
            MsgBox, 48, Add Instance, An instance named "%newName%" already exists.
            return
        }
    }

    settings := GetDefaultSettings(androidMajor)
    settingsJson := ""
    for key, value in settings
        settingsJson .= (settingsJson = "" ? "" : ",`n") . "  """ . key . """: """ . value . """"
    settingsJson := "{`n" . settingsJson . "`n}`n"

    SetStatus("Creating Android " . androidMajor . " instance...")
    ; Output is {"<new index>": {"errcode": 0, "errmsg": ""}}
    createOutput := MuMuManagerCommand("create -n 1 -ver " . MuMuQuoteArg(androidMajor), true)
    if (!RegExMatch(createOutput, "s)""(\d+)""\s*:\s*\{[^}]*""errcode""\s*:\s*0\b", match)) {
        RefreshInstanceList()
        MsgBox, 48, Add Instance, Creating the instance failed:`n%createOutput%
        return
    }
    newIndex := match1

    ; Settings are applied from a UTF-8 (no BOM) json file; the name is set by rename.
    settingsFile := A_Temp . "\ptcgpb_instance_settings.json"
    FileDelete, %settingsFile%
    FileOpen(settingsFile, "w", "UTF-8-RAW").Write(settingsJson)
    SetStatus("Applying settings to instance " . newIndex . "...")
    applied := MuMuManagerCommand("setting -v " . MuMuQuoteArg(newIndex) . " --path " . MuMuQuoteArg(settingsFile))
    FileDelete, %settingsFile%
    MuMuManagerCommand("rename -v " . MuMuQuoteArg(newIndex) . " -n " . MuMuQuoteArg(newName))

    ; The overlay permission can't be applied right after the install: wait a bit first.
    installError := InstallApk(newIndex, apkPath, IsModMenuApk(apkPath), 5)

    ; Launch the game once to test the installation and wait for its boot screen.
    launchError := ""
    if (installError = "") {
        SetStatus("Launching the game once to test it...")
        launchError := LaunchGameOnce(newIndex)
    }
    RefreshInstanceList()

    SplitPath, apkPath, apkName
    message := "Created Android " . androidMajor . " instance """ . newName . """."
    if (!applied)
        message .= "`nApplying the settings reported an error."
    if (installError != "")
        ShowAddResult(48, message . "`n" . installError)
    else if (launchError != "")
        ShowAddResult(48, message . "`nInstalled " . apkName . (IsModMenuApk(apkPath) ? ", enabled the overlay permission" : "") . ", but testing the app failed:`n" . launchError)
    else
        ShowAddResult(applied ? 64 : 48, message . "`nInstalled " . apkName . (IsModMenuApk(apkPath) ? ", enabled the overlay permission" : "") . ", restarted the instance and launched the game once: the app was tested and reached the boot screen.")
}

; Tells the user how adding an instance went.
ShowAddResult(options, message) {
    MsgBox, % options, Add Instance, % message
}
