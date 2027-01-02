#Requires AutoHotkey v1.1
#SingleInstance, Force
SetBatchLines, -1
SetWorkingDir, %A_ScriptDir%

#Include %A_ScriptDir%\..\Scripts\Include\Gdip_All.ahk
#Include %A_ScriptDir%\..\Scripts\Include\UiTheme.ahk

;===============================================================================
; MainSoloBattles.ahk - Standalone Solo Battle & BattleTry runner for Main
; Reads owned cards and exact copy counts directly from live game RAM via
; main-battle-helper (optional /owned <path> fallback if RAM has no card stock).
;===============================================================================

global g_BaseDir := A_ScriptDir
global g_AdbExe := ""
global g_MuMuMgr := ""
global g_HelperBin := g_BaseDir . "\bin\main-battle-helper"
global g_PlannerExe := g_BaseDir . "\bin\main-battle-planner.exe"
global g_RapidOcrExe := ""
global g_RapidOcrDir := ""
global g_DataDir := g_BaseDir . "\data"
global g_SkelDir := g_BaseDir . "\skeletons"
global g_RunsDir := g_BaseDir . "\runs"
global g_OwnedJson := ""
global g_PrefsPath := "/data/data/jp.pokemon.pokemontcgp/files/UserPreferences/v1/SoloBattleResumeUserPrefs"
global g_Pkg := "jp.pokemon.pokemontcgp"
global g_pToken := Gdip_Startup()

global g_TargetInstance := "Main"
global g_TargetSerial := ""
global g_ClientLocale := "en_US"
global g_InstanceNames := []
global g_InstanceSerials := {}
global g_HelperVerified := {}
global g_UiDiffLabels := {}
global g_BattleAllTitles := {}
global g_Running := false
global g_Paused := false
global g_StopRequested := false
global g_StopAfterRun := false
global g_PlanRuns := []
global g_PlanFingerprint := ""
global g_RunMode := "plan"
global g_EnableSpeed3x := true
global g_AutoClaimGifts := true
global g_AutoClaimGiftEvery := 100
global g_FarmWinsSinceGift := 0
global g_FarmInfinite := true
global g_FarmConfig := ""
global g_FarmWins := 0, g_FarmTargetWins := 50, g_FarmStartTick := 0, g_FarmTotalSec := 0
global g_FarmAvgSec := 0, g_FarmRph := 0
global g_FarmEventHist := ""
global g_FarmRowColors := {}
global g_FarmCachedTapY := 0
global g_mbHudDeckLabel := ""
global g_LastPushedHex := ""
global g_mbToolbarHwnd := 0, g_mbToolbarOwner := 0
global g_HudBtnPauseHwnd := 0, g_HudBtnStopHwnd := 0, g_HudBtnSpeedHwnd := 0, g_HudBtnGuiHwnd := 0
global g_mbOverlayHwnd := 0, g_mbOverlayOwner := 0
global g_mbOverlayDotHwnd := 0, g_mbOverlayLine1Hwnd := 0, g_mbOverlayLine2Hwnd := 0
global g_mbOverlayRight1Hwnd := 0, g_mbOverlayRight2Hwnd := 0
global g_mbMetricsHwnd := 0, g_mbMetricsOwner := 0, g_mbMetricsCanvasHwnd := 0
global g_mbMetricsData := ""
global g_mbOverlayVisible := false, g_mbOverlayLastDot := "", g_mbOverlayLastL1 := "", g_mbOverlayLastL2 := ""
global g_mbOverlayLastR1 := "", g_mbOverlayLastR2 := ""
global g_HudUptimeStartTick := 0, g_HudUptimePausedMs := 0, g_HudUptimePauseStart := 0, g_HudUptimeFinalSec := -1, g_HudHistBaseSec := 0
global g_mbOverlayLastX := -99999, g_mbOverlayLastY := -99999, g_mbOverlayLastW := 0

global uiInstDDL, uiModeDDL, uiChkInfinite, uiFarmTargetLbl, uiFarmTargetEdit
global uiChkStepUp, uiChkRandom, uiChkOwned, uiChkSpeed3x, uiDelayEdit
global uiChkAutoClaimGifts, uiAutoClaimEveryEdit, uiAutoClaimUnitLbl, g_mbAutoClaimHwnd, g_mbAutoClaimFrame
global uiStatus, uiLV, uiBtnRefresh, uiBtnStart, uiBtnPause, uiBtnStop, uiBtnCapture, uiBtnClose
global uiStateBadge, uiSubHeader, uiHintText, uiSkelSummary
global g_mbMainHwnd, g_mbInstDDLHwnd, g_mbModeDDLHwnd, g_mbFarmTargetHwnd, g_mbFarmTargetFrame
global g_mbDelayHwnd, g_mbLVHwnd, g_mbChipsHwnd
global g_mbHdrSummary, g_mbHdrRuns
global g_LastOwnedCnt := 0, g_LastTotalRuns := 0, g_LastUncoveredCnt := 0, g_HasPlan := false

LoadToolPrefs()

; Parse optional /instance <name>, /owned <path>, /mode <plan|farm>, /farm, /target <N>, /speed3x, /speed1x
Loop, % A_Args.Length() {
    arg := A_Args[A_Index]
    if (arg = "/instance" && A_Index < A_Args.Length())
        g_TargetInstance := A_Args[A_Index + 1]
    else if (arg = "/owned" && A_Index < A_Args.Length())
        g_OwnedJson := A_Args[A_Index + 1]
    else if (arg = "/mode" && A_Index < A_Args.Length()) {
        mVal := A_Args[A_Index + 1]
        StringLower, mVal, mVal
        if (mVal = "farm")
            g_RunMode := "farm"
    } else if (arg = "/farm") {
        g_RunMode := "farm"
    } else if (arg = "/speed3x") {
        g_EnableSpeed3x := true
    } else if (arg = "/speed1x") {
        g_EnableSpeed3x := false
    } else if (arg = "/target" && A_Index < A_Args.Length()) {
        tVal := Trim(A_Args[A_Index + 1])
        if (RegExMatch(tVal, "^\d+$")) {
            tNum := tVal + 0
            if (tNum <= 0) {
                g_FarmInfinite := true
            } else {
                g_FarmInfinite := false
                g_FarmTargetWins := tNum
            }
        }
    }
}

DetectToolPaths()
Menu, Tray, NoStandard
Menu, Tray, Add, Show GUI, OnHudShowGui
Menu, Tray, Default, Show GUI
Menu, Tray, Add
Menu, Tray, Add, Exit, MainBForceExit
Menu, Tray, Tip, Main Solo Battles
BuildGui()
return

LoadToolPrefs() {
    global g_DataDir, g_EnableSpeed3x, g_AutoClaimGifts, g_AutoClaimGiftEvery
    iniPath := g_DataDir . "\settings.ini"
    if (FileExist(iniPath)) {
        IniRead, sp, %iniPath%, Options, speed3x, 1
        g_EnableSpeed3x := (Trim(sp) != "0")
        IniRead, ac, %iniPath%, Options, autoClaimGifts, 1
        g_AutoClaimGifts := (Trim(ac) != "0")
        IniRead, ace, %iniPath%, Options, autoClaimGiftEvery, 100
        g_AutoClaimGiftEvery := (RegExMatch(Trim(ace), "^\d+$") && (ace + 0) >= 1) ? (ace + 0) : 100
    } else {
        g_EnableSpeed3x := true
        g_AutoClaimGifts := true
        g_AutoClaimGiftEvery := 100
    }
}

SaveToolPrefs() {
    global g_DataDir, g_EnableSpeed3x, g_AutoClaimGifts, g_AutoClaimGiftEvery
    FileCreateDir, %g_DataDir%
    iniPath := g_DataDir . "\settings.ini"
    val := g_EnableSpeed3x ? "1" : "0"
    IniWrite, %val%, %iniPath%, Options, speed3x
    acVal := g_AutoClaimGifts ? "1" : "0"
    IniWrite, %acVal%, %iniPath%, Options, autoClaimGifts
    aceVal := (g_AutoClaimGiftEvery + 0 >= 1) ? (g_AutoClaimGiftEvery + 0) : 100
    IniWrite, %aceVal%, %iniPath%, Options, autoClaimGiftEvery
}

SanitizeFilename(s) {
    out := RegExReplace(Trim(s), "[^A-Za-z0-9_.\-]", "_")
    return (out != "") ? out : "instance"
}

GetSelectedCategories() {
    global uiChkStepUp, uiChkRandom
    cats := ""
    if (uiChkStepUp)
        cats .= (cats = "" ? "" : ",") . "stepup"
    if (uiChkRandom)
        cats .= (cats = "" ? "" : ",") . "random"
    return cats
}

CurrentPlanFingerprint() {
    global g_RunMode, g_TargetInstance, uiChkOwned
    return g_RunMode . "|" . g_TargetInstance . "|" . GetSelectedCategories() . "|" . (uiChkOwned ? "1" : "0")
}

InvalidatePlan(reason := "") {
    global g_PlanRuns, g_PlanFingerprint, g_HasPlan, g_LastTotalRuns, g_LastUncoveredCnt, g_LastOwnedCnt
    global g_FarmConfig, g_FarmRowColors, g_RunMode, g_FarmAvgSec, g_FarmRph, g_FarmEventHist
    g_PlanRuns := []
    g_PlanFingerprint := ""
    g_HasPlan := false
    g_LastTotalRuns := 0
    g_LastUncoveredCnt := 0
    g_LastOwnedCnt := 0
    g_FarmConfig := ""
    g_FarmAvgSec := 0
    g_FarmRph := 0
    g_FarmEventHist := ""
    g_FarmRowColors := {}
    Gui, MainB:Default
    LV_Delete()
    if (g_RunMode = "farm")
        UpdateFarmSummaryChips("", 0, GetFarmTargetWins(), 0, 0)
    else
        UpdateSummaryChips(0, 0, 0, false)
    GuiControl, MainB:+c9AA0A6, uiHintText
    defReason := (g_RunMode = "farm")
        ? "Click ""Refresh Target"" to load active Expert Random promo drop and best skeleton."
        : "Click ""Refresh & Plan"" to read live RAM status and build a minimal run plan."
    GuiControl, MainB:, uiHintText, % (reason != "") ? reason : defReason
}

DetectToolPaths() {
    global g_BaseDir, g_AdbExe, g_MuMuMgr, g_RapidOcrExe, g_RapidOcrDir
    mumuRoots := []
    seenRoots := {}
    addRoot := Func("AddCandidateRoot").Bind(mumuRoots, seenRoots)

    iniPath := g_BaseDir . "\..\Settings.ini"
    if (FileExist(iniPath)) {
        IniRead, cfgRoot, %iniPath%, General, folderPath, %A_Space%
        addRoot.Call(cfgRoot)
        IniRead, cfgRoot2, %iniPath%, UserSettings, MuMuFolder, %A_Space%
        addRoot.Call(cfgRoot2)
    }

    for _, baseDef in ["C:\Program Files\Netease\MuMuPlayer", "C:\Program Files\Netease\MuMuPlayerGlobal-12.0", "D:\Program Files\Netease\MuMuPlayer", "D:\Program Files\Netease\MuMuPlayerGlobal-12.0"] {
        addRoot.Call(baseDef)
    }

    ; Scan install_config.json / subfolders of each candidate root
    extra := []
    for _, root in mumuRoots {
        cfgJson := root . "\install_config.json"
        if (FileExist(cfgJson)) {
            FileRead, rawCfg, *P65001 %cfgJson%
            if (RegExMatch(rawCfg, """install_dir""\s*:\s*""([^""]+)""", mDir)) {
                instDir := StrReplace(mDir1, "\\", "\")
                extra.Push(instDir)
            }
        }
        Loop, Files, %root%\MuMu*, D
            extra.Push(A_LoopFileFullPath)
    }
    for _, eRoot in extra
        addRoot.Call(eRoot)

    ; Prefer a single matching root containing both MuMuManager.exe and adb.exe
    mgrRels := ["\nx_main\MuMuManager.exe", "\shell\MuMuManager.exe"]
    adbRels := ["\nx_device\15.0\shell\adb.exe", "\nx_device\12.0\shell\adb.exe", "\nx_main\adb.exe", "\shell\adb.exe"]
    for _, root in mumuRoots {
        foundMgr := ""
        foundAdb := ""
        for _, rel in mgrRels {
            if (FileExist(root . rel)) {
                foundMgr := root . rel
                break
            }
        }
        for _, rel in adbRels {
            if (FileExist(root . rel)) {
                foundAdb := root . rel
                break
            }
        }
        if (foundMgr != "" && foundAdb != "") {
            g_MuMuMgr := foundMgr
            g_AdbExe := foundAdb
            break
        }
    }
    if (g_MuMuMgr = "" || g_AdbExe = "") {
        for _, root in mumuRoots {
            if (g_MuMuMgr = "") {
                for _, rel in mgrRels {
                    if (FileExist(root . rel)) {
                        g_MuMuMgr := root . rel
                        break
                    }
                }
            }
            if (g_AdbExe = "") {
                for _, rel in adbRels {
                    if (FileExist(root . rel)) {
                        g_AdbExe := root . rel
                        break
                    }
                }
            }
        }
    }
    if (g_AdbExe = "")
        g_AdbExe := "adb.exe"

    for _, ocrBase in [g_BaseDir . "\..\rapidocr", g_BaseDir . "\rapidocr"] {
        if (FileExist(ocrBase)) {
            Loop, Files, %ocrBase%\*RapidOCR*.exe, R
            {
                g_RapidOcrExe := A_LoopFileFullPath
                g_RapidOcrDir := A_LoopFileDir
                break
            }
        }
        if (g_RapidOcrExe != "")
            break
    }
}

AddCandidateRoot(mumuRoots, seenRoots, rawPath) {
    p := RTrim(Trim(rawPath, " `t"""), "\")
    if (p = "" || !FileExist(p))
        return
    StringLower, k, p
    if (seenRoots.HasKey(k))
        return
    seenRoots[k] := 1
    mumuRoots.Push(p)
}

NormalizeLocaleKey(raw) {
    s := Trim(raw)
    StringLower, s, s
    if (s = "")
        return ""
    if (RegExMatch(s, "^(en|english)"))
        return "en_US"
    if (RegExMatch(s, "^(it|italian)"))
        return "it_IT"
    if (RegExMatch(s, "^(de|german|deutsch)"))
        return "de_DE"
    if (RegExMatch(s, "^(fr|french|francais)"))
        return "fr_FR"
    if (RegExMatch(s, "^(es|spanish|espanol)"))
        return "es_ES"
    if (RegExMatch(s, "^(pt|portug)"))
        return "pt_BR"
    if (RegExMatch(s, "^(ja|jp|japan)"))
        return "ja_JP"
    if (RegExMatch(s, "^(ko|kr|korea)"))
        return "ko_KR"
    if (RegExMatch(s, "^(zh|cn|tw|chin)"))
        return "zh_TW"
    return ""
}

DetectClientLocale(serial := "") {
    global g_BaseDir
    iniPath := g_BaseDir . "\..\Settings.ini"
    if (FileExist(iniPath)) {
        for _, key in ["clientLanguage", "ocrLanguage", "BotLanguage"] {
            IniRead, val, %iniPath%, General, %key%, %A_Space%
            loc := NormalizeLocaleKey(val)
            if (loc != "")
                return loc
        }
    }
    if (serial != "") {
        r := AdbShell(serial, "getprop persist.sys.locale; getprop ro.product.locale")
        Loop, Parse, % r.stdout, `n, `r
        {
            loc := NormalizeLocaleKey(A_LoopField)
            if (loc != "")
                return loc
        }
    }
    return "en_US"
}

GetRapidOcrModelArgs(localeKey) {
    if (RegExMatch(localeKey, "^ja"))
        return {tag: "ja", rec: "rec_japan_PP-OCRv3_infer.onnx", keys: "dict_japan.txt"}
    if (RegExMatch(localeKey, "^ko"))
        return {tag: "ko", rec: "rec_korean_PP-OCRv3_infer.onnx", keys: "dict_korean.txt"}
    if (RegExMatch(localeKey, "^zh"))
        return {tag: "zh", rec: "rec_chinese_cht_PP-OCRv3_infer.onnx", keys: "dict_chinese_cht.txt"}
    return ""
}

LoadMuMuInstances() {
    global g_MuMuMgr, g_InstanceNames, g_InstanceSerials
    g_InstanceNames := []
    g_InstanceSerials := {}
    if (g_MuMuMgr != "" && FileExist(g_MuMuMgr)) {
        mgrEsc := StrReplace(g_MuMuMgr, "'", "''")
        ps := "[Console]::OutputEncoding=[System.Text.Encoding]::UTF8; "
            . "$j = & '" . mgrEsc . "' info -v all | ConvertFrom-Json; "
            . "$items = @(); "
            . "if ($j.PSObject.Properties['name'] -and $j.name) { $items += $j } "
            . "else { foreach ($p in $j.PSObject.Properties) { if ($p.Value -and $p.Value.name) { $items += $p.Value } } }; "
            . "$items = $items | Sort-Object "
            . "{ if ($_.is_android_started -or $_.is_process_started) { 0 } else { 1 } }, "
            . "{ if ([string]$_.name -match '^\d+$') { 1 } else { 0 } }, "
            . "{ if ([string]$_.name -match '^\d+$') { [int]$_.name } else { 0 } }, "
            . "{ [string]$_.name }; "
            . "foreach ($v in $items) { "
            . "$ip = if ($v.adb_host_ip) { [string]$v.adb_host_ip } else { '' }; "
            . "$pt = if ($v.adb_port) { [int]$v.adb_port } else { 0 }; "
            . "$s = if ($ip -and $pt -gt 0) { $ip + ':' + $pt } else { '' }; "
            . "Write-Output ($v.name + '|' + $s) }"
        cmd := "powershell -NoProfile -ExecutionPolicy Bypass -Command """ . ps . """"
        res := ExecCapture(cmd)
        Loop, Parse, % res.stdout, `n, `r
        {
            line := Trim(A_LoopField)
            if (line = "")
                continue
            parts := StrSplit(line, "|")
            nm := Trim(parts[1])
            ser := (parts.Length() >= 2) ? Trim(parts[2]) : ""
            if (ser = ":" || !RegExMatch(ser, "^[^:]+:\d+$"))
                ser := ""
            if (nm != "" && !g_InstanceSerials.HasKey(nm)) {
                g_InstanceNames.Push(nm)
                g_InstanceSerials[nm] := ser
            }
        }
    }
    if (g_InstanceNames.Length() = 0) {
        g_InstanceNames := ["Main", "9"]
        g_InstanceSerials["Main"] := ""
        g_InstanceSerials["9"] := ""
    }
}

BuildGui() {
    global g_TargetInstance, g_RunMode, g_FarmTargetWins, g_FarmInfinite, g_EnableSpeed3x, g_InstanceNames
    global g_AutoClaimGifts, g_AutoClaimGiftEvery
    global uiInstDDL, uiModeDDL, uiChkInfinite, uiFarmTargetLbl, uiFarmTargetEdit
    global uiChkStepUp, uiChkRandom, uiChkOwned, uiChkSpeed3x, uiDelayEdit
    global uiChkAutoClaimGifts, uiAutoClaimEveryEdit, uiAutoClaimUnitLbl, g_mbAutoClaimHwnd, g_mbAutoClaimFrame
    global uiStatus, uiLV, uiBtnRefresh, uiBtnStart, uiBtnPause, uiBtnStop, uiBtnCapture, uiBtnClose
    global uiStateBadge, uiSubHeader, uiHintText, uiSkelSummary
    global g_mbMainHwnd, g_mbInstDDLHwnd, g_mbModeDDLHwnd, g_mbFarmTargetHwnd, g_mbFarmTargetFrame
    global g_mbDelayHwnd, g_mbLVHwnd, g_mbChipsHwnd
    global g_mbHdrSummary, g_mbHdrRuns

    dpiScale := A_ScreenDPI / 96.0
    Gui, MainB:Destroy
    Gui, MainB:New, +MinimizeBox -MaximizeBox +LastFound +Hwndg_mbMainHwnd, Main Solo Battles
    Gui, MainB:Color, 0B0C0E, 15171B
    Gui, MainB:Font, s9 Norm cWhite, Segoe UI

    ; === Left Column (x16, w268): Target, Mode & Target, Safety, Actions, Skeletons ===
    Ui_AddSectionHeader("MainB", 16, 14, 268, "TARGET INSTANCE", "7AA2F7")
    Gui, MainB:Font, s8 Norm c9AA0A6, Segoe UI
    Gui, MainB:Add, Text, x16 y32 w268 +0x80 c9AA0A6, MuMu Instance
    Gui, MainB:Font, s9 Norm cWhite, Segoe UI
    LoadMuMuInstances()
    ddlList := ""
    selIdx := 1
    for idx, nm in g_InstanceNames {
        ddlList .= (ddlList = "" ? "" : "|") . nm
        if (nm = g_TargetInstance)
            selIdx := idx
    }
    g_TargetInstance := g_InstanceNames[selIdx]
    Gui, MainB:Add, DropDownList, x16 y49 w268 +0x200000 +Hwndg_mbInstDDLHwnd gOnInstChanged Background15171B cWhite vuiInstDDL Choose%selIdx%, %ddlList%

    Ui_AddSectionHeader("MainB", 16, 86, 268, "MODE && TARGET", "7AA2F7")
    modeIdx := (g_RunMode = "farm") ? 2 : 1
    Gui, MainB:Font, s9 Norm cWhite, Segoe UI
    Gui, MainB:Add, DropDownList, x16 y104 w268 +0x200000 +Hwndg_mbModeDDLHwnd gOnModeChanged Background15171B cWhite vuiModeDDL Choose%modeIdx%, BattleTry Plan (Step-Up & Random)|Farm Expert Random (Promo Drop)
    Gui, MainB:Font, s9 Norm cE8E8E8, Segoe UI
    ; Plan-mode controls (shown in Plan mode)
    Gui, MainB:Add, Checkbox, x16 y138 w130 h20 Checked gOnFilterChanged vuiChkStepUp, Step-Up Battles
    Gui, MainB:Add, Checkbox, x152 y138 w132 h20 Checked gOnFilterChanged vuiChkRandom, Random Battles
    ; Farm-mode controls (shown in Farm mode)
    chkInf := g_FarmInfinite ? "Checked" : ""
    Gui, MainB:Add, Checkbox, x16 y138 w122 h20 %chkInf% gOnInfiniteChanged vuiChkInfinite, Infinite wins
    Gui, MainB:Add, Text, x144 y140 w70 Right +0x80 c9AA0A6 vuiFarmTargetLbl, Target
    disTgt := g_FarmInfinite ? "Disabled" : ""
    Gui, MainB:Add, Edit, x222 y136 w62 h22 +Multi -VScroll -WantReturn -Wrap -E0x200 Number Center %disTgt% +Hwndg_mbFarmTargetHwnd Background15171B cWhite vuiFarmTargetEdit, %g_FarmTargetWins%
    g_mbFarmTargetFrame := Ui_AddInputFrame("MainB", 222, 136, 62, 22)
    Ui_PadEdit(g_mbFarmTargetHwnd, 4, 3)

    Ui_AddSectionHeader("MainB", 16, 178, 268, "SAFETY && TIMING", "4ADE80")
    Gui, MainB:Font, s9 Norm cE8E8E8, Segoe UI
    Gui, MainB:Add, Checkbox, x16 y196 w268 h20 Checked gOnFilterChanged vuiChkOwned, Only cards owned by Main
    chk3x := g_EnableSpeed3x ? "Checked" : ""
    Gui, MainB:Add, Checkbox, x16 y218 w268 h20 %chk3x% gOnSpeed3xChanged vuiChkSpeed3x, Enable 3x speed (Ctrl+3)
    chkAc := g_AutoClaimGifts ? "Checked" : ""
    Gui, MainB:Add, Checkbox, x16 y242 w158 h20 %chkAc% gOnAutoClaimGiftsChanged vuiChkAutoClaimGifts, Auto-claim Gifts every
    disAc := g_AutoClaimGifts ? "" : "Disabled"
    Gui, MainB:Add, Edit, x176 y240 w44 h22 +Multi -VScroll -WantReturn -Wrap -E0x200 Number Center %disAc% +Hwndg_mbAutoClaimHwnd gOnAutoClaimEveryChanged Background15171B cWhite vuiAutoClaimEveryEdit, %g_AutoClaimGiftEvery%
    g_mbAutoClaimFrame := Ui_AddInputFrame("MainB", 176, 240, 44, 22)
    Ui_PadEdit(g_mbAutoClaimHwnd, 4, 3)
    Gui, MainB:Add, Text, x226 y244 w58 +0x80 c9AA0A6 vuiAutoClaimUnitLbl, wins
    Gui, MainB:Add, Text, x16 y274 w196 +0x80 cE8E8E8, Delay between runs (s)
    initDelay := (g_RunMode = "farm") ? "1" : "5"
    Gui, MainB:Add, Edit, x222 y270 w62 h22 +Multi -VScroll -WantReturn -Wrap -E0x200 Number Center +Hwndg_mbDelayHwnd Background15171B cWhite vuiDelayEdit, %initDelay%
    Ui_AddInputFrame("MainB", 222, 270, 62, 22)
    Ui_PadEdit(g_mbDelayHwnd, 4, 3)

    Ui_AddSectionHeader("MainB", 16, 306, 268, "ACTIONS", "7AA2F7")
    Gui, MainB:Font, s9 Bold cWhite, Segoe UI
    Gui, MainB:Add, Button, x16 y328 w268 h28 Default gOnRefreshPlan vuiBtnRefresh BackgroundTrans, Refresh && Plan
    Gui, MainB:Add, Button, x16 y362 w268 h28 gOnStart vuiBtnStart BackgroundTrans, Start
    Gui, MainB:Add, Button, x16 y396 w130 h26 Disabled gOnPause vuiBtnPause BackgroundTrans, Pause
    Gui, MainB:Add, Button, x154 y396 w130 h26 Disabled gOnStop vuiBtnStop BackgroundTrans, Stop

    Ui_AddSectionHeader("MainB", 16, 440, 268, "SKELETONS", "E5C07B")
    Gui, MainB:Font, s8 Norm c9AA0A6, Segoe UI
    Gui, MainB:Add, Text, x16 y458 w268 +0x80 c9AA0A6 vuiSkelSummary, Checking skeletons...
    Gui, MainB:Font, s9 Norm cWhite, Segoe UI
    Gui, MainB:Add, Button, x16 y478 w268 h26 gOnCaptureSkeleton vuiBtnCapture BackgroundTrans, Capture Skeleton

    ; === Vertical Divider ===
    Gui, MainB:Add, Progress, x298 y16 w1 h518 Background22262E c22262E, 100

    ; === Right Column (x312, w652): Header, Summary Chips, Session/Plan ListView ===
    Gui, MainB:Font, s12 Bold cWhite, Segoe UI
    Gui, MainB:Add, Text, x312 y14 w470 +0x4080, Main Solo Battles
    Gui, MainB:Font, s8 Bold c6CC644, Segoe UI
    Gui, MainB:Add, Text, x792 y18 w172 Right +0x80 vuiStateBadge, READY
    Gui, MainB:Font, s8 Norm cB8C4D0, Segoe UI
    Gui, MainB:Add, Text, x312 y38 w652 +0x80 vuiSubHeader, BattleTry planner and instant-clear runner

    g_mbHdrSummary := Ui_AddSectionHeader("MainB", 312, 60, 652, "PLAN SUMMARY", "E5C07B")
    g_mbChipsHwnd := Ui_CreateDynamicChipCloud("MainB", 312, 78, 652, 44, "0B0C0E", 8)

    g_mbHdrRuns := Ui_AddSectionHeader("MainB", 312, 128, 652, "PLANNED RUNS", "7AA2F7")
    Gui, MainB:Font, s8 Norm c9AA0A6, Segoe UI
    Gui, MainB:Add, Text, x312 y145 w652 +0x80 c9AA0A6 vuiHintText, Click "Refresh & Plan" to read live RAM status and build a minimal run plan.

    Gui, MainB:Font, s9 Norm cE8E8E8, Segoe UI
    Gui, MainB:Add, ListView, x312 y164 w652 h368 -Multi +AltSubmit -LV0x10 +0x8 +NoSortHdr -E0x200 +Border Background15171B cE8E8E8 +Hwndg_mbLVHwnd vuiLV, #|Cat|Diff|Battle|Skeleton|Tasks Covered

    ; === Bottom Action Bar ===
    Gui, MainB:Add, Progress, x16 y544 w948 h1 Background22262E c22262E, 100
    Gui, MainB:Font, s9 Norm c9AA0A6, Segoe UI
    Gui, MainB:Add, Text, x16 y559 w844 +0x80 c9AA0A6 vuiStatus, Ready.
    Gui, MainB:Font, s9 Norm cWhite, Segoe UI
    Gui, MainB:Add, Button, x878 y554 w86 h28 gMainBGuiClose vuiBtnClose BackgroundTrans, Close

    ; Apply PTCGPB dark theme & semantic button accents
    Ui_ApplyDarkTheme("MainB")
    instVis := Min(Max(g_InstanceNames.Length(), 1), 10)
    if (g_mbInstDDLHwnd) {
        SendMessage, 0x0153, -1, % Round(18 * dpiScale), , ahk_id %g_mbInstDDLHwnd%
        SendMessage, 0x0153, 0, % Round(20 * dpiScale), , ahk_id %g_mbInstDDLHwnd%
        SendMessage, 0x1701, %instVis%, 0, , ahk_id %g_mbInstDDLHwnd%
        SendMessage, 0x0160, % Round(268 * dpiScale), 0, , ahk_id %g_mbInstDDLHwnd%
    }
    if (g_mbModeDDLHwnd) {
        SendMessage, 0x0153, -1, % Round(18 * dpiScale), , ahk_id %g_mbModeDDLHwnd%
        SendMessage, 0x0153, 0, % Round(20 * dpiScale), , ahk_id %g_mbModeDDLHwnd%
        SendMessage, 0x1701, 2, 0, , ahk_id %g_mbModeDDLHwnd%
        SendMessage, 0x0160, % Round(268 * dpiScale), 0, , ahk_id %g_mbModeDDLHwnd%
    }
    Ui_SetButtonAccent("MainB", "uiBtnRefresh", 0x20509B, 0x2A63BC, 0x193E7A, 0x4680D9, 0x669BEB)
    Ui_SetButtonAccent("MainB", "uiBtnStart",   0x134E3A, 0x18644B, 0x0F3D2D, 0x248263, 0x34D399)
    Ui_SetButtonAccent("MainB", "uiBtnStop",    0x531F22, 0x6E2A2A, 0x3D1619, 0x8F383D, 0xC45858)

    Gui, MainB:Show, w980 h594

    Ui_FitListViewCols(g_mbLVHwnd, [44, 54, 62, 140, 142, 0], 6)
    Ui_LockListViewHeader(g_mbLVHwnd)

    RefreshSkeletonSummary()
    SyncModeUiState()
    if (g_RunMode = "farm") {
        GuiControl, MainB:, uiHintText, Click "Refresh Target" to load active Expert Random promo drop and best skeleton.
        UpdateFarmSummaryChips("", 0, GetFarmTargetWins(), 0, 0)
    } else {
        UpdateSummaryChips(0, 0, 0, false)
    }
}

GetAutoClaimGiftEvery() {
    global uiAutoClaimEveryEdit, g_AutoClaimGiftEvery
    val := Trim(uiAutoClaimEveryEdit)
    if (val = "" || !RegExMatch(val, "^\d+$") || (val + 0) <= 0)
        return (g_AutoClaimGiftEvery + 0 >= 1) ? (g_AutoClaimGiftEvery + 0) : 100
    g_AutoClaimGiftEvery := val + 0
    return g_AutoClaimGiftEvery
}

GetFarmTargetWins() {
    global uiFarmTargetEdit, g_FarmTargetWins, g_FarmInfinite
    if (g_FarmInfinite)
        return 0
    val := Trim(uiFarmTargetEdit)
    if (val = "" || !RegExMatch(val, "^\d+$") || (val + 0) <= 0)
        return Max(1, g_FarmTargetWins)
    g_FarmTargetWins := val + 0
    return g_FarmTargetWins
}

; Official PTCGP 5-card Promo Pack duplicate Shinedust EV model:
;   1x 4-Diamond ex @ 12.66% x 720 dust = 91.152
;   1x 3-Diamond    @ 15.82% x 240 dust = 37.968
;   3x 1-Diamond    @ 23.84% (71.52%) x 20 dust = 14.304
; Total EV = 143.424 Shinedust / promo pack
CalcPromoDustEV(dropPct := 100) {
    return 143.424 * (dropPct / 100.0)
}

CalcPromoDustForecast(wins, rph, dropPct, targetWins := 0) {
    evPerPack := 143.424
    evPerWin := CalcPromoDustEV(dropPct)
    earned := Round(wins * evPerWin)
    perHour := Round(rph * evPerWin)
    return {evPerPack: evPerPack
        , evPerWin: evPerWin
        , earned: earned
        , perHour: perHour
        , proj1h: perHour
        , proj4h: perHour * 4
        , proj8h: perHour * 8
        , targetTotal: (targetWins > 0) ? Round(targetWins * evPerWin) : 0
        , expEx: Round(wins * (dropPct / 100.0) * 0.1266, 1)}
}

FormatDustCompact(n) {
    val := Round(n + 0)
    if (val >= 1000000)
        return RTrim(RTrim(Format("{:.2f}", val / 1000000.0), "0"), ".") . "M"
    if (val >= 10000)
        return RTrim(RTrim(Format("{:.1f}", val / 1000.0), "0"), ".") . "k"
    return FormatIntComma(val)
}

FormatDurationCompact(sec) {
    s := Round(sec + 0)
    if (s < 0)
        s := 0
    if (s < 60)
        return s . "s"
    if (s < 3600) {
        m := s // 60
        rem := Mod(s, 60)
        return (rem > 0) ? (m . "m " . rem . "s") : (m . "m")
    }
    h := s // 3600
    m := Mod(s // 60, 60)
    return h . "h " . m . "m"
}

MB_GetFarmEventKey(farmCfg) {
    if (!IsObject(farmCfg))
        return ""
    if (farmCfg.campaignId != "")
        return farmCfg.campaignId
    if (farmCfg.dropItem != "")
        return farmCfg.dropItem
    return farmCfg.battleId
}

MB_SanitizeIniKey(raw) {
    s := RegExReplace(Trim(raw), "[^A-Za-z0-9_\-]", "_")
    return (s != "") ? s : "default"
}

MB_HistoryFilePath() {
    global g_DataDir
    return g_DataDir . "\farm_history.ini"
}

LoadFarmHistory(evKey, instName) {
    iniPath := MB_HistoryFilePath()
    evSec := "Event_" . MB_SanitizeIniKey(evKey) . "__" . MB_SanitizeIniKey(instName)
    lifeSec := "Lifetime__" . MB_SanitizeIniKey(instName)
    IniRead, wins, %iniPath%, %evSec%, wins, 0
    IniRead, promos, %iniPath%, %evSec%, promos, 0
    IniRead, dust, %iniPath%, %evSec%, dust, 0
    IniRead, totalSec, %iniPath%, %evSec%, totalSec, 0
    IniRead, sessions, %iniPath%, %evSec%, sessions, 0
    IniRead, lifeWins, %iniPath%, %lifeSec%, wins, 0
    IniRead, lifeDust, %iniPath%, %lifeSec%, dust, 0
    IniRead, winsSinceGift, %iniPath%, %evSec%, winsSinceGift, 0
    return {evKey: evKey
        , inst: instName
        , wins: wins + 0
        , promos: promos + 0.0
        , dust: dust + 0.0
        , totalSec: totalSec + 0.0
        , sessions: sessions + 0
        , winsSinceGift: winsSinceGift + 0
        , lifeWins: lifeWins + 0
        , lifeDust: lifeDust + 0.0}
}

ResetFarmWinsSinceGift(farmCfg, instName) {
    global g_DataDir
    FileCreateDir, %g_DataDir%
    evKey := MB_GetFarmEventKey(farmCfg)
    iniPath := MB_HistoryFilePath()
    evSec := "Event_" . MB_SanitizeIniKey(evKey) . "__" . MB_SanitizeIniKey(instName)
    IniWrite, 0, %iniPath%, %evSec%, winsSinceGift
}

RecordFarmHistoryWin(farmCfg, instName, runSec, isFirstWinInSession := false) {
    global g_DataDir
    evKey := MB_GetFarmEventKey(farmCfg)
    h := LoadFarmHistory(evKey, instName)
    h.wins += 1
    h.winsSinceGift += 1
    h.totalSec := Round(h.totalSec + runSec, 1)
    if (isFirstWinInSession)
        h.sessions += 1
    addPromos := (IsObject(farmCfg) && farmCfg.campaignActive) ? (farmCfg.dropPct / 100.0) : 0.0
    addDust := (IsObject(farmCfg) && farmCfg.campaignActive) ? CalcPromoDustEV(farmCfg.dropPct) : 0.0
    h.promos := Round(h.promos + addPromos, 2)
    h.dust := Round(h.dust + addDust, 2)
    h.lifeWins += 1
    h.lifeDust := Round(h.lifeDust + addDust, 2)
    FileCreateDir, %g_DataDir%
    FormatTime, utcNow, %A_NowUTC%, yyyy-MM-dd HH:mm:ss
    iniPath := MB_HistoryFilePath()
    evSec := "Event_" . MB_SanitizeIniKey(evKey) . "__" . MB_SanitizeIniKey(instName)
    lifeSec := "Lifetime__" . MB_SanitizeIniKey(instName)
    IniWrite, % h.wins, %iniPath%, %evSec%, wins
    IniWrite, % h.winsSinceGift, %iniPath%, %evSec%, winsSinceGift
    IniWrite, % Format("{:.2f}", h.promos), %iniPath%, %evSec%, promos
    IniWrite, % Format("{:.2f}", h.dust), %iniPath%, %evSec%, dust
    IniWrite, % Format("{:.1f}", h.totalSec), %iniPath%, %evSec%, totalSec
    IniWrite, % h.sessions, %iniPath%, %evSec%, sessions
    if (IsObject(farmCfg)) {
        IniWrite, % farmCfg.battleId, %iniPath%, %evSec%, battleId
        IniWrite, % farmCfg.dropItem, %iniPath%, %evSec%, dropItem
        IniWrite, % farmCfg.campaignClose, %iniPath%, %evSec%, campaignClose
    }
    IniWrite, %utcNow%, %iniPath%, %evSec%, lastUpdated
    IniWrite, % h.lifeWins, %iniPath%, %lifeSec%, wins
    IniWrite, % Format("{:.2f}", h.lifeDust), %iniPath%, %lifeSec%, dust
    IniWrite, %utcNow%, %iniPath%, %lifeSec%, lastUpdated
    return h
}

SyncModeUiState() {
    global g_RunMode, g_Running, g_FarmInfinite, g_AutoClaimGifts
    global g_mbFarmTargetFrame, g_mbAutoClaimFrame, g_mbHdrSummary, g_mbHdrRuns
    if (g_RunMode = "farm") {
        GuiControl, MainB:Hide, uiChkStepUp
        GuiControl, MainB:Hide, uiChkRandom
        GuiControl, MainB:Show, uiChkInfinite
        GuiControl, MainB:Show, uiFarmTargetLbl
        GuiControl, MainB:Show, uiFarmTargetEdit
        Ui_SetHwndsVisible("MainB", g_mbFarmTargetFrame, true)
        GuiControl, MainB:Show, uiChkAutoClaimGifts
        GuiControl, MainB:Show, uiAutoClaimEveryEdit
        GuiControl, MainB:Show, uiAutoClaimUnitLbl
        Ui_SetHwndsVisible("MainB", g_mbAutoClaimFrame, true)
        if (!g_Running) {
            GuiControl, MainB:Enable, uiChkInfinite
            if (g_FarmInfinite)
                GuiControl, MainB:Disable, uiFarmTargetEdit
            else
                GuiControl, MainB:Enable, uiFarmTargetEdit
            GuiControl, MainB:Enable, uiChkAutoClaimGifts
            if (g_AutoClaimGifts)
                GuiControl, MainB:Enable, uiAutoClaimEveryEdit
            else
                GuiControl, MainB:Disable, uiAutoClaimEveryEdit
        } else {
            GuiControl, MainB:Disable, uiChkInfinite
            GuiControl, MainB:Disable, uiFarmTargetEdit
            GuiControl, MainB:Disable, uiChkAutoClaimGifts
            GuiControl, MainB:Disable, uiAutoClaimEveryEdit
        }
        if (IsObject(g_mbHdrSummary) && g_mbHdrSummary.txt)
            GuiControl, MainB:, % g_mbHdrSummary.txt, FARM SUMMARY
        if (IsObject(g_mbHdrRuns) && g_mbHdrRuns.txt)
            GuiControl, MainB:, % g_mbHdrRuns.txt, FARM SESSION
        GuiControl, MainB:, uiBtnRefresh, Refresh Target
        GuiControl, MainB:, uiBtnStart, Start Farm
        GuiControl, MainB:, uiSubHeader, Expert Random Battle promo & Shinedust farmer
    } else {
        GuiControl, MainB:Hide, uiChkInfinite
        GuiControl, MainB:Hide, uiFarmTargetLbl
        GuiControl, MainB:Hide, uiFarmTargetEdit
        Ui_SetHwndsVisible("MainB", g_mbFarmTargetFrame, false)
        GuiControl, MainB:Hide, uiChkAutoClaimGifts
        GuiControl, MainB:Hide, uiAutoClaimEveryEdit
        GuiControl, MainB:Hide, uiAutoClaimUnitLbl
        Ui_SetHwndsVisible("MainB", g_mbAutoClaimFrame, false)
        GuiControl, MainB:Show, uiChkStepUp
        GuiControl, MainB:Show, uiChkRandom
        if (!g_Running) {
            GuiControl, MainB:Enable, uiChkStepUp
            GuiControl, MainB:Enable, uiChkRandom
        }
        if (IsObject(g_mbHdrSummary) && g_mbHdrSummary.txt)
            GuiControl, MainB:, % g_mbHdrSummary.txt, PLAN SUMMARY
        if (IsObject(g_mbHdrRuns) && g_mbHdrRuns.txt)
            GuiControl, MainB:, % g_mbHdrRuns.txt, PLANNED RUNS
        GuiControl, MainB:, uiBtnRefresh, Refresh && Plan
        GuiControl, MainB:, uiBtnStart, Start
        GuiControl, MainB:, uiSubHeader, BattleTry planner and instant-clear runner
    }
}

FormatUtcCompact(ts) {
    if (RegExMatch(ts, "^(\d{4})(\d{2})(\d{2})(\d{2})(\d{2})", m))
        return m1 . "-" . m2 . "-" . m3 . " " . m4 . ":" . m5 . " UTC"
    return ts
}

MainBGuiClose:
    if (g_Running) {
        MsgBox, 0x23, Main Solo Battles, A run is currently in progress.`n`nYes = Hide window to MuMu status bar`nNo = Stop run and exit`nCancel = Keep window open
        IfMsgBox, Yes
        {
            Gui, MainB:Hide
            return
        }
        IfMsgBox, Cancel
            return
    }
    Goto, MainBForceExit

MainBForceExit:
    MB_ExitCleanly()
return

MB_ExitCleanly() {
    global g_Running, g_EnableSpeed3x, g_TargetInstance, g_StopRequested, g_StopAfterRun, g_Paused, g_DataDir, g_pToken
    if (g_Running && g_EnableSpeed3x)
        MB_SetGameSpeed(g_TargetInstance, 1)
    g_StopRequested := true
    g_StopAfterRun := false
    g_Paused := false
    MB_HideOverlay()
    SafeFileDelete(g_DataDir . "\_screen.png")
    if (g_pToken)
        Gdip_Shutdown(g_pToken)
    ExitApp
}

;===============================================================================
; 3-Tier Docked MuMu HUD: Toolbar + Status Bar + Metrics/Shinedust Bar
; (zero focus steal, owner Z-order, matches PTCGPB visual language)
;===============================================================================

MB_GetMuMuTopHwnd(instName) {
    if (instName = "")
        return 0
    prevMode := A_TitleMatchMode
    SetTitleMatchMode, 3
    hwnd := WinExist(instName . " ahk_class Qt5156QWindowIcon")
    SetTitleMatchMode, %prevMode%
    return hwnd
}

MB_GetMuMuRenderHwnd(instName) {
    topHwnd := MB_GetMuMuTopHwnd(instName)
    if (!topHwnd || DllCall("IsIconic", "Ptr", topHwnd))
        return 0
    rHwnd := DllCall("FindWindowEx", "Ptr", topHwnd, "Ptr", 0, "Str", "nemuwin", "Str", "nemudisplay", "Ptr")
    if (!rHwnd)
        rHwnd := DllCall("FindWindowEx", "Ptr", topHwnd, "Ptr", 0, "Str", "Qt5156QWindowIcon", "Str", "MuMuNxDevice", "Ptr")
    return rHwnd
}

; Sends Ctrl+1/2/3 directly to MuMu's Qt input child window (zero focus steal).
; Safe no-op on clients without SpeedMod.
MB_SetGameSpeed(instName, speed) {
    if (speed < 1 || speed > 3)
        return false
    hwndMain := MB_GetMuMuTopHwnd(instName)
    if (!hwndMain)
        return false
    ControlGet, hwndCtrl, Hwnd,, Qt5156QWindowIcon1, ahk_id %hwndMain%
    if (!hwndCtrl)
        return false

    vk := 0x30 + speed
    sc := speed + 1
    lParamDown := (sc << 16) | 1
    lParamUp := 0xC0000001 | (sc << 16)

    ; Scan codes: Ctrl = 0x1D, '1'..'3' = 0x02..0x04
    PostMessage, 0x100, 0x11, 0x001D0001,, ahk_id %hwndCtrl% ; WM_KEYDOWN VK_CONTROL
    sent := !ErrorLevel
    Sleep, 25
    PostMessage, 0x100, %vk%, %lParamDown%,, ahk_id %hwndCtrl% ; WM_KEYDOWN '1'..'3'
    sent := sent && !ErrorLevel
    Sleep, 25
    PostMessage, 0x101, %vk%, %lParamUp%,, ahk_id %hwndCtrl% ; WM_KEYUP '1'..'3'
    sent := sent && !ErrorLevel
    Sleep, 25
    PostMessage, 0x101, 0x11, 0xC01D0001,, ahk_id %hwndCtrl% ; WM_KEYUP VK_CONTROL
    sent := sent && !ErrorLevel
    return sent
}

MB_ShowOwnedAtOwnerZ(guiName, guiHwnd, ownerHwnd, x, y, w := 0, h := 0) {
    if (!guiHwnd || !ownerHwnd)
        return
    if (DllCall("IsIconic", "Ptr", ownerHwnd))
        return
    if (!DllCall("IsWindowVisible", "Ptr", guiHwnd)) {
        if (w > 0 && h > 0)
            Gui, %guiName%:Show, Hide x%x% y%y% w%w% h%h%
        else
            Gui, %guiName%:Show, Hide x%x% y%y%
    }
    insertAfter := DllCall("GetWindow", "Ptr", ownerHwnd, "UInt", 3, "Ptr") ; GW_HWNDPREV
    while (insertAfter = guiHwnd)
        insertAfter := DllCall("GetWindow", "Ptr", insertAfter, "UInt", 3, "Ptr")
    flags := 0x0250 ; SWP_SHOWWINDOW | SWP_NOACTIVATE | SWP_NOOWNERZORDER
    if (w <= 0 || h <= 0)
        flags |= 0x0001 ; SWP_NOSIZE
    DllCall("SetWindowPos", "Ptr", guiHwnd, "Ptr", insertAfter
        , "Int", x, "Int", y, "Int", w, "Int", h, "UInt", flags)
}

MB_EnsureHudCreated(ovW, dotHex := "4ADE80") {
    global g_mbToolbarHwnd, g_mbToolbarOwner, g_HudBtnPauseHwnd, g_HudBtnStopHwnd, g_HudBtnSpeedHwnd, g_HudBtnGuiHwnd
    global g_mbOverlayHwnd, g_mbOverlayOwner, g_mbOverlayDotHwnd, g_mbOverlayLine1Hwnd, g_mbOverlayLine2Hwnd
    global g_mbOverlayRight1Hwnd, g_mbOverlayRight2Hwnd, g_mbOverlayLastR1, g_mbOverlayLastR2
    global g_mbMetricsHwnd, g_mbMetricsOwner, g_mbMetricsCanvasHwnd
    global g_mbOverlayLastDot, g_mbOverlayLastL1, g_mbOverlayLastL2
    global g_mbOverlayLastX, g_mbOverlayLastY, g_mbOverlayLastW
    global HudBtnPause, HudBtnStop, HudBtnSpeed, HudBtnGui

    needBuild := (ovW != g_mbOverlayLastW
        || !g_mbToolbarHwnd || !DllCall("IsWindow", "Ptr", g_mbToolbarHwnd)
        || !g_mbOverlayHwnd || !DllCall("IsWindow", "Ptr", g_mbOverlayHwnd)
        || !g_mbMetricsHwnd || !DllCall("IsWindow", "Ptr", g_mbMetricsHwnd))
    if (!needBuild)
        return

    ; Tier 1: Action Toolbar (h=30)
    gap := 3
    btnW := Floor((ovW - gap * 5) / 4)
    x1 := gap
    x2 := x1 + btnW + gap
    x3 := x2 + btnW + gap
    x4 := x3 + btnW + gap
    btnW4 := ovW - x4 - gap

    Gui, MainBToolbar:Destroy
    Gui, MainBToolbar:New, -AlwaysOnTop +ToolWindow -Caption -DPIScale +Hwndg_mbToolbarHwnd
    Gui, MainBToolbar:Margin, 0, 0
    Gui, MainBToolbar:Color, 0B0C0E, 15171B
    Gui, MainBToolbar:Add, Progress, x0 y0 w%ovW% h1 Background22262E c22262E Disabled, 100
    Gui, MainBToolbar:Font, s8 Bold cWhite, Segoe UI
    Gui, MainBToolbar:Add, Button, x%x1% y3 w%btnW% h24 vHudBtnPause gOnHudPauseResume +Hwndg_HudBtnPauseHwnd BackgroundTrans, Pause
    Gui, MainBToolbar:Add, Button, x%x2% y3 w%btnW% h24 vHudBtnStop gOnHudStop +Hwndg_HudBtnStopHwnd BackgroundTrans, Stop
    Gui, MainBToolbar:Add, Button, x%x3% y3 w%btnW% h24 vHudBtnSpeed gOnHudToggleSpeed +Hwndg_HudBtnSpeedHwnd BackgroundTrans, 3x
    Gui, MainBToolbar:Add, Button, x%x4% y3 w%btnW4% h24 vHudBtnGui gOnHudToggleGui +Hwndg_HudBtnGuiHwnd BackgroundTrans, GUI
    Ui_ApplyDarkTheme("MainBToolbar")
    Ui_SetButtonAccent("MainBToolbar", "HudBtnStop", 0x531F22, 0x6E2A2A, 0x3D1619, 0x8F383D, 0xC45858)
    Ui_SetButtonAccent("MainBToolbar", "HudBtnGui",  0x12485B, 0x185C74, 0x0D3645, 0x247A99, 0x38BDF8)

    ; Tier 2: Live Status Bar (h=38)
    rightW := 76
    rx := ovW - rightW - 8
    txtW := Max(100, rx - 24)
    Gui, MainBOverlay:Destroy
    Gui, MainBOverlay:New, -AlwaysOnTop +ToolWindow -Caption -DPIScale +Hwndg_mbOverlayHwnd
    Gui, MainBOverlay:Margin, 0, 0
    Gui, MainBOverlay:Color, 0B0C0E
    Gui, MainBOverlay:Add, Progress, x0 y0 w%ovW% h1 Background22262E c22262E Disabled, 100
    Gui, MainBOverlay:Font, s10 Norm c%dotHex%, Segoe UI
    Gui, MainBOverlay:Add, Text, x6 y2 w12 h18 Center BackgroundTrans +Hwndg_mbOverlayDotHwnd, % Chr(0x25CF)
    Gui, MainBOverlay:Font, s8 Bold cE7ECEF, Segoe UI
    Gui, MainBOverlay:Add, Text, x20 y4 w%txtW% h15 +0x4080 BackgroundTrans +Hwndg_mbOverlayLine1Hwnd,
    Gui, MainBOverlay:Font, s8 Norm c9AA0A6, Segoe UI
    Gui, MainBOverlay:Add, Text, x20 y20 w%txtW% h15 +0x4080 BackgroundTrans +Hwndg_mbOverlayLine2Hwnd,
    Gui, MainBOverlay:Font, s8 Norm cB8C4D0, Segoe UI
    Gui, MainBOverlay:Add, Text, x%rx% y4 w%rightW% h15 Right +0x80 BackgroundTrans +Hwndg_mbOverlayRight1Hwnd,
    Gui, MainBOverlay:Font, s8 Norm c6E7785, Segoe UI
    Gui, MainBOverlay:Add, Text, x%rx% y20 w%rightW% h15 Right +0x80 BackgroundTrans +Hwndg_mbOverlayRight2Hwnd,

    ; Tier 3: Double-Buffered GDI+ KPI Cards (h=60)
    Gui, MainBMetrics:Destroy
    Gui, MainBMetrics:New, -AlwaysOnTop +ToolWindow -Caption -DPIScale +Hwndg_mbMetricsHwnd
    Gui, MainBMetrics:Margin, 0, 0
    Gui, MainBMetrics:Color, 0B0C0E
    Gui, MainBMetrics:Add, Text, x0 y0 w%ovW% h60 +Hwndg_mbMetricsCanvasHwnd
    hCanvas := Ui_NormalizeHwnd(g_mbMetricsCanvasHwnd)
    if (hCanvas) {
        g_mbMetricsCanvasHwnd := hCanvas
        DllCall("comctl32\SetWindowSubclass", "Ptr", hCanvas, "Ptr", MB_GetMetricsCanvasCb(), "UPtr", 7, "UPtr", 0)
    }

    g_mbToolbarOwner := 0
    g_mbOverlayOwner := 0
    g_mbMetricsOwner := 0
    g_mbOverlayLastDot := dotHex
    g_mbOverlayLastL1 := ""
    g_mbOverlayLastL2 := ""
    g_mbOverlayLastR1 := ""
    g_mbOverlayLastR2 := ""
    g_mbOverlayLastX := -99999
    g_mbOverlayLastY := -99999
    g_mbOverlayLastW := ovW
    MB_SyncHudButtons()
}

MB_CreateHudFont(pxH, isBold := false) {
    weight := isBold ? 700 : 400
    return DllCall("CreateFontW", "Int", -pxH, "Int", 0, "Int", 0, "Int", 0, "Int", weight, "UInt", 0, "UInt", 0, "UInt", 0, "UInt", 1, "UInt", 0, "UInt", 0, "UInt", 5, "UInt", 0, "WStr", "Segoe UI", "Ptr")
}

MB_MeasureTextW(hdc, txt) {
    if (txt = "")
        return 0
    VarSetCapacity(sz, 8, 0)
    DllCall("GetTextExtentPoint32W", "Ptr", hdc, "WStr", txt, "Int", StrLen(txt), "Ptr", &sz)
    return NumGet(sz, 0, "Int")
}

MB_GetMetricsCanvasCb() {
    static cb := 0
    if (!cb)
        cb := RegisterCallback("MB_MetricsCanvasProc", "", 6)
    return cb
}

MB_MetricsCanvasProc(hWnd, uMsg, wParam, lParam, uIdSubclass, dwRefData) {
    global g_mbMetricsData
    Critical

    if (uMsg = 0x14) { ; WM_ERASEBKGND
        return 1
    } else if (uMsg = 0x0F) { ; WM_PAINT
        VarSetCapacity(ps, (A_PtrSize = 8) ? 72 : 64, 0)
        hdc := DllCall("BeginPaint", "Ptr", hWnd, "Ptr", &ps, "Ptr")
        if (hdc) {
            VarSetCapacity(rc, 16, 0)
            DllCall("GetClientRect", "Ptr", hWnd, "Ptr", &rc)
            cw := NumGet(rc, 8, "Int")
            ch := NumGet(rc, 12, "Int")
            if (cw > 0 && ch > 0) {
                memDC := DllCall("CreateCompatibleDC", "Ptr", hdc, "Ptr")
                hBmp := DllCall("CreateCompatibleBitmap", "Ptr", hdc, "Int", cw, "Int", ch, "Ptr")
                oldBmp := (memDC && hBmp) ? DllCall("SelectObject", "Ptr", memDC, "Ptr", hBmp, "Ptr") : 0
                dDC := (memDC && hBmp) ? memDC : hdc

                ; Base background #0B0C0E (0x0E0C0B BGR) + top/bottom 1px dividers #22262E (0x2E2622 BGR)
                DllCall("FillRect", "Ptr", dDC, "Ptr", &rc, "Ptr", Ui_GetCachedBrush(0x0E0C0B))
                VarSetCapacity(rcLine, 16, 0)
                NumPut(0, rcLine, 0, "Int"), NumPut(0, rcLine, 4, "Int"), NumPut(cw, rcLine, 8, "Int"), NumPut(1, rcLine, 12, "Int")
                DllCall("FillRect", "Ptr", dDC, "Ptr", &rcLine, "Ptr", Ui_GetCachedBrush(0x2E2622))

                cardCount := (IsObject(g_mbMetricsData) && IsObject(g_mbMetricsData.cards) && g_mbMetricsData.cards.Length() > 0)
                    ? Min(3, g_mbMetricsData.cards.Length())
                    : 2
                hasFooter := (IsObject(g_mbMetricsData) && IsObject(g_mbMetricsData.footer))
                footerDivY := 41

                if (hasFooter) {
                    padX := 5
                    gap := 5
                    cardY := 3
                    cardH := 36
                    NumPut(0, rcLine, 0, "Int"), NumPut(footerDivY, rcLine, 4, "Int"), NumPut(cw, rcLine, 8, "Int"), NumPut(footerDivY + 1, rcLine, 12, "Int")
                    DllCall("FillRect", "Ptr", dDC, "Ptr", &rcLine, "Ptr", Ui_GetCachedBrush(0x2E2622))
                    NumPut(0, rcLine, 0, "Int"), NumPut(footerDivY + 1, rcLine, 4, "Int"), NumPut(cw, rcLine, 8, "Int"), NumPut(ch - 1, rcLine, 12, "Int")
                    DllCall("FillRect", "Ptr", dDC, "Ptr", &rcLine, "Ptr", Ui_GetCachedBrush(0x181311))
                } else {
                    padX := 5
                    gap := 4
                    cardY := 5
                    cardH := ch - 10
                }
                NumPut(0, rcLine, 0, "Int"), NumPut(ch - 1, rcLine, 4, "Int"), NumPut(cw, rcLine, 8, "Int"), NumPut(ch, rcLine, 12, "Int")
                DllCall("FillRect", "Ptr", dDC, "Ptr", &rcLine, "Ptr", Ui_GetCachedBrush(0x2E2622))

                availW := cw - padX * 2 - gap * (cardCount - 1)
                useWeights := (IsObject(g_mbMetricsData) && IsObject(g_mbMetricsData.weights) && g_mbMetricsData.weights.Length() >= cardCount)
                wSum := 0.0
                if (useWeights) {
                    Loop, %cardCount%
                        wSum += g_mbMetricsData.weights[A_Index]
                    if (wSum <= 0)
                        useWeights := false
                }
                boxes := []
                curX := padX
                Loop, %cardCount% {
                    if (A_Index < cardCount) {
                        ratio := useWeights ? (g_mbMetricsData.weights[A_Index] / wSum) : (1.0 / cardCount)
                        cwCard := Round(availW * ratio)
                    } else {
                        cwCard := (cw - padX) - curX
                    }
                    boxes.Push({x: curX, w: cwCard})
                    curX += cwCard + gap
                }

                if (Ui_EnsureGdiplus()) {
                    DllCall("gdiplus\GdipCreateFromHDC", "Ptr", dDC, "Ptr*", pG)
                    if (pG) {
                        DllCall("gdiplus\GdipSetSmoothingMode", "Ptr", pG, "Int", 4)
                        DllCall("gdiplus\GdipSetPixelOffsetMode", "Ptr", pG, "Int", 4)
                        for _, bx in boxes
                            Ui_GdipFillRoundedRect(pG, bx.x, cardY, bx.w, cardH, 5.0, 0xFF14171F, 0xFF232836, 1.0)
                        DllCall("gdiplus\GdipDeleteGraphics", "Ptr", pG)
                    }
                }

                if (IsObject(g_mbMetricsData)) {
                    fLbl := MB_CreateHudFont(10, true)
                    fSub := MB_CreateHudFont(10, false)
                    fFoot := MB_CreateHudFont(11, false)
                    fFootB := MB_CreateHudFont(11, true)
                    fVal15 := MB_CreateHudFont(15, true)
                    fVal14 := MB_CreateHudFont(14, true)
                    fVal13 := MB_CreateHudFont(13, true)
                    fVal12 := MB_CreateHudFont(12, true)
                    oldFont := DllCall("SelectObject", "Ptr", dDC, "Ptr", fLbl, "Ptr")
                    prevBk := DllCall("SetBkMode", "Ptr", dDC, "Int", 1)
                    VarSetCapacity(rcT, 16, 0)

                    if (IsObject(g_mbMetricsData.cards)) {
                        padIn := hasFooter ? 8 : 6
                        for idx, c in g_mbMetricsData.cards {
                            if (idx > cardCount)
                                break
                            bx := boxes[idx]
                            xL := bx.x + padIn
                            xR := bx.x + bx.w - padIn
                            innerW := xR - xL
                            if (innerW <= 0)
                                continue

                            ; Label (top-left)
                            if (fLbl)
                                DllCall("SelectObject", "Ptr", dDC, "Ptr", fLbl, "Ptr")
                            DllCall("SetTextColor", "Ptr", dDC, "UInt", Ui_RgbToBgr(0x808B9B))
                            NumPut(xL, rcT, 0, "Int"), NumPut(cardY + 3, rcT, 4, "Int"), NumPut(xR, rcT, 8, "Int"), NumPut(cardY + 14, rcT, 12, "Int")
                            if (c.label != "")
                                DllCall("DrawTextW", "Ptr", dDC, "WStr", c.label, "Int", StrLen(c.label), "Ptr", &rcT, "UInt", 0x8824)

                            ; Sub (top-right)
                            if (c.sub != "") {
                                subF := (c.subBold && fLbl) ? fLbl : fSub
                                if (subF)
                                    DllCall("SelectObject", "Ptr", dDC, "Ptr", subF, "Ptr")
                                subCol := (c.subCol != "") ? c.subCol : Ui_RgbToBgr(0x6E7A8A)
                                DllCall("SetTextColor", "Ptr", dDC, "UInt", subCol)
                                DllCall("DrawTextW", "Ptr", dDC, "WStr", c.sub, "Int", StrLen(c.sub), "Ptr", &rcT, "UInt", 0x0826)
                            }

                            ; Value row (primary + optional side-by-side total, clean gap)
                            valTop := cardY + 15
                            valBot := cardY + cardH - 3
                            NumPut(xL, rcT, 0, "Int"), NumPut(valTop, rcT, 4, "Int"), NumPut(xR, rcT, 8, "Int"), NumPut(valBot, rcT, 12, "Int")

                            if (c.val2 != "") {
                                chosenFont := fVal12
                                for _, candF in [fVal15, fVal14, fVal13, fVal12] {
                                    if (!candF)
                                        continue
                                    DllCall("SelectObject", "Ptr", dDC, "Ptr", candF, "Ptr")
                                    mw1 := MB_MeasureTextW(dDC, c.val)
                                    mw2 := MB_MeasureTextW(dDC, c.val2)
                                    chosenFont := candF
                                    if (mw1 + mw2 + 10 <= innerW)
                                        break
                                }
                                if (chosenFont)
                                    DllCall("SelectObject", "Ptr", dDC, "Ptr", chosenFont, "Ptr")
                                if (c.val != "") {
                                    valCol := (c.valCol != "") ? c.valCol : Ui_RgbToBgr(0xE7ECEF)
                                    DllCall("SetTextColor", "Ptr", dDC, "UInt", valCol)
                                    DllCall("DrawTextW", "Ptr", dDC, "WStr", c.val, "Int", StrLen(c.val), "Ptr", &rcT, "UInt", 0x8824)
                                }
                                val2Col := (c.val2Col != "") ? c.val2Col : Ui_RgbToBgr(0xE7ECEF)
                                DllCall("SetTextColor", "Ptr", dDC, "UInt", val2Col)
                                DllCall("DrawTextW", "Ptr", dDC, "WStr", c.val2, "Int", StrLen(c.val2), "Ptr", &rcT, "UInt", 0x0826)
                            } else if (c.val != "") {
                                singleF := (cardCount >= 3) ? fVal14 : fVal15
                                if (singleF)
                                    DllCall("SelectObject", "Ptr", dDC, "Ptr", singleF, "Ptr")
                                valCol := (c.valCol != "") ? c.valCol : Ui_RgbToBgr(0xE7ECEF)
                                DllCall("SetTextColor", "Ptr", dDC, "UInt", valCol)
                                DllCall("DrawTextW", "Ptr", dDC, "WStr", c.val, "Int", StrLen(c.val), "Ptr", &rcT, "UInt", 0x8824)
                            }
                        }
                    }

                    ; Optional calm Pace footer strip
                    if (hasFooter) {
                        fTop := footerDivY + 1
                        fBot := ch - 1
                        if (IsObject(g_mbMetricsData.footer.segments)) {
                            segX := 8
                            for _, seg in g_mbMetricsData.footer.segments {
                                if (!IsObject(seg) || seg.text = "")
                                    continue
                                segF := seg.small ? fLbl : (seg.bold ? fFootB : fFoot)
                                if (segF)
                                    DllCall("SelectObject", "Ptr", dDC, "Ptr", segF, "Ptr")
                                segCol := (seg.col != "") ? seg.col : Ui_RgbToBgr(0xB8C4D0)
                                DllCall("SetTextColor", "Ptr", dDC, "UInt", segCol)
                                NumPut(segX, rcT, 0, "Int"), NumPut(fTop, rcT, 4, "Int"), NumPut(cw - 8, rcT, 8, "Int"), NumPut(fBot, rcT, 12, "Int")
                                DllCall("DrawTextW", "Ptr", dDC, "WStr", seg.text, "Int", StrLen(seg.text), "Ptr", &rcT, "UInt", 0x0824)
                                segW := MB_MeasureTextW(dDC, seg.text)
                                segX += segW + (seg.padAfter ? seg.padAfter : 0)
                            }
                        }
                        if (g_mbMetricsData.footer.right != "") {
                            if (fSub)
                                DllCall("SelectObject", "Ptr", dDC, "Ptr", fSub, "Ptr")
                            DllCall("SetTextColor", "Ptr", dDC, "UInt", Ui_RgbToBgr(0x9AA4B4))
                            NumPut(8, rcT, 0, "Int"), NumPut(fTop, rcT, 4, "Int"), NumPut(cw - 8, rcT, 8, "Int"), NumPut(fBot, rcT, 12, "Int")
                            DllCall("DrawTextW", "Ptr", dDC, "WStr", g_mbMetricsData.footer.right, "Int", StrLen(g_mbMetricsData.footer.right), "Ptr", &rcT, "UInt", 0x0826)
                        }
                    }

                    DllCall("SetBkMode", "Ptr", dDC, "Int", prevBk)
                    if (oldFont)
                        DllCall("SelectObject", "Ptr", dDC, "Ptr", oldFont, "Ptr")
                    if (fLbl)
                        DllCall("DeleteObject", "Ptr", fLbl)
                    if (fSub)
                        DllCall("DeleteObject", "Ptr", fSub)
                    if (fFoot)
                        DllCall("DeleteObject", "Ptr", fFoot)
                    if (fFootB)
                        DllCall("DeleteObject", "Ptr", fFootB)
                    if (fVal15)
                        DllCall("DeleteObject", "Ptr", fVal15)
                    if (fVal14)
                        DllCall("DeleteObject", "Ptr", fVal14)
                    if (fVal13)
                        DllCall("DeleteObject", "Ptr", fVal13)
                    if (fVal12)
                        DllCall("DeleteObject", "Ptr", fVal12)
                }

                if (memDC && hBmp) {
                    DllCall("BitBlt", "Ptr", hdc, "Int", 0, "Int", 0, "Int", cw, "Int", ch, "Ptr", memDC, "Int", 0, "Int", 0, "UInt", 0x00CC0020)
                    DllCall("SelectObject", "Ptr", memDC, "Ptr", oldBmp, "Ptr")
                    DllCall("DeleteObject", "Ptr", hBmp)
                    DllCall("DeleteDC", "Ptr", memDC)
                }
            }
            DllCall("EndPaint", "Ptr", hWnd, "Ptr", &ps)
        }
        return 0
    } else if (uMsg = 0x82) { ; WM_NCDESTROY
        DllCall("comctl32\RemoveWindowSubclass", "Ptr", hWnd, "Ptr", MB_GetMetricsCanvasCb(), "UPtr", uIdSubclass)
    }
    return DllCall("comctl32\DefSubclassProc", "Ptr", hWnd, "UInt", uMsg, "UPtr", wParam, "Ptr", lParam, "Ptr")
}

MB_SetMetricsPanel(panelObj) {
    global g_mbMetricsCanvasHwnd, g_mbMetricsData
    g_mbMetricsData := panelObj
    if (g_mbMetricsCanvasHwnd && DllCall("IsWindow", "Ptr", g_mbMetricsCanvasHwnd))
        DllCall("InvalidateRect", "Ptr", g_mbMetricsCanvasHwnd, "Ptr", 0, "Int", 0)
}

MB_UptimeStart(histBaseSec := 0) {
    global g_HudUptimeStartTick, g_HudUptimePausedMs, g_HudUptimePauseStart, g_HudUptimeFinalSec, g_HudHistBaseSec
    g_HudUptimeStartTick := A_TickCount
    g_HudUptimePausedMs := 0
    g_HudUptimePauseStart := 0
    g_HudUptimeFinalSec := -1
    g_HudHistBaseSec := histBaseSec + 0.0
}

MB_UptimeSetPaused(isPaused) {
    global g_HudUptimeStartTick, g_HudUptimePausedMs, g_HudUptimePauseStart
    if (g_HudUptimeStartTick <= 0)
        return
    if (isPaused) {
        if (g_HudUptimePauseStart = 0)
            g_HudUptimePauseStart := A_TickCount
    } else if (g_HudUptimePauseStart > 0) {
        g_HudUptimePausedMs += (A_TickCount - g_HudUptimePauseStart)
        g_HudUptimePauseStart := 0
    }
}

MB_GetSessionUptimeSec() {
    global g_HudUptimeStartTick, g_HudUptimePausedMs, g_HudUptimePauseStart, g_HudUptimeFinalSec
    if (g_HudUptimeFinalSec >= 0)
        return g_HudUptimeFinalSec
    if (g_HudUptimeStartTick <= 0)
        return 0
    pausedMs := g_HudUptimePausedMs + ((g_HudUptimePauseStart > 0) ? (A_TickCount - g_HudUptimePauseStart) : 0)
    sec := (A_TickCount - g_HudUptimeStartTick - pausedMs) / 1000.0
    return (sec > 0) ? sec : 0
}

MB_UptimeStop() {
    global g_HudUptimeStartTick, g_HudUptimeFinalSec
    if (g_HudUptimeStartTick <= 0)
        return
    MB_UptimeSetPaused(false)
    g_HudUptimeFinalSec := MB_GetSessionUptimeSec()
}

MB_RefreshOverlayUptime() {
    global g_mbOverlayHwnd, g_mbOverlayRight1Hwnd, g_mbOverlayRight2Hwnd
    global g_mbOverlayLastR1, g_mbOverlayLastR2
    global g_HudUptimeStartTick, g_HudHistBaseSec, g_RunMode
    if (!g_mbOverlayHwnd || !DllCall("IsWindow", "Ptr", g_mbOverlayHwnd) || g_HudUptimeStartTick <= 0)
        return
    sessSec := MB_GetSessionUptimeSec()
    r1 := FormatDurationCompact(sessSec)
    r2 := (g_RunMode = "farm" && g_HudHistBaseSec > 0) ? ("tot " . FormatDurationCompact(g_HudHistBaseSec + sessSec)) : ""
    if (r1 != g_mbOverlayLastR1) {
        GuiControl, MainBOverlay:, %g_mbOverlayRight1Hwnd%, %r1%
        g_mbOverlayLastR1 := r1
    }
    if (r2 != g_mbOverlayLastR2) {
        GuiControl, MainBOverlay:, %g_mbOverlayRight2Hwnd%, %r2%
        g_mbOverlayLastR2 := r2
    }
}

MB_SyncHudButtons() {
    global g_Running, g_Paused, g_StopAfterRun, g_EnableSpeed3x, g_mbToolbarHwnd
    if (!g_mbToolbarHwnd || !DllCall("IsWindow", "Ptr", g_mbToolbarHwnd))
        return
    if (!g_Running) {
        GuiControl, MainBToolbar:, HudBtnPause, Start
        Ui_SetButtonAccent("MainBToolbar", "HudBtnPause", 0x134E3A, 0x18644B, 0x0F3D2D, 0x248263, 0x34D399)
        GuiControl, MainBToolbar:, HudBtnStop, Stop
        Ui_SetButtonAccent("MainBToolbar", "HudBtnStop", 0x531F22, 0x6E2A2A, 0x3D1619, 0x8F383D, 0xC45858)
        GuiControl, MainBToolbar:Disable, HudBtnStop
    } else if (g_StopAfterRun) {
        GuiControl, MainBToolbar:, HudBtnPause, Pause
        Ui_ClearButtonAccent("MainBToolbar", "HudBtnPause")
        GuiControl, MainBToolbar:, HudBtnStop, Stopping
        Ui_SetButtonAccent("MainBToolbar", "HudBtnStop", 0x6E5625, 0x85682D, 0x57431D, 0xE5C07B, 0xF0D290)
        GuiControl, MainBToolbar:Disable, HudBtnStop
    } else if (g_Paused) {
        GuiControl, MainBToolbar:, HudBtnPause, Resume
        Ui_SetButtonAccent("MainBToolbar", "HudBtnPause", 0x6E5625, 0x85682D, 0x57431D, 0xE5C07B, 0xF0D290)
        GuiControl, MainBToolbar:, HudBtnStop, Stop
        Ui_SetButtonAccent("MainBToolbar", "HudBtnStop", 0x531F22, 0x6E2A2A, 0x3D1619, 0x8F383D, 0xC45858)
        GuiControl, MainBToolbar:Enable, HudBtnStop
    } else {
        GuiControl, MainBToolbar:, HudBtnPause, Pause
        Ui_ClearButtonAccent("MainBToolbar", "HudBtnPause")
        GuiControl, MainBToolbar:, HudBtnStop, Stop
        Ui_SetButtonAccent("MainBToolbar", "HudBtnStop", 0x531F22, 0x6E2A2A, 0x3D1619, 0x8F383D, 0xC45858)
        GuiControl, MainBToolbar:Enable, HudBtnStop
    }
    GuiControl, MainBToolbar:, HudBtnSpeed, % g_EnableSpeed3x ? "3x" : "1x"
    if (g_EnableSpeed3x)
        Ui_SetButtonAccent("MainBToolbar", "HudBtnSpeed", 0x20509B, 0x2A63BC, 0x193E7A, 0x4680D9, 0x669BEB)
    else
        Ui_ClearButtonAccent("MainBToolbar", "HudBtnSpeed")
}

MB_SyncHudPosition(ownerHwnd, ovX, ovY, ovW) {
    global g_mbToolbarHwnd, g_mbToolbarOwner
    global g_mbOverlayHwnd, g_mbOverlayOwner
    global g_mbMetricsHwnd, g_mbMetricsOwner
    global g_mbOverlayLastX, g_mbOverlayLastY

    if (DllCall("IsIconic", "Ptr", ownerHwnd)) {
        for _, h in [g_mbToolbarHwnd, g_mbOverlayHwnd, g_mbMetricsHwnd] {
            if (h && DllCall("IsWindowVisible", "Ptr", h))
                DllCall("ShowWindow", "Ptr", h, "Int", 0) ; SW_HIDE
        }
        return
    }

    tiers := [{name: "MainBToolbar", hwnd: g_mbToolbarHwnd, y: ovY, h: 30, ownKey: "g_mbToolbarOwner"}
        , {name: "MainBOverlay", hwnd: g_mbOverlayHwnd, y: ovY + 30, h: 38, ownKey: "g_mbOverlayOwner"}
        , {name: "MainBMetrics", hwnd: g_mbMetricsHwnd, y: ovY + 68, h: 60, ownKey: "g_mbMetricsOwner"}]

    moved := (ovX != g_mbOverlayLastX || ovY != g_mbOverlayLastY)
    for _, t in tiers {
        if (!t.hwnd || !DllCall("IsWindow", "Ptr", t.hwnd))
            continue
        isVis := DllCall("IsWindowVisible", "Ptr", t.hwnd)
        curOwn := (t.name = "MainBToolbar") ? g_mbToolbarOwner : ((t.name = "MainBOverlay") ? g_mbOverlayOwner : g_mbMetricsOwner)
        if (curOwn != ownerHwnd) {
            gName := t.name
            Gui, %gName%:+Owner%ownerHwnd%
            if (t.name = "MainBToolbar")
                g_mbToolbarOwner := ownerHwnd
            else if (t.name = "MainBOverlay")
                g_mbOverlayOwner := ownerHwnd
            else
                g_mbMetricsOwner := ownerHwnd
            isVis := 0
        }
        if (!isVis)
            MB_ShowOwnedAtOwnerZ(t.name, t.hwnd, ownerHwnd, ovX, t.y, ovW, t.h)
        else if (moved)
            DllCall("SetWindowPos", "Ptr", t.hwnd, "Ptr", 0
                , "Int", ovX, "Int", t.y, "Int", 0, "Int", 0, "UInt", 0x0015) ; SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE
    }
    g_mbOverlayLastX := ovX
    g_mbOverlayLastY := ovY
}

MB_UpdateOverlay(line1, line2 := "", dotHex := "4ADE80") {
    global g_TargetInstance, g_mbOverlayVisible, g_StopAfterRun
    global g_mbOverlayDotHwnd, g_mbOverlayLine1Hwnd, g_mbOverlayLine2Hwnd
    global g_mbOverlayLastDot, g_mbOverlayLastL1, g_mbOverlayLastL2

    if (g_StopAfterRun && dotHex != "E06C75") {
        dotHex := "E5C07B"
        line2 := "Stopping after win"
    }

    ownerHwnd := MB_GetMuMuTopHwnd(g_TargetInstance)
    if (!ownerHwnd) {
        if (g_mbOverlayVisible)
            MB_HideOverlayWindowsOnly()
        return
    }
    WinGetPos, oX, oY, oW, oH, ahk_id %ownerHwnd%
    if (oW <= 0 || oH <= 0) {
        if (g_mbOverlayVisible)
            MB_HideOverlayWindowsOnly()
        return
    }
    ovW := Max(275, oW - 8)
    ovX := oX + 4
    ovY := (oH >= 529 && oH <= 536) ? (oY + 529) : (oY + oH - 3)

    MB_EnsureHudCreated(ovW, dotHex)
    c1 := Trim(RegExReplace(line1, "[\r\n\t]+", " "))
    c2 := Trim(RegExReplace(line2, "[\r\n\t]+", " "))
    if (c1 != g_mbOverlayLastL1) {
        GuiControl, MainBOverlay:, %g_mbOverlayLine1Hwnd%, %c1%
        g_mbOverlayLastL1 := c1
    }
    if (c2 != g_mbOverlayLastL2) {
        GuiControl, MainBOverlay:, %g_mbOverlayLine2Hwnd%, %c2%
        g_mbOverlayLastL2 := c2
    }
    if (dotHex != g_mbOverlayLastDot) {
        Gui, MainBOverlay:Font, s10 Norm c%dotHex%, Segoe UI
        GuiControl, MainBOverlay:Font, %g_mbOverlayDotHwnd%
        g_mbOverlayLastDot := dotHex
    }
    MB_RefreshOverlayUptime()
    MB_SyncHudPosition(ownerHwnd, ovX, ovY, ovW)

    if (!g_mbOverlayVisible) {
        g_mbOverlayVisible := true
        SetTimer, MB_OverlayRepositionTimer, 500
    }
}

MB_HideOverlayWindowsOnly() {
    global g_mbToolbarHwnd, g_mbOverlayHwnd, g_mbMetricsHwnd
    for _, h in [g_mbToolbarHwnd, g_mbOverlayHwnd, g_mbMetricsHwnd] {
        if (h && DllCall("IsWindowVisible", "Ptr", h))
            DllCall("ShowWindow", "Ptr", h, "Int", 0)
    }
}

MB_HideOverlay() {
    global g_mbOverlayVisible, g_mbToolbarOwner, g_mbOverlayOwner, g_mbMetricsOwner
    SetTimer, MB_OverlayRepositionTimer, Off
    g_mbOverlayVisible := false
    g_mbToolbarOwner := 0
    g_mbOverlayOwner := 0
    g_mbMetricsOwner := 0
    MB_HideOverlayWindowsOnly()
}

MB_OverlayRepositionTimer:
    if (!g_mbOverlayVisible) {
        SetTimer, MB_OverlayRepositionTimer, Off
        return
    }
    ovOwner := MB_GetMuMuTopHwnd(g_TargetInstance)
    if (!ovOwner || DllCall("IsIconic", "Ptr", ovOwner)) {
        MB_HideOverlayWindowsOnly()
        return
    }
    WinGetPos, ovOX, ovOY, ovOW, ovOH, ahk_id %ovOwner%
    if (ovOW <= 0 || ovOH <= 0)
        return
    ovNW := Max(275, ovOW - 8)
    ovNY := (ovOH >= 529 && ovOH <= 536) ? (ovOY + 529) : (ovOY + ovOH - 3)
    MB_EnsureHudCreated(ovNW)
    MB_SyncHudPosition(ovOwner, ovOX + 4, ovNY, ovNW)
    MB_RefreshOverlayUptime()
return

OnHudPauseResume:
    if (g_Running)
        Gosub, OnPause
    else
        SetTimer, MB_StartFromHudTimer, -10
return

MB_StartFromHudTimer:
    Gosub, OnStart
return

OnHudStop:
    if (g_Running)
        Gosub, OnStop
return

OnHudToggleSpeed:
    g_EnableSpeed3x := !g_EnableSpeed3x
    GuiControl, MainB:, uiChkSpeed3x, % g_EnableSpeed3x ? 1 : 0
    SaveToolPrefs()
    MB_SyncHudButtons()
    if (g_Running)
        MB_SetGameSpeed(g_TargetInstance, g_EnableSpeed3x ? 3 : 1)
    if (g_RunMode = "farm") {
        UpdateFarmSummaryChips(g_FarmConfig, g_FarmWins, GetFarmTargetWins(), g_FarmAvgSec, g_FarmRph)
        MB_RefreshFarmHudMetrics()
    }
    SetStatus(g_EnableSpeed3x ? "3x speed enabled (Ctrl+3)." : "3x speed disabled (1x).", "9AA0A6")
return

OnHudToggleGui:
    if (g_mbMainHwnd && DllCall("IsWindowVisible", "Ptr", g_mbMainHwnd))
        Gui, MainB:Hide
    else
        Gui, MainB:Show
return

OnHudShowGui:
    Gui, MainB:Show
return

MB_RefreshFarmHudMetrics() {
    global g_FarmConfig, g_FarmWins, g_FarmAvgSec, g_FarmRph, g_FarmEventHist
    if (!IsObject(g_FarmConfig)) {
        MB_SetMetricsPanel({cards: [{label: "WINS", sub: "", val: "0", valCol: Ui_RgbToBgr(0x4ADE80)}
                , {label: "DUST", sub: "", val: "--", valCol: Ui_RgbToBgr(0xE5C07B)}]
            , footer: {segments: [{text: "PACE", col: Ui_RgbToBgr(0x808B9B), small: true, padAfter: 6}
                    , {text: "--", col: Ui_RgbToBgr(0x6E7785), bold: true}]
                , right: ""}})
        return
    }
    targetWins := GetFarmTargetWins()
    winVal := (targetWins > 0) ? (g_FarmWins . "/" . targetWins) : (g_FarmWins . "")
    campOn := g_FarmConfig.campaignActive
    f := CalcPromoDustForecast(g_FarmWins, g_FarmRph, campOn ? g_FarmConfig.dropPct : 0, targetWins)
    evWins := IsObject(g_FarmEventHist) ? g_FarmEventHist.wins : 0
    evDust := IsObject(g_FarmEventHist) ? Round(g_FarmEventHist.dust) : 0

    winCard := {label: "WINS"
        , sub: (evWins > 0) ? "SET" : ""
        , subBold: true
        , subCol: Ui_RgbToBgr(0x6E7A8A)
        , val: winVal
        , valCol: Ui_RgbToBgr(0x4ADE80)
        , val2: (evWins > 0) ? FormatIntComma(evWins) : ""
        , val2Col: Ui_RgbToBgr(0xA7F3D0)}

    if (campOn) {
        dustCard := {label: "DUST"
            , sub: (evDust > 0) ? "SET" : ""
            , subBold: true
            , subCol: Ui_RgbToBgr(0x6E7A8A)
            , val: (g_FarmWins > 0) ? FormatDustCompact(f.earned) : "0"
            , valCol: Ui_RgbToBgr(0xE5C07B)
            , val2: (evDust > 0) ? FormatDustCompact(evDust) : ""
            , val2Col: Ui_RgbToBgr(0xF6DFA8)}
    } else {
        dustCard := {label: "DUST"
            , sub: ""
            , val: "Off"
            , valCol: Ui_RgbToBgr(0x9AA0A6)
            , val2: ""}
    }

    segs := [{text: "PACE", col: Ui_RgbToBgr(0x808B9B), small: true, padAfter: 6}]
    if (g_FarmWins > 0) {
        segs.Push({text: Round(g_FarmRph) . "/h", col: Ui_RgbToBgr(0x7AA2F7), bold: true})
        segs.Push({text: "  " . Chr(0x00B7) . "  ", col: Ui_RgbToBgr(0x4B5563)})
        segs.Push({text: Round(g_FarmAvgSec) . "s", col: Ui_RgbToBgr(0xB8C4D0)})
        if (campOn) {
            segs.Push({text: "  " . Chr(0x00B7) . "  ", col: Ui_RgbToBgr(0x4B5563)})
            segs.Push({text: FormatDustCompact(f.perHour) . "/h", col: Ui_RgbToBgr(0xE5C07B)})
        }
    } else {
        segs.Push({text: "--", col: Ui_RgbToBgr(0x6E7785), bold: true})
    }

    footerRight := (targetWins > 0 && g_FarmWins < targetWins && g_FarmAvgSec > 0)
        ? ("ETA " . FormatDurationCompact((targetWins - g_FarmWins) * g_FarmAvgSec))
        : ""

    MB_SetMetricsPanel({cards: [winCard, dustCard], footer: {segments: segs, right: footerRight}})
}

SetStatus(msg, colorHex := "9AA0A6") {
    clean := RegExReplace(msg, "[\r\n\t]+", " ")
    clean := Trim(clean)
    GuiControl, MainB:+c%colorHex%, uiStatus
    GuiControl, MainB:, uiStatus, %clean%
}

SetStateBadge(label, colorHex := "6CC644") {
    GuiControl, MainB:+c%colorHex%, uiStateBadge
    GuiControl, MainB:, uiStateBadge, %label%
}

FormatIntComma(n) {
    val := Round(n + 0)
    return RegExReplace(val, "\G\d+?(?=(\d{3})+(?:\D|$))", "$0,")
}

CountSkeletons(ByRef monoCnt, ByRef totalCnt) {
    global g_SkelDir
    monoTypes := {}
    totalCnt := 0
    Loop, Files, %g_SkelDir%\*.json
    {
        FileRead, txt, *P65001 %A_LoopFileFullPath%
        hexName := ""
        if (RegExMatch(txt, """hexFile""\s*:\s*""([^""]+)""", mHex))
            hexName := mHex1
        if (hexName = "")
            continue
        hexPath := (InStr(hexName, ":") || SubStr(hexName, 1, 1) = "\") ? hexName : (g_SkelDir . "\" . hexName)
        if (!FileExist(hexPath))
            continue
        totalCnt++
        if (RegExMatch(A_LoopFileName, "i)^mono_([a-z]+)", mType))
            monoTypes[mType1] := 1
    }
    monoCnt := 0
    for _ in monoTypes
        monoCnt++
}

RefreshSkeletonSummary() {
    CountSkeletons(mCnt, tCnt)
    colorHex := (mCnt >= 8) ? "6CC644" : "E5C07B"
    GuiControl, MainB:+c%colorHex%, uiSkelSummary
    GuiControl, MainB:, uiSkelSummary, % mCnt . "/8 Mono-Type  |  " . tCnt . " total"
}

UpdateSummaryChips(totalRuns, uncCnt, ownedCnt, hasPlan) {
    global g_mbChipsHwnd, g_TargetInstance
    if (!g_mbChipsHwnd)
        return
    CountSkeletons(mCnt, tCnt)
    chips := []
    chips.Push({text: "Target: " . g_TargetInstance, bg: 0x171A21, border: 0x2E3442, fg: 0xDCE2EC, bold: true})
    if (mCnt >= 8)
        chips.Push({text: "Mono-Type: " . mCnt . "/8", bg: 0x162B22, border: 0x2D6A4F, fg: 0x6CC644})
    else
        chips.Push({text: "Mono-Type: " . mCnt . "/8", bg: 0x2B2416, border: 0x6E5625, fg: 0xE5C07B})
    if (hasPlan) {
        if (totalRuns > 0)
            chips.Push({text: "Runs: " . totalRuns, bg: 0x16263A, border: 0x2F5B8C, fg: 0x9CDCFE, bold: true})
        else
            chips.Push({text: "Runs: 0 (All Done)", bg: 0x162B22, border: 0x2D6A4F, fg: 0x6CC644, bold: true})
        if (uncCnt = 0)
            chips.Push({text: "Uncovered: 0", bg: 0x162B22, border: 0x2D6A4F, fg: 0x6CC644})
        else
            chips.Push({text: "Uncovered: " . uncCnt, bg: 0x2B2416, border: 0x6E5625, fg: 0xE5C07B, bold: true})
        if (ownedCnt > 0)
            chips.Push({text: "Owned: " . FormatIntComma(ownedCnt), bg: 0x241B30, border: 0x5A3F7A, fg: 0xE0B8FF})
    } else {
        chips.Push({text: "No plan loaded", bg: 0x171A21, border: 0x2E3442, fg: 0x9AA0A6})
    }
    Ui_UpdateChipCloud(g_mbChipsHwnd, 652, chips, "0B0C0E", 8, 8, 20, 6, 4)
}

UpdateFarmSummaryChips(farmCfg, wins, targetWins, avgSec, rph) {
    global g_mbChipsHwnd, g_TargetInstance, g_EnableSpeed3x, g_FarmEventHist
    if (!g_mbChipsHwnd)
        return
    chips := []
    chips.Push({text: g_TargetInstance, bg: 0x171A21, border: 0x2E3442, fg: 0xDCE2EC, bold: true})
    if (g_EnableSpeed3x)
        chips.Push({text: "3x", bg: 0x16263A, border: 0x2F5B8C, fg: 0x9CDCFE})
    if (!IsObject(farmCfg)) {
        chips.Push({text: "No target loaded", bg: 0x171A21, border: 0x2E3442, fg: 0x9AA0A6})
        Ui_UpdateChipCloud(g_mbChipsHwnd, 652, chips, "0B0C0E", 8, 8, 20, 6, 4)
        return
    }
    if (farmCfg.campaignActive)
        chips.Push({text: farmCfg.dropPct . "% Promo", bg: 0x162B22, border: 0x2D6A4F, fg: 0x6CC644, bold: true})
    else
        chips.Push({text: "Campaign Inactive", bg: 0x2B2416, border: 0x6E5625, fg: 0xE5C07B, bold: true})
    if (farmCfg.skelMissing > 0)
        chips.Push({text: "Missing " . farmCfg.skelMissing . " cards", bg: 0x3A1D22, border: 0x8F383D, fg: 0xE06C75, bold: true})
    else if (farmCfg.skelName != "")
        chips.Push({text: farmCfg.skelName, bg: 0x171A21, border: 0x2E3442, fg: 0xC5D4F7})
    winTxt := (targetWins > 0) ? (wins . " / " . targetWins . " wins") : (wins . " wins")
    chips.Push({text: winTxt, bg: 0x162B22, border: 0x2D6A4F, fg: 0x6CC644})
    if (farmCfg.campaignActive) {
        f := CalcPromoDustForecast(wins, rph, farmCfg.dropPct, targetWins)
        if (wins > 0) {
            if (rph > 0)
                chips.Push({text: Round(rph) . "/h", bg: 0x16263A, border: 0x2F5B8C, fg: 0x9CDCFE})
            chips.Push({text: "Dust " . FormatDustCompact(f.earned) . "  |  " . FormatDustCompact(f.perHour) . "/h", bg: 0x2B2416, border: 0x6E5625, fg: 0xE5C07B})
            chips.Push({text: Format("{:.1f}", f.expEx) . " ex", bg: 0x241B30, border: 0x5A3F7A, fg: 0xE0B8FF})
        } else {
            chips.Push({text: "EV " . Format("{:.1f}", f.evPerPack) . " dust/pack", bg: 0x2B2416, border: 0x6E5625, fg: 0xE5C07B})
            if (targetWins > 0)
                chips.Push({text: "Goal " . FormatDustCompact(f.targetTotal) . " dust", bg: 0x241B30, border: 0x5A3F7A, fg: 0xE0B8FF})
        }
    } else if (wins > 0 && rph > 0) {
        chips.Push({text: Round(rph) . "/h", bg: 0x16263A, border: 0x2F5B8C, fg: 0x9CDCFE})
    }
    if (IsObject(g_FarmEventHist) && g_FarmEventHist.wins > 0)
        chips.Push({text: "Event: " . FormatIntComma(g_FarmEventHist.wins) . "w  |  " . FormatDustCompact(g_FarmEventHist.dust) . " dust", bg: 0x1E1B2E, border: 0x473A6B, fg: 0xD8B4FE})
    Ui_UpdateChipCloud(g_mbChipsHwnd, 652, chips, "0B0C0E", 8, 8, 20, 6, 4)
}

UpdateFarmLiveRow(tag, battleTitle, skelName, detailText, tagColor := 0x6CC644) {
    global g_mbLVHwnd, g_FarmRowColors
    Gui, MainB:Default
    if (LV_GetCount() = 0)
        LV_Add("", tag, "FARM", "Expert", battleTitle, skelName, detailText)
    else
        LV_Modify(1, "", tag, "FARM", "Expert", battleTitle, skelName, detailText)
    skelCol := RegExMatch(skelName, "^(Grass|Fire|Water|Lightning|Psychic|Fighting|Darkness|Metal) \(") ? 0x80DE4A : 0xC5D4F7
    g_FarmRowColors[1] := {0: tagColor, 1: 0x9CDCFE, 2: 0x7BC0E5, 3: 0xE8E8E8, 4: skelCol, 5: 0xDCE2EC}
    Ui_SetListViewCellColors(g_mbLVHwnd, g_FarmRowColors)
    Ui_FitListViewCols(g_mbLVHwnd, [44, 54, 62, 140, 142, 0], 6)
}

UpdateFarmDustRow(farmCfg, wins, rph, targetWins := 0) {
    global g_mbLVHwnd, g_FarmRowColors
    if (!IsObject(farmCfg))
        return
    Gui, MainB:Default
    if (LV_GetCount() = 0)
        LV_Add("", "-", "FARM", "Expert", farmCfg.title, farmCfg.skelName, "Initializing")
    campOn := farmCfg.campaignActive
    if (!campOn) {
        evCol := "n/a"
        detail := "Campaign inactive"
    } else {
        f := CalcPromoDustForecast(wins, rph, farmCfg.dropPct, targetWins)
        evCol := Format("{:.1f}", f.evPerPack) . "/p"
        if (wins <= 0)
            detail := "12.66% ex (720) + 15.82% 3D (240) + 71.52% 1D (20)"
        else if (targetWins > 0)
            detail := FormatDustCompact(f.earned) . " / " . FormatDustCompact(f.targetTotal) . " | 1h " . FormatDustCompact(f.proj1h) . " | " . Format("{:.1f}", f.expEx) . " ex"
        else
            detail := "1h " . FormatDustCompact(f.proj1h) . " | 4h " . FormatDustCompact(f.proj4h) . " | 8h " . FormatDustCompact(f.proj8h) . " | " . Format("{:.1f}", f.expEx) . " ex"
    }
    if (LV_GetCount() < 2)
        LV_Add("", "DUST", "EV", evCol, "Promo Drop Forecast", "Shinedust EV", detail)
    else
        LV_Modify(2, "", "DUST", "EV", evCol, "Promo Drop Forecast", "Shinedust EV", detail)
    g_FarmRowColors[2] := {0: 0xE5C07B, 1: 0xE0B8FF, 2: 0xE5C07B, 3: 0xE8E8E8, 4: 0xE5C07B, 5: 0xB8C4D0}
    Ui_SetListViewCellColors(g_mbLVHwnd, g_FarmRowColors)
    Ui_FitListViewCols(g_mbLVHwnd, [44, 54, 62, 140, 142, 0], 6)
}

UpdateFarmHistRow(farmCfg, histObj) {
    global g_mbLVHwnd, g_FarmRowColors
    if (!IsObject(farmCfg))
        return
    Gui, MainB:Default
    while (LV_GetCount() < 2)
        LV_Add("", "-", "FARM", "Expert", farmCfg.title, farmCfg.skelName, "Initializing")
    hWins := IsObject(histObj) ? histObj.wins : 0
    hPromos := IsObject(histObj) ? histObj.promos : 0
    hDust := IsObject(histObj) ? Round(histObj.dust) : 0
    hSess := IsObject(histObj) ? histObj.sessions : 0
    evKey := MB_GetFarmEventKey(farmCfg)
    evLabel := RegExReplace(evKey, "^Campaign_", "")
    if (evLabel = "")
        evLabel := farmCfg.title
    winsCol := FormatIntComma(hWins) . "w"
    dustCol := FormatDustCompact(hDust) . " dust"
    detail := (hWins > 0) ? (hSess . " session(s) | " . FormatDurationCompact(histObj.totalSec)) : "No runs yet"
    if (LV_GetCount() < 3)
        LV_Add("", "HIST", "EVT", winsCol, evLabel, dustCol, detail)
    else
        LV_Modify(3, "", "HIST", "EVT", winsCol, evLabel, dustCol, detail)
    g_FarmRowColors[3] := {0: 0xD8B4FE, 1: 0xC4B5FD, 2: 0x4ADE80, 3: 0xE8E8E8, 4: 0xE5C07B, 5: 0xB8C4D0}
    Ui_SetListViewCellColors(g_mbLVHwnd, g_FarmRowColors)
    Ui_FitListViewCols(g_mbLVHwnd, [44, 54, 62, 140, 142, 0], 6)
}

AppendFarmEventRow(tag, battleTitle, skelName, detailText, tagColor := 0xE5C07B) {
    global g_mbLVHwnd, g_FarmRowColors
    Gui, MainB:Default
    if (LV_GetCount() >= 53)
        LV_Delete(4)
    rowIdx := LV_Add("", tag, "EVT", "Expert", battleTitle, skelName, detailText)
    g_FarmRowColors[rowIdx] := {0: tagColor, 1: 0x9AA0A6, 2: 0x7BC0E5, 3: 0xE8E8E8, 4: 0x9AA0A6, 5: tagColor}
    Ui_SetListViewCellColors(g_mbLVHwnd, g_FarmRowColors)
    Ui_FitListViewCols(g_mbLVHwnd, [44, 54, 62, 140, 142, 0], 6)
}

OnInfiniteChanged:
    Gui, MainB:Submit, NoHide
    g_FarmInfinite := (uiChkInfinite ? true : false)
    if (g_FarmInfinite)
        GuiControl, MainB:Disable, uiFarmTargetEdit
    else if (!g_Running)
        GuiControl, MainB:Enable, uiFarmTargetEdit
    if (g_RunMode = "farm") {
        UpdateFarmSummaryChips(g_FarmConfig, g_FarmWins, GetFarmTargetWins(), g_FarmAvgSec, g_FarmRph)
        UpdateFarmDustRow(g_FarmConfig, g_FarmWins, g_FarmRph, GetFarmTargetWins())
        MB_RefreshFarmHudMetrics()
    }
return

OnModeChanged:
    Gui, MainB:Submit, NoHide
    newMode := InStr(uiModeDDL, "Farm") ? "farm" : "plan"
    if (newMode != g_RunMode) {
        g_RunMode := newMode
        InvalidatePlan()
        SyncModeUiState()
        curDelay := Trim(uiDelayEdit)
        if (g_RunMode = "farm" && curDelay = "5")
            GuiControl, MainB:, uiDelayEdit, 1
        else if (g_RunMode = "plan" && curDelay = "1")
            GuiControl, MainB:, uiDelayEdit, 5
        SetStatus((g_RunMode = "farm")
            ? "Mode: Farm Expert Random (Promo Drop). Click ""Refresh Target""."
            : "Mode: BattleTry Plan. Click ""Refresh & Plan"".", "9AA0A6")
        SetStateBadge("READY", "9AA0A6")
    }
return

OnInstChanged:
    Gui, MainB:Submit, NoHide
    if (uiInstDDL != g_TargetInstance) {
        g_TargetInstance := uiInstDDL
        g_LastPushedHex := ""
        g_FarmCachedTapY := 0
        if (!g_Running)
            MB_HideOverlay()
        InvalidatePlan((g_RunMode = "farm")
            ? "Target instance changed. Click ""Refresh Target"" to reload."
            : "Target instance changed. Click ""Refresh & Plan"" to reload.")
        SetStatus("Target changed to " . g_TargetInstance . ". Refreshing required.", "9AA0A6")
        SetStateBadge("READY", "9AA0A6")
    }
return

OnSpeed3xChanged:
    Gui, MainB:Submit, NoHide
    g_EnableSpeed3x := (uiChkSpeed3x ? true : false)
    SaveToolPrefs()
    MB_SyncHudButtons()
    if (g_RunMode = "farm") {
        UpdateFarmSummaryChips(g_FarmConfig, g_FarmWins, GetFarmTargetWins(), g_FarmAvgSec, g_FarmRph)
        MB_RefreshFarmHudMetrics()
    }
    SetStatus(g_EnableSpeed3x ? "3x speed enabled (Ctrl+3)." : "3x speed disabled (1x).", "9AA0A6")
return

OnAutoClaimGiftsChanged:
    Gui, MainB:Submit, NoHide
    g_AutoClaimGifts := (uiChkAutoClaimGifts ? true : false)
    if (!g_AutoClaimGifts)
        GuiControl, MainB:Disable, uiAutoClaimEveryEdit
    else if (!g_Running)
        GuiControl, MainB:Enable, uiAutoClaimEveryEdit
    SaveToolPrefs()
    SetStatus(g_AutoClaimGifts ? ("Auto-claim Gifts enabled (startup + every " . GetAutoClaimGiftEvery() . " wins).") : "Auto-claim Gifts disabled.", "9AA0A6")
return

OnAutoClaimEveryChanged:
    Gui, MainB:Submit, NoHide
    val := Trim(uiAutoClaimEveryEdit)
    if (RegExMatch(val, "^\d+$") && (val + 0) >= 1) {
        g_AutoClaimGiftEvery := val + 0
        SaveToolPrefs()
    }
return

OnFilterChanged:
    Gui, MainB:Submit, NoHide
    if ((g_HasPlan || IsObject(g_FarmConfig)) && g_PlanFingerprint != CurrentPlanFingerprint()) {
        InvalidatePlan((g_RunMode = "farm")
            ? "Options changed. Click ""Refresh Target"" to re-evaluate the best skeleton."
            : "Options changed. Click ""Refresh & Plan"" to rebuild the plan.")
        SetStatus("Options changed. Refreshing required.", "9AA0A6")
        SetStateBadge("READY", "9AA0A6")
    }
return

SafeFileDelete(path) {
    if (path != "" && FileExist(path)) {
        try {
            FileDelete, %path%
        }
    }
}

SafeRemoveDir(path) {
    if (path != "" && FileExist(path)) {
        try {
            FileRemoveDir, %path%, 1
        }
    }
}

ExecCapture(cmd) {
    static seq := 0
    seq++
    pid := DllCall("GetCurrentProcessId")
    outFile := A_Temp . "\mb_out_" . pid . "_" . seq . ".txt"
    errFile := A_Temp . "\mb_err_" . pid . "_" . seq . ".txt"
    fullCmd := ComSpec . " /c """ . cmd . " > """ . outFile . """ 2> """ . errFile . """"""
    RunWait, %fullCmd%, , Hide UseErrorLevel
    ec := (ErrorLevel = "ERROR") ? -1 : (ErrorLevel + 0)
    out := ""
    err := ""
    if (FileExist(outFile))
        FileRead, out, *P65001 %outFile%
    if (FileExist(errFile))
        FileRead, err, *P65001 %errFile%
    SafeFileDelete(outFile)
    SafeFileDelete(errFile)
    return {exitCode: ec, stdout: out, stderr: err}
}

ResolveInstanceSerial(instName, forceRefresh := false) {
    global g_MuMuMgr, g_AdbExe, g_InstanceSerials
    if (!forceRefresh && g_InstanceSerials.HasKey(instName) && g_InstanceSerials[instName] != "") {
        serial := g_InstanceSerials[instName]
        if (RegExMatch(serial, "^[^:]+:\d+$")) {
            ExecCapture("""" . g_AdbExe . """ connect " . serial)
            return serial
        }
    }
    if (g_MuMuMgr = "" || !FileExist(g_MuMuMgr))
        return ""
    mgrEsc := StrReplace(g_MuMuMgr, "'", "''")
    instEsc := StrReplace(instName, "'", "''")
    ps := "[Console]::OutputEncoding=[System.Text.Encoding]::UTF8; "
        . "$j = & '" . mgrEsc . "' info -v all | ConvertFrom-Json; "
        . "$items = @(); "
        . "if ($j.PSObject.Properties['name'] -and $j.name) { $items += $j } "
        . "else { foreach ($p in $j.PSObject.Properties) { if ($p.Value -and $p.Value.name) { $items += $p.Value } } }; "
        . "foreach ($v in $items) { "
        . "if ($v.name -eq '" . instEsc . "') { "
        . "$ip = if ($v.adb_host_ip) { [string]$v.adb_host_ip } else { '' }; "
        . "$pt = if ($v.adb_port) { [int]$v.adb_port } else { 0 }; "
        . "if ($ip -and $pt -gt 0) { Write-Output ($ip + ':' + $pt); exit 0 } else { exit 2 } } }; exit 1"
    cmd := "powershell -NoProfile -ExecutionPolicy Bypass -Command """ . ps . """"
    res := ExecCapture(cmd)
    serial := Trim(StrReplace(res.stdout, "`r"), "`n ")
    if (res.exitCode != 0 || serial = "" || serial = ":" || !RegExMatch(serial, "^[^:]+:\d+$"))
        return ""
    g_InstanceSerials[instName] := serial
    ExecCapture("""" . g_AdbExe . """ connect " . serial)
    return serial
}

AdbShell(serial, shellCmd) {
    global g_AdbExe
    return ExecCapture("""" . g_AdbExe . """ -s " . serial . " shell """ . StrReplace(shellCmd, """", "\""") . """")
}

AdbPushFile(serial, localPath, remotePath) {
    global g_AdbExe
    if (!FileExist(localPath))
        return {exitCode: -1, stdout: "", stderr: "local file missing: " . localPath}
    return ExecCapture("""" . g_AdbExe . """ -s " . serial . " push """ . localPath . """ """ . remotePath . """")
}

AdbPullFile(serial, remotePath, localPath) {
    global g_AdbExe
    res := ExecCapture("""" . g_AdbExe . """ -s " . serial . " pull """ . remotePath . """ """ . localPath . """")
    if (res.exitCode != 0) {
        SafeFileDelete(localPath)
        return res
    }
    if (!FileExist(localPath)) {
        res.exitCode := -1
        res.stderr := "pulled file missing: " . localPath
        return res
    }
    FileGetSize, sz, %localPath%
    if ((sz + 0) <= 0) {
        SafeFileDelete(localPath)
        res.exitCode := -1
        res.stderr := "pulled file is empty: " . remotePath
    }
    return res
}

AdbEnsureRootAndHelper(serial) {
    global g_AdbExe, g_HelperBin, g_HelperVerified
    if (!FileExist(g_HelperBin)) {
        SetStatus("Missing helper binary: " . g_HelperBin, "E06C75")
        return false
    }
    FileGetSize, localSz, %g_HelperBin%
    if ((localSz + 0) <= 0) {
        SetStatus("Helper binary is empty: " . g_HelperBin, "E06C75")
        return false
    }
    cacheKey := serial . "|" . localSz
    if (g_HelperVerified.HasKey(cacheKey))
        return true

    chk := AdbShell(serial, "id -u; stat -c '%s' /data/ptcgp/main-battle-helper 2>/dev/null || echo 0")
    if (chk.exitCode != 0) {
        SetStatus("ADB shell failed on " . serial . ": " . chk.stderr, "E06C75")
        return false
    }
    lines := StrSplit(Trim(StrReplace(chk.stdout, "`r"), "`n "), "`n")
    uid := (lines.Length() >= 1) ? Trim(lines[1]) : ""
    remoteSz := (lines.Length() >= 2) ? Trim(lines[2]) : "0"
    if (uid != "0") {
        SetStatus("Requesting ADB root on " . serial . "...", "7AA2F7")
        ExecCapture("""" . g_AdbExe . """ -s " . serial . " root")
        chk2 := {exitCode: -1, stdout: "", stderr: ""}
        Loop, 6 {
            Sleep, 1000
            ExecCapture("""" . g_AdbExe . """ connect " . serial)
            chk2 := AdbShell(serial, "id -u; stat -c '%s' /data/ptcgp/main-battle-helper 2>/dev/null || echo 0")
            lines2 := StrSplit(Trim(StrReplace(chk2.stdout, "`r"), "`n "), "`n")
            uid := (lines2.Length() >= 1) ? Trim(lines2[1]) : ""
            remoteSz := (lines2.Length() >= 2) ? Trim(lines2[2]) : "0"
            if (chk2.exitCode = 0 && uid = "0")
                break
        }
        if (chk2.exitCode != 0) {
            SetStatus("ADB offline after root on " . serial . " (retry in a moment).", "E06C75")
            return false
        }
        if (uid != "0") {
            SetStatus("ADB root required on " . serial . " (enable Root in MuMu settings).", "E06C75")
            return false
        }
    }

    if (remoteSz != (localSz . "")) {
        SetStatus("Pushing main-battle-helper to " . serial . "...", "7AA2F7")
        mk := AdbShell(serial, "mkdir -p /data/ptcgp")
        if (mk.exitCode != 0) {
            SetStatus("Failed to create /data/ptcgp: " . mk.stderr, "E06C75")
            return false
        }
        p := AdbPushFile(serial, g_HelperBin, "/sdcard/main-battle-helper.new.tmp")
        if (p.exitCode != 0) {
            SetStatus("Failed to push helper: " . p.stderr, "E06C75")
            return false
        }
        inst := AdbShell(serial, "cp /sdcard/main-battle-helper.new.tmp /data/ptcgp/main-battle-helper.new.tmp && chmod 755 /data/ptcgp/main-battle-helper.new.tmp && mv -f /data/ptcgp/main-battle-helper.new.tmp /data/ptcgp/main-battle-helper && rm -f /sdcard/main-battle-helper.new.tmp")
        if (inst.exitCode != 0) {
            AdbShell(serial, "rm -f /sdcard/main-battle-helper.new.tmp /data/ptcgp/main-battle-helper.new.tmp")
            SetStatus("Failed to install helper atomically: " . inst.stderr, "E06C75")
            return false
        }
        ver := AdbShell(serial, "stat -c '%s' /data/ptcgp/main-battle-helper 2>/dev/null || echo 0")
        verSz := Trim(StrReplace(ver.stdout, "`r"), "`n ")
        if (verSz != (localSz . "")) {
            SetStatus("Helper size mismatch after push (" . verSz . " vs " . localSz . ").", "E06C75")
            return false
        }
    }
    g_HelperVerified[cacheKey] := 1
    return true
}

CatalogMatchesDevice(serial, catPath, metaPath) {
    if (!FileExist(catPath) || !FileExist(metaPath))
        return false
    FileGetSize, catSz, %catPath%
    FileGetSize, metaSz, %metaPath%
    if ((catSz + 0) <= 100 || (metaSz + 0) <= 100)
        return false
    FileRead, catText, *P65001 %catPath%
    if (catText = "")
        return false
    res := AdbShell(serial, "pm path jp.pokemon.pokemontcgp; ls /data/media/0/Android/data/jp.pokemon.pokemontcgp/files/Sharin.Resources/Default/index/*/*.aladin 2>/dev/null | sort")
    if (res.exitCode != 0)
        return false
    apkPath := ""
    aladinCount := 0
    Loop, Parse, % res.stdout, `n, `r
    {
        line := Trim(A_LoopField)
        if (line = "")
            continue
        if (SubStr(line, 1, 8) = "package:") {
            cand := SubStr(line, 9)
            if (RegExMatch(cand, "i)(^|/)base\.apk$"))
                apkPath := cand
            else if (apkPath = "")
                apkPath := cand
        } else if (InStr(line, ".aladin")) {
            aladinCount++
            if (!InStr(catText, line))
                return false
        }
    }
    if (apkPath = "" || aladinCount = 0)
        return false
    if (!InStr(catText, """apkPath"": """ . apkPath . """"))
        return false
    return true
}

LoadCatalogUiAndTitles(catPath) {
    global g_UiDiffLabels, g_BattleAllTitles
    g_UiDiffLabels := {}
    g_BattleAllTitles := {}
    if (!FileExist(catPath))
        return
    catEsc := StrReplace(catPath, "'", "''")
    ps := "[Console]::OutputEncoding=[System.Text.Encoding]::UTF8; "
        . "$c = Get-Content -Raw -Encoding UTF8 '" . catEsc . "' | ConvertFrom-Json; "
        . "if ($c.uiLabels -and $c.uiLabels.difficulties) { "
        . "  foreach ($p in $c.uiLabels.difficulties.PSObject.Properties) { "
        . "    $tier = $p.Name; "
        . "    if ($p.Value) { foreach ($lp in $p.Value.PSObject.Properties) { if ($lp.Value) { Write-Output ('DIFF|' + $tier + '|' + ($lp.Value -replace '[|\r\n]',' ')) } } } "
        . "  } "
        . "}; "
        . "foreach ($gl in @($c.stepUpGroups, $c.randomGroups)) { "
        . "  if ($gl) { foreach ($g in $gl) { if ($g.battles) { foreach ($b in $g.battles) { "
        . "    if ($b.titles) { foreach ($tp in $b.titles.PSObject.Properties) { if ($tp.Value) { Write-Output ('TITLE|' + $b.battleId + '|' + ($tp.Value -replace '[|\r\n]',' ')) } } } "
        . "  } } } } "
        . "}"
    cmd := "powershell -NoProfile -ExecutionPolicy Bypass -Command """ . ps . """"
    res := ExecCapture(cmd)
    Loop, Parse, % res.stdout, `n, `r
    {
        line := Trim(A_LoopField)
        if (line = "")
            continue
        parts := StrSplit(line, "|")
        if (parts[1] = "DIFF" && parts.Length() >= 3) {
            tier := parts[2] . ""
            lbl := Trim(parts[3])
            if (lbl != "") {
                if (!g_UiDiffLabels.HasKey(tier))
                    g_UiDiffLabels[tier] := []
                g_UiDiffLabels[tier].Push(lbl)
            }
        } else if (parts[1] = "TITLE" && parts.Length() >= 3) {
            bid := Trim(parts[2])
            t := Trim(parts[3])
            if (bid != "" && t != "") {
                if (!g_BattleAllTitles.HasKey(bid))
                    g_BattleAllTitles[bid] := []
                g_BattleAllTitles[bid].Push(t)
            }
        }
    }
}

GetTitleCandidates(battleId, fallbackTitle) {
    global g_BattleAllTitles
    out := []
    seen := {}
    if (fallbackTitle != "") {
        out.Push(fallbackTitle)
        seen[SB_NormOcrText(fallbackTitle)] := 1
    }
    if (g_BattleAllTitles.HasKey(battleId)) {
        for _, t in g_BattleAllTitles[battleId] {
            nk := SB_NormOcrText(t)
            if (nk != "" && !seen.HasKey(nk)) {
                out.Push(t)
                seen[nk] := 1
            }
        }
    }
    return out
}

EnsureCatalogAndStatus(ByRef catPath, ByRef metaPath, ByRef statusPath, useCachedStatus := false) {
    global g_DataDir, g_RunsDir, g_TargetInstance, g_TargetSerial, g_ClientLocale
    g_TargetSerial := ResolveInstanceSerial(g_TargetInstance, true)
    if (g_TargetSerial = "") {
        SetStatus("Could not find running MuMu instance '" . g_TargetInstance . "'. Is it started?", "E06C75")
        return false
    }
    if (!AdbEnsureRootAndHelper(g_TargetSerial))
        return false

    g_ClientLocale := DetectClientLocale(g_TargetSerial)
    FileCreateDir, %g_DataDir%
    FileCreateDir, %g_RunsDir%
    safeInst := SanitizeFilename(g_TargetInstance)
    catPath := g_DataDir . "\battles_full.json"
    metaPath := g_DataDir . "\card_meta.json"
    statusPath := g_DataDir . "\status_" . safeInst . ".json"

    if (!CatalogMatchesDevice(g_TargetSerial, catPath, metaPath)) {
        SetStatus("Exporting battle catalog & card metadata from " . g_TargetInstance . "...", "7AA2F7")
        r1 := AdbShell(g_TargetSerial, "/data/ptcgp/main-battle-helper battle-catalog --out /data/ptcgp/battles_full.json --card-meta /data/ptcgp/card_meta.json")
        if (r1.exitCode != 0) {
            SetStatus("battle-catalog failed: " . r1.stderr . " " . r1.stdout, "E06C75")
            return false
        }
        p1 := AdbPullFile(g_TargetSerial, "/data/ptcgp/battles_full.json", catPath)
        if (p1.exitCode != 0) {
            SetStatus("Failed to pull battles_full.json: " . p1.stderr, "E06C75")
            return false
        }
        p2 := AdbPullFile(g_TargetSerial, "/data/ptcgp/card_meta.json", metaPath)
        if (p2.exitCode != 0) {
            SetStatus("Failed to pull card_meta.json: " . p2.stderr, "E06C75")
            return false
        }
    }
    LoadCatalogUiAndTitles(catPath)

    if (useCachedStatus && FileExist(statusPath)) {
        FileGetSize, stSz, %statusPath%
        if ((stSz + 0) > 500)
            return true
    }

    SetStatus("Scanning live RAM on " . g_TargetInstance . " (15s)...", "7AA2F7")
    r2 := AdbShell(g_TargetSerial, "/data/ptcgp/main-battle-helper battle-status --out /data/ptcgp/main_status.json")
    if (r2.exitCode != 0) {
        SetStatus("battle-status failed: " . r2.stderr . " " . r2.stdout, "E06C75")
        return false
    }
    p3 := AdbPullFile(g_TargetSerial, "/data/ptcgp/main_status.json", statusPath)
    if (p3.exitCode != 0) {
        SetStatus("Failed to pull main_status.json: " . p3.stderr, "E06C75")
        return false
    }
    return true
}

ResolveExpertRandomFarmConfig(catPath, statusPath, onlyOwned) {
    global g_SkelDir, g_OwnedJson
    if (!FileExist(catPath) || !FileExist(statusPath))
        return ""
    pid := DllCall("GetCurrentProcessId")
    psFile := A_Temp . "\mb_farm_resolve_" . pid . ".ps1"
    SafeFileDelete(psFile)
    catEsc := StrReplace(catPath, "'", "''")
    stEsc := StrReplace(statusPath, "'", "''")
    skEsc := StrReplace(g_SkelDir, "'", "''")
    ownEsc := (g_OwnedJson != "" && FileExist(g_OwnedJson)) ? StrReplace(g_OwnedJson, "'", "''") : ""
    onlyFlag := onlyOwned ? "$true" : "$false"

    ps := "[Console]::OutputEncoding = [System.Text.Encoding]::UTF8`n"
        . "$catPath = '" . catEsc . "'`n"
        . "$statusPath = '" . stEsc . "'`n"
        . "$skelDir = '" . skEsc . "'`n"
        . "$ownedFallback = '" . ownEsc . "'`n"
        . "$onlyOwned = " . onlyFlag . "`n"
        . "$nowUtc = [DateTime]::UtcNow.ToString('yyyyMMddHHmmss')`n"
        . "$cat = Get-Content -Raw -Encoding UTF8 $catPath | ConvertFrom-Json`n"
        . "$cands = @()`n"
        . "if ($cat.randomGroups) {`n"
        . "  foreach ($g in $cat.randomGroups) {`n"
        . "    if (-not $g.battles) { continue }`n"
        . "    $camp = $g.campaign`n"
        . "    $campActive = ($camp -and $camp.openAt -and $camp.closeAt -and ($nowUtc -ge [string]$camp.openAt) -and ($nowUtc -lt [string]$camp.closeAt))`n"
        . "    $grpActive = ($g.openAt -and $g.closeAt -and ($nowUtc -ge [string]$g.openAt) -and ($nowUtc -lt [string]$g.closeAt))`n"
        . "    foreach ($b in $g.battles) {`n"
        . "      if ([int]$b.difficulty -ne 4) { continue }`n"
        . "      $dr = $null; $bestPm = -1`n"
        . "      if ($b.dropRewards) { foreach ($d in $b.dropRewards) { if ([int]$d.probabilityPerMil -gt $bestPm) { $bestPm = [int]$d.probabilityPerMil; $dr = $d } } }`n"
        . "      $title = if ($b.titles -and $b.titles.en_US) { [string]$b.titles.en_US } elseif ($b.difficultyLabel) { 'Random Battle (' + $b.difficultyLabel + ')' } else { [string]$b.battleId }`n"
        . "      $cands += [pscustomobject]@{`n"
        . "        battleId = [string]$b.battleId`n"
        . "        groupId = [string]$g.groupId`n"
        . "        title = $title`n"
        . "        campId = if ($camp -and $camp.campaignId) { [string]$camp.campaignId } else { '' }`n"
        . "        campOpen = if ($camp -and $camp.openAt) { [string]$camp.openAt } else { '' }`n"
        . "        campClose = if ($camp -and $camp.closeAt) { [string]$camp.closeAt } else { '' }`n"
        . "        campActive = [bool]$campActive`n"
        . "        grpActive = [bool]$grpActive`n"
        . "        grpClose = if ($g.closeAt) { [string]$g.closeAt } else { '' }`n"
        . "        dropItem = if ($dr -and $dr.itemId) { [string]$dr.itemId } else { '' }`n"
        . "        dropAmt = if ($dr -and $dr.amount) { [int]$dr.amount } else { 0 }`n"
        . "        dropPm = if ($bestPm -gt 0) { $bestPm } else { 0 }`n"
        . "        dropLabel = if ($dr -and $dr.label) { [string]$dr.label } else { '' }`n"
        . "      }`n"
        . "    }`n"
        . "  }`n"
        . "}`n"
        . "$selBattle = $cands | Sort-Object @{Expression={$_.campActive};Descending=$true}, @{Expression={$_.grpActive};Descending=$true}, @{Expression={$_.dropPm};Descending=$true}, @{Expression={$_.grpClose};Descending=$true} | Select-Object -First 1`n"
        . "$st = Get-Content -Raw -Encoding UTF8 $statusPath | ConvertFrom-Json`n"
        . "$owned = @{}`n"
        . "if ($st.ownedCards) { foreach ($p in $st.ownedCards.PSObject.Properties) { $owned[$p.Name] = [int]$p.Value } }`n"
        . "if ($owned.Count -eq 0 -and $ownedFallback -and (Test-Path -LiteralPath $ownedFallback)) {`n"
        . "  $fb = Get-Content -Raw -Encoding UTF8 $ownedFallback | ConvertFrom-Json`n"
        . "  if ($fb.ownedCards) { foreach ($p in $fb.ownedCards.PSObject.Properties) { $owned[$p.Name] = [int]$p.Value } }`n"
        . "  elseif ($fb -is [System.Collections.IDictionary]) { foreach ($k in $fb.Keys) { $owned[$k] = [int]$fb[$k] } }`n"
        . "  else { foreach ($p in $fb.PSObject.Properties) { if ($p.Value -is [int] -or $p.Value -is [long]) { $owned[$p.Name] = [int]$p.Value } } }`n"
        . "}`n"
        . "$skels = @()`n"
        . "Get-ChildItem -LiteralPath $skelDir -Filter '*.json' -File | ForEach-Object {`n"
        . "  $sk = Get-Content -Raw -Encoding UTF8 $_.FullName | ConvertFrom-Json`n"
        . "  if (-not $sk.hexFile) { return }`n"
        . "  $hf = [string]$sk.hexFile`n"
        . "  $hp = if ([System.IO.Path]::IsPathRooted($hf)) { $hf } else { Join-Path $skelDir $hf }`n"
        . "  if (-not (Test-Path -LiteralPath $hp)) { return }`n"
        . "  $need = @{}`n"
        . "  if ($sk.p1Cards) { foreach ($cid in $sk.p1Cards) { $c = [string]$cid; $need[$c] = if ($need.ContainsKey($c)) { $need[$c] + 1 } else { 1 } } }`n"
        . "  $miss = 0`n"
        . "  foreach ($k in $need.Keys) { $have = if ($owned.ContainsKey($k)) { $owned[$k] } else { 0 }; if ($have -lt $need[$k]) { $miss += ($need[$k] - $have) } }`n"
        . "  $skels += [pscustomobject]@{`n"
        . "    name = if ($sk.name) { [string]$sk.name } else { $_.BaseName }`n"
        . "    hexPath = $hp`n"
        . "    actionCount = if ($null -ne $sk.actionCount) { [int]$sk.actionCount } else { 9999 }`n"
        . "    priority = if ($null -ne $sk.priority) { [int]$sk.priority } else { 0 }`n"
        . "    missing = $miss`n"
        . "  }`n"
        . "}`n"
        . "$selSkel = $null`n"
        . "if ($skels.Count -gt 0) {`n"
        . "  if ($onlyOwned) {`n"
        . "    $okSkels = @($skels | Where-Object { $_.missing -eq 0 })`n"
        . "    if ($okSkels.Count -gt 0) {`n"
        . "      $selSkel = $okSkels | Sort-Object @{Expression={$_.priority};Descending=$true}, @{Expression={$_.actionCount};Descending=$false}, @{Expression={$_.name};Descending=$false} | Select-Object -First 1`n"
        . "    } else {`n"
        . "      $selSkel = $skels | Sort-Object @{Expression={$_.missing};Descending=$false}, @{Expression={$_.priority};Descending=$true}, @{Expression={$_.actionCount};Descending=$false} | Select-Object -First 1`n"
        . "    }`n"
        . "  } else {`n"
        . "    $selSkel = $skels | Sort-Object @{Expression={$_.actionCount};Descending=$false}, @{Expression={$_.priority};Descending=$true}, @{Expression={$_.name};Descending=$false} | Select-Object -First 1`n"
        . "  }`n"
        . "}`n"
        . "if ($selBattle) {`n"
        . "  Write-Output ('BATTLE_ID=' + $selBattle.battleId)`n"
        . "  Write-Output ('GROUP_ID=' + $selBattle.groupId)`n"
        . "  Write-Output ('TITLE=' + ($selBattle.title -replace '[\r\n]',' '))`n"
        . "  Write-Output ('CAMPAIGN_ID=' + $selBattle.campId)`n"
        . "  Write-Output ('CAMPAIGN_OPEN=' + $selBattle.campOpen)`n"
        . "  Write-Output ('CAMPAIGN_CLOSE=' + $selBattle.campClose)`n"
        . "  Write-Output ('CAMPAIGN_ACTIVE=' + ($(if ($selBattle.campActive) { '1' } else { '0' })))`n"
        . "  Write-Output ('DROP_ITEM=' + $selBattle.dropItem)`n"
        . "  Write-Output ('DROP_AMT=' + $selBattle.dropAmt)`n"
        . "  Write-Output ('DROP_PCT=' + [Math]::Round($selBattle.dropPm / 10.0, 1))`n"
        . "  Write-Output ('DROP_LABEL=' + ($selBattle.dropLabel -replace '[\r\n]',' '))`n"
        . "}`n"
        . "if ($selSkel) {`n"
        . "  Write-Output ('SKEL_NAME=' + ($selSkel.name -replace '[\r\n]',' '))`n"
        . "  Write-Output ('SKEL_HEX=' + $selSkel.hexPath)`n"
        . "  Write-Output ('SKEL_ACTIONS=' + $selSkel.actionCount)`n"
        . "  Write-Output ('SKEL_PRIO=' + $selSkel.priority)`n"
        . "  Write-Output ('SKEL_MISSING=' + $selSkel.missing)`n"
        . "}`n"
        . "Write-Output ('OWNED_COUNT=' + $owned.Count)`n"

    FileAppend, %ps%, %psFile%, UTF-8
    res := ExecCapture("powershell -NoProfile -ExecutionPolicy Bypass -File """ . psFile . """")
    SafeFileDelete(psFile)
    if (res.exitCode != 0)
        return ""

    cfg := {battleId: "", groupId: "", title: "", diff: "Expert"
        , campaignId: "", campaignOpen: "", campaignClose: "", campaignActive: false
        , dropItem: "", dropAmt: 0, dropPct: 0, dropLabel: ""
        , skelName: "", skelHex: "", skelActions: 0, skelPrio: 0, skelMissing: 0
        , ownedCount: 0}
    Loop, Parse, % res.stdout, `n, `r
    {
        line := Trim(A_LoopField)
        if (line = "")
            continue
        eq := InStr(line, "=")
        if (eq <= 1)
            continue
        k := SubStr(line, 1, eq - 1)
        v := SubStr(line, eq + 1)
        if (k = "BATTLE_ID")
            cfg.battleId := v
        else if (k = "GROUP_ID")
            cfg.groupId := v
        else if (k = "TITLE")
            cfg.title := v
        else if (k = "CAMPAIGN_ID")
            cfg.campaignId := v
        else if (k = "CAMPAIGN_OPEN")
            cfg.campaignOpen := v
        else if (k = "CAMPAIGN_CLOSE")
            cfg.campaignClose := v
        else if (k = "CAMPAIGN_ACTIVE")
            cfg.campaignActive := (v = "1")
        else if (k = "DROP_ITEM")
            cfg.dropItem := v
        else if (k = "DROP_AMT")
            cfg.dropAmt := v + 0
        else if (k = "DROP_PCT")
            cfg.dropPct := v + 0
        else if (k = "DROP_LABEL")
            cfg.dropLabel := v
        else if (k = "SKEL_NAME")
            cfg.skelName := v
        else if (k = "SKEL_HEX")
            cfg.skelHex := v
        else if (k = "SKEL_ACTIONS")
            cfg.skelActions := v + 0
        else if (k = "SKEL_PRIO")
            cfg.skelPrio := v + 0
        else if (k = "SKEL_MISSING")
            cfg.skelMissing := v + 0
        else if (k = "OWNED_COUNT")
            cfg.ownedCount := v + 0
    }
    return (cfg.battleId != "") ? cfg : ""
}

RefreshFarmTarget(useCachedStatus := false) {
    global g_TargetInstance, g_PlanFingerprint, g_FarmConfig, g_FarmRowColors, g_FarmEventHist
    global uiInstDDL, uiChkOwned

    GuiControl, MainB:Disable, uiBtnRefresh
    GuiControl, MainB:Disable, uiBtnStart
    GuiControl, MainB:Disable, uiBtnCapture
    try {
        Gui, MainB:Submit, NoHide
        g_TargetInstance := uiInstDDL
        catPath := "", metaPath := "", statusPath := ""
        if (!EnsureCatalogAndStatus(catPath, metaPath, statusPath, useCachedStatus))
            return false

        srcTag := (useCachedStatus && FileExist(statusPath)) ? "cached status" : "live RAM"
        SetStatus("Resolving active Expert Random promo drop (" . srcTag . ")...", "7AA2F7")
        cfg := ResolveExpertRandomFarmConfig(catPath, statusPath, uiChkOwned ? true : false)
        if (!IsObject(cfg)) {
            SetStatus("No Expert Random Battle found in battles_full.json.", "E06C75")
            return false
        }
        g_FarmConfig := cfg
        g_FarmEventHist := LoadFarmHistory(MB_GetFarmEventKey(cfg), g_TargetInstance)
        g_PlanFingerprint := CurrentPlanFingerprint()
        g_FarmRowColors := {}
        Gui, MainB:Default
        LV_Delete()

        targetWins := GetFarmTargetWins()
        UpdateFarmSummaryChips(cfg, 0, targetWins, 0, 0)

        campText := cfg.campaignActive
            ? (cfg.dropPct . "% promo drop (" . cfg.dropItem . ") until " . FormatUtcCompact(cfg.campaignClose))
            : ("Campaign inactive" . (cfg.campaignClose != "" ? (" (ended " . FormatUtcCompact(cfg.campaignClose) . ")") : ""))
        if (cfg.skelName = "") {
            UpdateFarmLiveRow("WARN", cfg.title, "(none)", "No valid skeleton found", 0xE06C75)
            GuiControl, MainB:+cE06C75, uiHintText
            GuiControl, MainB:, uiHintText, No valid skeleton available in skeletons/. Capture one first.
            SetStatus("No valid skeleton found for " . cfg.title, "E06C75")
            SetStateBadge("ERROR", "E06C75")
            return false
        }
        if (uiChkOwned && cfg.skelMissing > 0) {
            UpdateFarmLiveRow("WARN", cfg.title, cfg.skelName, "Missing " . cfg.skelMissing . " card(s)", 0xE06C75)
            GuiControl, MainB:+cE06C75, uiHintText
            GuiControl, MainB:, uiHintText, % "No 100%-owned skeleton found (closest missing " . cfg.skelMissing . "). Capture one or uncheck 'Only cards owned by Main'."
            SetStatus("Missing " . cfg.skelMissing . " card(s) for " . cfg.skelName . ".", "E06C75")
            SetStateBadge("ERROR", "E06C75")
            return false
        }

        tagStr := cfg.campaignActive ? "READY" : "WARN"
        tagCol := cfg.campaignActive ? 0x6CC644 : 0xE5C07B
        detail := cfg.skelActions . " actions | " . (cfg.campaignActive ? (cfg.dropPct . "% promo") : "campaign off")
        UpdateFarmLiveRow(tagStr, cfg.title, cfg.skelName, detail, tagCol)
        UpdateFarmDustRow(cfg, 0, 0, targetWins)
        UpdateFarmHistRow(cfg, g_FarmEventHist)

        hintColor := cfg.campaignActive ? "6CC644" : "E5C07B"
        GuiControl, MainB:+c%hintColor%, uiHintText
        GuiControl, MainB:, uiHintText, % cfg.title . " [" . cfg.skelName . ", " . cfg.skelActions . " actions] | " . campText
        SetStatus("Farm ready (" . srcTag . "): " . cfg.battleId . " | " . cfg.skelName . " | " . campText, cfg.campaignActive ? "6CC644" : "E5C07B")
        SetStateBadge(cfg.campaignActive ? "READY" : "INACTIVE", cfg.campaignActive ? "6CC644" : "E5C07B")
        return true
    } catch e {
        SetStatus("Unexpected error: " . (IsObject(e) ? e.Message : e), "E06C75")
        return false
    } finally {
        GuiControl, MainB:Enable, uiBtnRefresh
        GuiControl, MainB:Enable, uiBtnStart
        GuiControl, MainB:Enable, uiBtnCapture
    }
}

RefreshAndPlan() {
    global g_AdbExe, g_PlannerExe, g_DataDir, g_SkelDir, g_RunsDir, g_OwnedJson
    global g_TargetInstance, g_TargetSerial, g_ClientLocale, g_PlanFingerprint
    global uiInstDDL, uiChkOwned

    GuiControl, MainB:Disable, uiBtnRefresh
    GuiControl, MainB:Disable, uiBtnStart
    GuiControl, MainB:Disable, uiBtnCapture
    try {
        Gui, MainB:Submit, NoHide
        g_TargetInstance := uiInstDDL
        if (!FileExist(g_PlannerExe)) {
            SetStatus("Missing planner binary: " . g_PlannerExe, "E06C75")
            return false
        }
        catPath := "", metaPath := "", statusPath := ""
        if (!EnsureCatalogAndStatus(catPath, metaPath, statusPath))
            return false
        safeInst := SanitizeFilename(g_TargetInstance)

        cats := GetSelectedCategories()
        if (cats = "") {
            SetStatus("Select at least one category (Step-Up or Random).", "E06C75")
            return false
        }

        onlyOwnedArg := uiChkOwned ? "true" : "false"
        ownedArg := (uiChkOwned && g_OwnedJson != "" && FileExist(g_OwnedJson)) ? (" --owned """ . g_OwnedJson . """") : ""
        runDir := g_RunsDir . "\" . safeInst
        SafeRemoveDir(runDir)
        FileCreateDir, %runDir%

        SetStatus("Computing minimal BattleTry plan...", "7AA2F7")
        planCmd := """" . g_PlannerExe . """ plan"
            . " --catalog """ . catPath . """"
            . " --status """ . statusPath . """"
            . " --card-meta """ . metaPath . """"
            . ownedArg
            . " --skeletons """ . g_SkelDir . """"
            . " --out-dir """ . runDir . """"
            . " --categories " . cats
            . " --only-owned=" . onlyOwnedArg
        rp := ExecCapture(planCmd)
        if (rp.exitCode != 0) {
            SetStatus("Planner failed: " . rp.stderr . " " . rp.stdout, "E06C75")
            return false
        }

        planPath := runDir . "\plan.json"
        PopulatePlanList(planPath)
        g_PlanFingerprint := CurrentPlanFingerprint()
        return true
    } catch e {
        SetStatus("Unexpected error: " . (IsObject(e) ? e.Message : e), "E06C75")
        return false
    } finally {
        GuiControl, MainB:Enable, uiBtnRefresh
        GuiControl, MainB:Enable, uiBtnStart
        GuiControl, MainB:Enable, uiBtnCapture
    }
}

PopulatePlanList(planPath) {
    global g_PlanRuns, g_TargetInstance, g_mbLVHwnd
    global g_LastOwnedCnt, g_LastTotalRuns, g_LastUncoveredCnt, g_HasPlan
    g_PlanRuns := []

    Gui, MainB:Default
    LV_Delete()

    planDir := ""
    SplitPath, planPath, , planDir
    tsvPath := planDir . "\plan_summary.tsv"
    tsvData := ""
    if (FileExist(tsvPath)) {
        FileRead, tsvData, *P65001 %tsvPath%
        sep := "`t"
    } else {
        planEsc := StrReplace(planPath, "'", "''")
        ps := "[Console]::OutputEncoding=[System.Text.Encoding]::UTF8; "
            . "$p = Get-Content -Raw -Encoding UTF8 '" . planEsc . "' | ConvertFrom-Json; "
            . "$uc = if ($p.uncoveredTries) { @($p.uncoveredTries).Count } else { 0 }; "
            . "$oc = if ($p.ownedCardCount) { [int]$p.ownedCardCount } else { 0 }; "
            . "$hints = if ($p.missingSkeletonHints) { ($p.missingSkeletonHints -join '; ') } else { '' }; "
            . "Write-Output ('META|' + $p.totalRuns + '|' + $uc + '|' + $oc + '|' + $hints); "
            . "foreach ($r in $p.runs) { $t = ($r.coversDesc -join ', '); Write-Output ('RUN|' + $r.index + '|' + $r.kind + '|' + $r.difficulty + '|' + $r.battleId + '|' + $r.title + '|' + $r.skeletonName + '|' + $r.hexPath + '|' + $t) }"
        res := ExecCapture("powershell -NoProfile -ExecutionPolicy Bypass -Command """ . ps . """")
        tsvData := res.stdout
        sep := "|"
    }
    totalRuns := 0
    uncCnt := 0
    ownedCnt := 0
    hintsStr := ""
    rowColors := {}
    Loop, Parse, % tsvData, `n, `r
    {
        line := Trim(A_LoopField, "`r`n")
        if (line = "")
            continue
        parts := StrSplit(line, sep)
        if (parts[1] = "META") {
            totalRuns := parts[2] + 0
            uncCnt := parts[3] + 0
            ownedCnt := (parts.Length() >= 4) ? (parts[4] + 0) : 0
            hintsStr := (parts.Length() >= 5) ? parts[5] : ""
        } else if (parts[1] = "RUN" && parts.Length() >= 9) {
            obj := {index: parts[2] + 0, kind: parts[3], diff: parts[4], battleId: parts[5], title: parts[6], skel: parts[7], hexPath: parts[8], tasks: parts[9]}
            g_PlanRuns.Push(obj)
            rowIdx := LV_Add("", obj.index, obj.kind, obj.diff, obj.title, obj.skel, obj.tasks)
            catCol := (obj.kind = "stepup") ? 0xF7A27A : 0xF988B0
            diffCol := (obj.diff = "Expert") ? 0x7BC0E5 : 0xD0D0D0
            skelCol := RegExMatch(obj.skel, "^(Grass|Fire|Water|Lightning|Psychic|Fighting|Darkness|Metal) \(") ? 0x80DE4A : 0xC5D4F7
            rowColors[rowIdx] := {0: 0xA6A09A, 1: catCol, 2: diffCol, 3: 0xE8E8E8, 4: skelCol, 5: 0x7BC0E5}
        }
    }
    g_LastOwnedCnt := ownedCnt
    g_LastTotalRuns := totalRuns
    g_LastUncoveredCnt := uncCnt
    g_HasPlan := true

    Ui_SetListViewCellColors(g_mbLVHwnd, rowColors)
    Ui_FitListViewCols(g_mbLVHwnd, [32, 62, 78, 148, 145, 0], 6)
    UpdateSummaryChips(totalRuns, uncCnt, ownedCnt, true)

    if (hintsStr != "") {
        GuiControl, MainB:+cE5C07B, uiHintText
        GuiControl, MainB:, uiHintText, % "Missing skeleton hints: " . hintsStr
    } else if (totalRuns = 0 && uncCnt = 0) {
        GuiControl, MainB:+c6CC644, uiHintText
        GuiControl, MainB:, uiHintText, All selected BattleTry tasks are complete!
    } else {
        GuiControl, MainB:+c9AA0A6, uiHintText
        GuiControl, MainB:, uiHintText, Minimal run plan computed in topological unlock order.
    }

    ownedLabel := (ownedCnt > 0) ? (" | Owned: " . FormatIntComma(ownedCnt)) : ""
    statusCol := (uncCnt > 0) ? "E5C07B" : "6CC644"
    SetStatus("Plan ready for " . g_TargetInstance . ": " . totalRuns . " run(s), " . uncCnt . " uncovered" . ownedLabel, statusCol)
    SetStateBadge((totalRuns = 0 && uncCnt = 0) ? "ALL DONE" : "READY", statusCol)
}

;===============================================================================
; Screen capture, GDI+ pixel detectors & RapidOCR (540x960 portrait space)
;===============================================================================

GrabFastWindowBmp(instName) {
    rHwnd := MB_GetMuMuRenderHwnd(instName)
    if (!rHwnd)
        return 0
    VarSetCapacity(rect, 16, 0)
    if (!DllCall("GetClientRect", "Ptr", rHwnd, "Ptr", &rect))
        return 0
    w := NumGet(rect, 8, "Int")
    h := NumGet(rect, 12, "Int")
    if (w < 100 || h < 150)
        return 0

    hdc := DllCall("CreateCompatibleDC", "Ptr", 0, "Ptr")
    if (!hdc)
        return 0
    VarSetCapacity(bi, 40, 0)
    NumPut(40, bi, 0, "UInt")
    NumPut(w, bi, 4, "Int")
    NumPut(-h, bi, 8, "Int")
    NumPut(1, bi, 12, "UShort")
    NumPut(32, bi, 14, "UShort")
    NumPut(0, bi, 16, "UInt")
    hbm := DllCall("CreateDIBSection", "Ptr", hdc, "Ptr", &bi, "UInt", 0, "Ptr*", pBits := 0, "Ptr", 0, "UInt", 0, "Ptr")
    if (!hbm) {
        DllCall("DeleteDC", "Ptr", hdc)
        return 0
    }
    obm := DllCall("SelectObject", "Ptr", hdc, "Ptr", hbm, "Ptr")
    okPw := DllCall("PrintWindow", "Ptr", rHwnd, "Ptr", hdc, "UInt", 3) ; PW_CLIENTONLY | PW_RENDERFULLCONTENT
    pRaw := 0
    if (okPw)
        pRaw := Gdip_CreateBitmapFromHBITMAP(hbm)
    DllCall("SelectObject", "Ptr", hdc, "Ptr", obm)
    DllCall("DeleteObject", "Ptr", hbm)
    DllCall("DeleteDC", "Ptr", hdc)
    if (!pRaw)
        return 0

    ; Sanity check: if 5 spread samples are pure black, fall back to ADB screencap
    anyLit := false
    pts := [[w // 4, h // 4], [w // 2, h // 2], [(w * 3) // 4, (h * 3) // 4], [w // 2, h // 6], [w // 2, (h * 5) // 6]]
    for _, pt in pts {
        argb := Gdip_GetPixel(pRaw, pt[1], pt[2])
        if (((argb >> 16) & 0xFF) > 4 || ((argb >> 8) & 0xFF) > 4 || (argb & 0xFF) > 4) {
            anyLit := true
            break
        }
    }
    if (!anyLit) {
        Gdip_DisposeImage(pRaw)
        return 0
    }

    if (w = 540 && h = 960)
        return pRaw
    pScaled := Gdip_CreateBitmap(540, 960)
    if (!pScaled) {
        Gdip_DisposeImage(pRaw)
        return 0
    }
    pGfx := Gdip_GraphicsFromImage(pScaled)
    if (!pGfx) {
        Gdip_DisposeImage(pScaled)
        Gdip_DisposeImage(pRaw)
        return 0
    }
    Gdip_SetInterpolationMode(pGfx, 5) ; Bilinear
    Gdip_DrawImage(pGfx, pRaw, 0, 0, 540, 960)
    Gdip_DeleteGraphics(pGfx)
    Gdip_DisposeImage(pRaw)
    return pScaled
}

GrabFrameBmp(serial) {
    global g_TargetInstance, g_DataDir
    pFast := GrabFastWindowBmp(g_TargetInstance)
    if (pFast)
        return pFast
    shot := g_DataDir . "\_screen.png"
    if (GrabDeviceShot(serial, shot))
        return LoadShotBmp(shot)
    return 0
}

GrabDeviceShot(serial, outPath) {
    global g_AdbExe
    SafeFileDelete(outPath)
    fullCmd := ComSpec . " /c """"" . g_AdbExe . """ -s " . serial . " exec-out screencap -p > """ . outPath . """"""
    RunWait, %fullCmd%, , Hide UseErrorLevel
    if (FileExist(outPath)) {
        FileGetSize, sz, %outPath%
        if ((sz + 0) >= 1000)
            return true
        SafeFileDelete(outPath)
    }
    AdbShell(serial, "screencap -p /sdcard/mb_ocr.png")
    pull := AdbPullFile(serial, "/sdcard/mb_ocr.png", outPath)
    AdbShell(serial, "rm -f /sdcard/mb_ocr.png")
    if (pull.exitCode = 0 && FileExist(outPath)) {
        FileGetSize, sz, %outPath%
        return ((sz + 0) >= 1000)
    }
    return false
}

CheckDeviceResolution(serial, ByRef errMsg := "") {
    global g_DataDir
    shot := g_DataDir . "\_screen.png"
    if (!GrabDeviceShot(serial, shot)) {
        errMsg := "Could not capture screen from device to verify 540x960 resolution."
        return false
    }
    pBmp := LoadShotBmp(shot)
    if (!pBmp) {
        errMsg := "Could not decode screenshot bitmap."
        return false
    }
    w := 0, h := 0
    Gdip_GetImageDimensions(pBmp, w, h)
    Gdip_DisposeImage(pBmp)
    if (w != 540 || h != 960) {
        errMsg := "Unsupported resolution " . w . "x" . h . " (expected 540x960 portrait)."
        return false
    }
    return true
}

LoadShotBmp(path) {
    if (!FileExist(path))
        return 0
    return Gdip_CreateBitmapFromFile(path)
}

DevRgb(pBmp, dx, dy, ByRef r, ByRef g, ByRef b) {
    if (!pBmp)
        return false
    argb := Gdip_GetPixel(pBmp, dx, dy)
    r := (argb >> 16) & 0xFF
    g := (argb >> 8) & 0xFF
    b := argb & 0xFF
    return true
}

FindRapidOcrExe(ByRef exeDir := "") {
    global g_RapidOcrExe, g_RapidOcrDir
    static cachedExe := "", cachedDir := ""
    if (cachedExe != "" && FileExist(cachedExe)) {
        exeDir := cachedDir
        return cachedExe
    }
    if (g_RapidOcrExe != "" && FileExist(g_RapidOcrExe)) {
        cachedExe := g_RapidOcrExe
        cachedDir := g_RapidOcrDir
        exeDir := cachedDir
        return cachedExe
    }
    exeDir := ""
    return ""
}

RapidOcr_CropAndRun(shotFile, cX := 0, cY := 0, cW := 0, cH := 0) {
    global g_ClientLocale
    static seq := 0
    exeDir := ""
    exe := FindRapidOcrExe(exeDir)
    if (exe = "" || !FileExist(shotFile))
        return ""
    seq++
    pid := DllCall("GetCurrentProcessId")
    ocrFile := shotFile
    cropFile := ""
    if (cW > 0 && cH > 0) {
        pBmp := Gdip_CreateBitmapFromFile(shotFile)
        if (!pBmp)
            return ""
        pCrop := Gdip_CloneBitmapArea(pBmp, cX, cY, cW, cH)
        Gdip_DisposeImage(pBmp)
        if (!pCrop)
            return ""
        cropFile := A_Temp . "\mb_crop_" . pid . "_" . seq . ".png"
        if (Gdip_SaveBitmapToFile(pCrop, cropFile) != 0) {
            Gdip_DisposeImage(pCrop)
            return ""
        }
        Gdip_DisposeImage(pCrop)
        ocrFile := cropFile
    }

    extraArgs := ""
    mCfg := GetRapidOcrModelArgs(g_ClientLocale)
    if (IsObject(mCfg)) {
        if (FileExist(exeDir . "\models\" . mCfg.rec) && FileExist(exeDir . "\models\" . mCfg.keys))
            extraArgs := " --rec " . mCfg.rec . " --keys " . mCfg.keys
        else if (FileExist(exeDir . "\" . mCfg.rec) && FileExist(exeDir . "\" . mCfg.keys))
            extraArgs := " --rec " . mCfg.rec . " --keys " . mCfg.keys
    }

    outFile := A_Temp . "\mb_ocr_" . pid . "_" . seq . ".json"
    cmd := """" . exe . """ --image_path """ . ocrFile . """" . extraArgs . " --ensureLogger 0 --doAngle 0 --mostAngle 0"
    fullCmd := ComSpec . " /c ""cd /d """ . exeDir . """ && " . cmd . " > """ . outFile . """"""
    RunWait, %fullCmd%, , Hide UseErrorLevel
    if (cropFile != "")
        SafeFileDelete(cropFile)
    if (!FileExist(outFile))
        return ""
    FileRead, json, *P65001 %outFile%
    SafeFileDelete(outFile)

    words := []
    pos := 1
    re := """box"":\[\[(-?\d+),(-?\d+)\],\[(-?\d+),(-?\d+)\],\[(-?\d+),(-?\d+)\],\[(-?\d+),(-?\d+)\]\],""score"":[\d\.eE+-]+,""text"":""([^""]*)"""
    While (p := RegExMatch(json, re, m, pos)) {
        if (m9 = "") {
            pos := p + StrLen(m)
            continue
        }
        xs := [m1 + 0, m3 + 0, m5 + 0, m7 + 0], ys := [m2 + 0, m4 + 0, m6 + 0, m8 + 0]
        minX := xs[1], maxX := xs[1], minY := ys[1], maxY := ys[1]
        for _, v in xs {
            if (v < minX)
                minX := v
            if (v > maxX)
                maxX := v
        }
        for _, v in ys {
            if (v < minY)
                minY := v
            if (v > maxY)
                maxY := v
        }
        words.Push({text: m9, x: minX + cX, y: minY + cY, w: maxX - minX, h: maxY - minY})
        pos := p + StrLen(m)
    }
    return words
}

SB_IsCyanBlue(r, g, b) {
    return (b > 195 && g > 95 && r < 115)
}

SB_IsWhitePixel(r, g, b) {
    return (r > 220 && g > 225 && b > 230)
}

SB_FoldLatinDiacritics(s) {
    static groups := ""
    if (!IsObject(groups)) {
        groups := [["ss", [0x00DF, 0x1E9E]]
            , ["oe", [0x0153, 0x0152]]
            , ["ae", [0x00E6, 0x00C6]]
            , ["a",  [0x00E0, 0x00E1, 0x00E2, 0x00E3, 0x00E4, 0x00E5, 0x00C0, 0x00C1, 0x00C2, 0x00C3, 0x00C4, 0x00C5]]
            , ["c",  [0x00E7, 0x00C7]]
            , ["e",  [0x00E8, 0x00E9, 0x00EA, 0x00EB, 0x00C8, 0x00C9, 0x00CA, 0x00CB]]
            , ["i",  [0x00EC, 0x00ED, 0x00EE, 0x00EF, 0x00CC, 0x00CD, 0x00CE, 0x00CF]]
            , ["n",  [0x00F1, 0x00D1]]
            , ["o",  [0x00F2, 0x00F3, 0x00F4, 0x00F5, 0x00F6, 0x00F8, 0x00D2, 0x00D3, 0x00D4, 0x00D5, 0x00D6, 0x00D8]]
            , ["u",  [0x00F9, 0x00FA, 0x00FB, 0x00FC, 0x00D9, 0x00DA, 0x00DB, 0x00DC]]
            , ["y",  [0x00FD, 0x00FF, 0x00DD, 0x0178]]]
    }
    for _, grp in groups {
        rep := grp[1]
        for _, cp in grp[2]
            s := StrReplace(s, Chr(cp), rep)
    }
    return s
}

SB_NormOcrText(s) {
    s := SB_FoldLatinDiacritics(s)
    StringLower, s, s
    return RegExReplace(s, "[^\p{L}\p{N}]", "")
}

SB_SortOcrWordsReadingOrder(ByRef words) {
    if (!IsObject(words) || words.Length() <= 1)
        return
    ; Sort by Y ascending first, then cluster into rows using Abs(y - rowTopY) <= 10
    Loop, % words.Length() {
        i := A_Index
        if (i = 1)
            continue
        cur := words[i]
        j := i - 1
        while (j >= 1 && words[j].y > cur.y) {
            words[j + 1] := words[j]
            j--
        }
        words[j + 1] := cur
    }
    ordered := []
    row := [words[1]]
    topY := words[1].y
    Loop, % words.Length() {
        if (A_Index = 1)
            continue
        w := words[A_Index]
        if (Abs(w.y - topY) <= 10) {
            row.Push(w)
        } else {
            SB_SortRowByX(row)
            for _, rw in row
                ordered.Push(rw)
            row := [w]
            topY := w.y
        }
    }
    SB_SortRowByX(row)
    for _, rw in row
        ordered.Push(rw)
    words := ordered
}

SB_SortRowByX(ByRef row) {
    Loop, % row.Length() {
        i := A_Index
        if (i = 1)
            continue
        cur := row[i]
        j := i - 1
        while (j >= 1 && row[j].x > cur.x) {
            row[j + 1] := row[j]
            j--
        }
        row[j + 1] := cur
    }
}

EditDistance(a, b) {
    n := StrLen(a), m := StrLen(b)
    if (n = 0)
        return m
    if (m = 0)
        return n
    prev := [], curr := []
    Loop, % m + 1
        prev[A_Index - 1] := A_Index - 1
    Loop, % n {
        i := A_Index
        curr[0] := i
        ca := SubStr(a, i, 1)
        Loop, % m {
            j := A_Index
            cost := (ca = SubStr(b, j, 1)) ? 0 : 1
            d := prev[j] + 1
            ins := curr[j - 1] + 1
            sub := prev[j - 1] + cost
            mn := (d < ins) ? d : ins
            curr[j] := (sub < mn) ? sub : mn
        }
        prev := curr.Clone()
    }
    return prev[m]
}

IsPrepScreenOpen(pBmp) {
    if (!pBmp)
        return false
    cnt := 0
    y := 807
    while (y <= 846) {
        x := 191
        while (x <= 347) {
            DevRgb(pBmp, x, y, r, g, b)
            if (r < 135 && g > 195 && b > 215)
                cnt++
            x += 8
        }
        y += 4
    }
    return (cnt >= 80)
}

IsCategoryLobby(pBmp) {
    if (!pBmp || IsPrepScreenOpen(pBmp))
        return false
    if (!DevRgb(pBmp, 270, 14, hr, hg, hb) || !SB_IsCyanBlue(hr, hg, hb))
        return false
    if (!DevRgb(pBmp, 480, 260, br, bg, bb) || !SB_IsCyanBlue(br, bg, bb))
        return false
    if (!DevRgb(pBmp, 270, 862, kr, kg, kb) || !SB_IsWhitePixel(kr, kg, kb))
        return false
    return true
}

IsResumePopupOpen(pBmp) {
    if (!pBmp || IsPrepScreenOpen(pBmp))
        return false
    if (!DevRgb(pBmp, 270, 180, tr, tg, tb) || !(tr > 195 && tg > 210 && tb > 225 && tb >= tr))
        return false
    if (!DevRgb(pBmp, 270, 540, dr, dg, db) || !(dr > 230 && dg > 235 && db > 240))
        return false
    if (!DevRgb(pBmp, 105, 638, nr, ng, nb) || !(nr > 225 && ng > 230 && nb > 235))
        return false
    if (!DevRgb(pBmp, 320, 638, yr1, yg1, yb1) || !(yb1 > 200 && yg1 > 165 && yr1 < 165 && (yb1 - yr1) > 60))
        return false
    if (!DevRgb(pBmp, 450, 638, yr2, yg2, yb2) || !(yb2 > 200 && yg2 > 165 && yr2 < 165 && (yb2 - yr2) > 60))
        return false
    return true
}

IsBattleMenuVisible(pBmp) {
    if (!pBmp)
        return false
    slate := 0, bars := 0
    y := 775
    while (y <= 818) {
        x := 32
        while (x <= 67) {
            DevRgb(pBmp, x, y, r, g, b)
            if (r >= 60 && r <= 105 && g >= 72 && g <= 120 && b >= 90 && b <= 142 && (b - r) >= 20)
                slate++
            else if (r > 175 && g > 180 && b > 185)
                bars++
            x += 4
        }
        y += 4
    }
    return (slate >= 25 && bars >= 5)
}

IsAutoOn(pBmp) {
    if (!pBmp)
        return false
    cnt := 0
    y := 895
    while (y <= 930) {
        x := 470
        while (x <= 505) {
            DevRgb(pBmp, x, y, r, g, b)
            if (r < 90 && g > 165 && b > 165)
                cnt++
            x += 3
        }
        y += 3
    }
    return (cnt >= 10)
}

HasAnyKeyword(norm, kwList) {
    for _, kw in kwList {
        if (kw != "" && InStr(norm, kw))
            return true
    }
    return false
}

GetStepUpKeywords() {
    static kw := ""
    if (!IsObject(kw)) {
        kw := ["stepup", "step", "sfide", "stufenkampf", "stufenkampfe"
            , "combatsaprogress", "aprogress", "progresion", "progresso"
            , Chr(0x30B9) . Chr(0x30C6) . Chr(0x30C3) . Chr(0x30D7)
            , Chr(0xC2A4) . Chr(0xD15D) . Chr(0xC5C5)
            , Chr(0x9032) . Chr(0x968E)]
    }
    return kw
}

GetRandomKeywords() {
    static kw := ""
    if (!IsObject(kw)) {
        kw := ["random", "casuali", "zufallskampf", "zufallskampfe", "zufall"
            , "aleatoire", "aleatorio", "aleatoria"
            , Chr(0x30E9) . Chr(0x30F3) . Chr(0x30C0) . Chr(0x30E0)
            , Chr(0xB79C) . Chr(0xB364)
            , Chr(0x96A8) . Chr(0x6A5F)]
    }
    return kw
}

GetSoloKeywords() {
    static kw := ""
    if (!IsObject(kw)) {
        kw := ["solo", "einzel", "einzelkampf", "singleplayer", "singolo"
            , Chr(0x3072) . Chr(0x3068) . Chr(0x308A)
            , Chr(0xD63C) . Chr(0xC790)
            , Chr(0x55AE) . Chr(0x4EBA)]
    }
    return kw
}

DetectLobbyKind(shotPath) {
    words := RapidOcr_CropAndRun(shotPath, 80, 15, 380, 80)
    if (!IsObject(words))
        return ""
    txt := ""
    for _, w in words
        txt .= w.text . " "
    norm := SB_NormOcrText(txt)
    if (HasAnyKeyword(norm, GetRandomKeywords()))
        return "random"
    if (HasAnyKeyword(norm, GetStepUpKeywords()))
        return "stepup"
    return ""
}

IsSoloHub(shotPath, pBmp) {
    if (!pBmp || IsPrepScreenOpen(pBmp) || IsCategoryLobby(pBmp))
        return false
    if (!DevRgb(pBmp, 270, 14, hr, hg, hb) || !(hr > 215 && hg > 225 && hb > 235))
        return false
    words := RapidOcr_CropAndRun(shotPath, 30, 680, 480, 120)
    if (!IsObject(words))
        return false
    txt := ""
    for _, w in words
        txt .= w.text . " "
    norm := SB_NormOcrText(txt)
    return (HasAnyKeyword(norm, GetStepUpKeywords()) || HasAnyKeyword(norm, GetRandomKeywords()))
}

IsErrorOrDefeatPopup(shotPath) {
    words := RapidOcr_CropAndRun(shotPath, 40, 260, 460, 300)
    if (!IsObject(words) || words.Length() = 0)
        return ""
    txt := ""
    for _, w in words
        txt .= w.text . " "
    norm := SB_NormOcrText(txt)
    if (InStr(norm, "defeat") || InStr(norm, "sconfitta") || InStr(norm, "niederlage") || InStr(norm, "defaite") || InStr(norm, "derrota"))
        return "defeat"
    if (InStr(norm, "errorcode") || InStr(norm, "connectionlost") || InStr(norm, "communicationerror") || InStr(norm, "errore") || InStr(norm, "fehler"))
        return "error"
    return ""
}

DiffKeywords(diff) {
    global g_UiDiffLabels, g_ClientLocale
    n := SB_NormOcrText(diff)
    tier := ""
    out := []
    seen := {}
    allowItPro := (g_ClientLocale = "" || g_ClientLocale = "it_IT")
    addKw := Func("AddNormKw").Bind(out, seen)

    if (n = "beginner" || n = "principiante" || n = "anfanger" || n = "facile" || n = "facil" || n = "iniciante" || n = "1") {
        tier := "1"
        for _, v in ["beginner", "principiante", "anfanger", "facile", "facil", "iniciante"
            , Chr(0x521D) . Chr(0x7D1A), Chr(0xCD08) . Chr(0xAE09)]
            addKw.Call(v)
    } else if (n = "intermediate" || n = "intermedio" || n = "fortgeschritten" || n = "normal" || n = "intermediario" || n = "2") {
        tier := "2"
        for _, v in ["intermediate", "intermedio", "fortgeschritten", "normal", "intermediario"
            , Chr(0x4E2D) . Chr(0x7D1A), Chr(0xC911) . Chr(0xAE09)]
            addKw.Call(v)
    } else if (n = "advanced" || n = "avanzato" || n = "profi" || n = "difficile" || n = "dificil" || n = "avancado" || n = "3") {
        tier := "3"
        for _, v in ["advanced", "avanzato", "profi", "difficile", "dificil", "avancado"
            , Chr(0x4E0A) . Chr(0x7D1A), Chr(0xACE0) . Chr(0xAE09), Chr(0x9AD8) . Chr(0x7D1A)]
            addKw.Call(v)
    } else if (n = "expert" || n = "pro" || n = "meister" || n = "avanzada" || n = "4") {
        tier := "4"
        for _, v in ["expert", "meister", "avanzada"
            , Chr(0x30A8) . Chr(0x30AD) . Chr(0x30B9) . Chr(0x30D1) . Chr(0x30FC) . Chr(0x30C8)
            , Chr(0xC5D1) . Chr(0xC2A4) . Chr(0xD37C) . Chr(0xD2B8)
            , Chr(0x7CBE) . Chr(0x82F1)]
            addKw.Call(v)
        if (allowItPro)
            addKw.Call("pro")
    } else if (n != "") {
        addKw.Call(n)
    }

    if (tier != "" && g_UiDiffLabels.HasKey(tier)) {
        for _, lbl in g_UiDiffLabels[tier] {
            if (!allowItPro && SB_NormOcrText(lbl) = "pro")
                continue
            addKw.Call(lbl)
        }
    }
    return out
}

DiffTierForLabel(diff) {
    n := SB_NormOcrText(diff)
    if (n = "beginner" || n = "principiante" || n = "anfanger" || n = "facile" || n = "facil" || n = "iniciante" || n = "1")
        return "1"
    if (n = "intermediate" || n = "intermedio" || n = "fortgeschritten" || n = "normal" || n = "intermediario" || n = "2")
        return "2"
    if (n = "advanced" || n = "avanzato" || n = "profi" || n = "difficile" || n = "dificil" || n = "avancado" || n = "3")
        return "3"
    if (n = "expert" || n = "pro" || n = "meister" || n = "avanzada" || n = "4")
        return "4"
    return ""
}

AddNormKw(out, seen, raw) {
    nk := SB_NormOcrText(raw)
    if (nk != "" && !seen.HasKey(nk)) {
        seen[nk] := 1
        out.Push(nk)
    }
}

TextHasDiffKeyword(rawBandText, diff) {
    folded := SB_FoldLatinDiacritics(rawBandText)
    StringLower, folded, folded
    norm := RegExReplace(folded, "[^\p{L}\p{N}]", "")
    if (norm = "")
        return false
    for _, kw in DiffKeywords(diff) {
        if (StrLen(kw) <= 3 && RegExMatch(kw, "^[a-z0-9]+$")) {
            if (RegExMatch(folded, "(^|[^\p{L}\p{N}])" . kw . "([^\p{L}\p{N}]|$)"))
                return true
        } else if (InStr(norm, kw)) {
            return true
        }
    }
    return false
}

MatchesDifficulty(rawBandText, diffLabel) {
    return TextHasDiffKeyword(rawBandText, diffLabel)
}

HasAnyDifficulty(rawBandText) {
    return (TextHasDiffKeyword(rawBandText, "1")
        || TextHasDiffKeyword(rawBandText, "2")
        || TextHasDiffKeyword(rawBandText, "3")
        || TextHasDiffKeyword(rawBandText, "4"))
}

MatchesOtherDifficulty(rawBandText, diffLabel) {
    myTier := DiffTierForLabel(diffLabel)
    if (myTier = "")
        return false
    for _, t in ["1", "2", "3", "4"] {
        if (t != myTier && TextHasDiffKeyword(rawBandText, t))
            return true
    }
    return false
}

CardTitleMatchesSingle(rawBandText, title) {
    normBand := SB_NormOcrText(rawBandText)
    want := SB_NormOcrText(title)
    if (normBand = "" || want = "")
        return false
    if (InStr(normBand, want))
        return true
    ; Fuzzy token fallback on distinctive Unicode tokens (>= 3 chars)
    folded := SB_FoldLatinDiacritics(title)
    StringLower, folded, folded
    stop := {mega: 1, deck: 1, ex: 1, battle: 1, battles: 1, step: 1, stepup: 1, random: 1, der: 1, die: 1, das: 1, und: 1, les: 1, des: 1, the: 1, and: 1}
    tokens := []
    Loop, Parse, % RegExReplace(folded, "[^\p{L}\p{N}]+", " "), %A_Space%
    {
        t := Trim(A_LoopField)
        if (StrLen(t) >= 3 && !stop.HasKey(t))
            tokens.Push(t)
    }
    if (tokens.Length() = 0)
        return false

    bandWords := []
    fb := SB_FoldLatinDiacritics(rawBandText)
    StringLower, fb, fb
    Loop, Parse, % RegExReplace(fb, "[^\p{L}\p{N}]+", " "), %A_Space%
    {
        bw := Trim(A_LoopField)
        if (StrLen(bw) >= 3)
            bandWords.Push(bw)
    }
    for _, tok in tokens {
        if (InStr(normBand, tok))
            continue
        maxDist := (StrLen(tok) >= 6) ? 2 : (StrLen(tok) >= 4 ? 1 : 0)
        hit := false
        for _, bw in bandWords {
            if (Abs(StrLen(bw) - StrLen(tok)) <= maxDist && EditDistance(tok, bw) <= maxDist) {
                hit := true
                break
            }
        }
        if (!hit)
            return false
    }
    return true
}

CardTitleMatches(rawBandText, titleOrList) {
    if (IsObject(titleOrList)) {
        for _, cand in titleOrList {
            if (CardTitleMatchesSingle(rawBandText, cand))
                return true
        }
        return false
    }
    return CardTitleMatchesSingle(rawBandText, titleOrList)
}

WaitPausedOrStop() {
    global g_Paused, g_StopRequested
    while (g_Paused && !g_StopRequested)
        Sleep, 250
    return !g_StopRequested
}

Tap(serial, x, y) {
    global g_AdbExe
    RunWait, "%g_AdbExe%" -s %serial% shell input tap %x% %y%, , Hide UseErrorLevel
}

ClosePrepToLobby(serial, timeoutMs := 6000) {
    deadline := A_TickCount + timeoutMs
    nextTap := 0
    while (A_TickCount <= deadline) {
        if (!WaitPausedOrStop())
            return false
        pBmp := GrabFrameBmp(serial)
        if (pBmp) {
            prep := IsPrepScreenOpen(pBmp)
            lobby := IsCategoryLobby(pBmp)
            Gdip_DisposeImage(pBmp)
            if (!prep && lobby)
                return true
            if (prep && A_TickCount >= nextTap) {
                Tap(serial, 270, 912)
                nextTap := A_TickCount + 900
            }
        }
        Sleep, 120
    }
    return false
}

NavigateToSoloHub(serial) {
    global g_DataDir
    shot := g_DataDir . "\_screen.png"
    deadline := A_TickCount + 30000
    nextTap := 0
    while (A_TickCount <= deadline) {
        if (!WaitPausedOrStop())
            return false
        if (!GrabDeviceShot(serial, shot)) {
            Sleep, 250
            continue
        }
        pBmp := LoadShotBmp(shot)
        if (!pBmp) {
            Sleep, 250
            continue
        }
        if (IsSoloHub(shot, pBmp)) {
            Gdip_DisposeImage(pBmp)
            return true
        }
        prep := IsPrepScreenOpen(pBmp)
        lobby := IsCategoryLobby(pBmp)
        Gdip_DisposeImage(pBmp)
        if (A_TickCount >= nextTap) {
            if (prep) {
                Tap(serial, 270, 912)
                nextTap := A_TickCount + 1000
            } else if (lobby) {
                Tap(serial, 270, 862)
                nextTap := A_TickCount + 1000
            } else {
                words := RapidOcr_CropAndRun(shot, 260, 620, 260, 180)
                onBattleTab := false
                if (IsObject(words)) {
                    txt := ""
                    for _, w in words
                        txt .= w.text . " "
                    if (HasAnyKeyword(SB_NormOcrText(txt), GetSoloKeywords()))
                        onBattleTab := true
                }
                if (onBattleTab)
                    Tap(serial, 387, 708)
                else
                    Tap(serial, 370, 920)
                nextTap := A_TickCount + 1100
            }
        }
        Sleep, 250
    }
    return false
}

EnterCategoryLobby(serial, kind) {
    global g_DataDir
    shot := g_DataDir . "\_screen.png"
    if (GrabDeviceShot(serial, shot)) {
        pBmp := LoadShotBmp(shot)
        if (pBmp) {
            if (IsPrepScreenOpen(pBmp)) {
                Gdip_DisposeImage(pBmp)
                ClosePrepToLobby(serial, 6000)
                GrabDeviceShot(serial, shot)
                pBmp := LoadShotBmp(shot)
            }
            if (pBmp && IsCategoryLobby(pBmp)) {
                Gdip_DisposeImage(pBmp)
                curKind := DetectLobbyKind(shot)
                if (curKind = kind)
                    return true
            } else if (pBmp) {
                Gdip_DisposeImage(pBmp)
            }
        }
    }

    if (!NavigateToSoloHub(serial))
        return false

    tapX := (kind = "random") ? 145 : 395
    tapY := 740
    deadline := A_TickCount + 15000
    nextTap := 0
    Loop {
        if (!WaitPausedOrStop())
            return false
        pBmp := GrabFrameBmp(serial)
        if (pBmp) {
            lobby := IsCategoryLobby(pBmp)
            Gdip_DisposeImage(pBmp)
            if (lobby)
                return true
        }
        if (A_TickCount > deadline)
            return false
        if (A_TickCount >= nextTap) {
            Tap(serial, tapX, tapY)
            nextTap := A_TickCount + 1200
        }
        Sleep, 150
    }
}

FindVisibleBattleCardY(shotPath, titleCandidates, diffLabel, kind, ByRef lastBandsDbg := "", allowLowEdge := false) {
    lastBandsDbg := ""
    if (!FileExist(shotPath)) {
        lastBandsDbg := "no_shot"
        return 0
    }
    words := RapidOcr_CropAndRun(shotPath, 200, 370, 310, 450)
    if (!IsObject(words) || words.Length() = 0) {
        lastBandsDbg := "no_ocr_words"
        return 0
    }

    filtered := []
    for _, w in words {
        tTrim := Trim(w.text)
        if (RegExMatch(tTrim, "^\d+/\d+$"))
            continue
        tNorm := SB_NormOcrText(tTrim)
        if (StrLen(tNorm) < 2 || tNorm = "exp")
            continue
        ; Ignore promo reward pill text bridging adjacent Random Battle cards
        if (InStr(tNorm, "promo") || InStr(tNorm, "rewards") || InStr(tNorm, "added") || InStr(tNorm, "chance"))
            continue
        filtered.Push(w)
    }
    if (filtered.Length() = 0) {
        lastBandsDbg := "no_valid_words"
        return 0
    }

    SB_SortOcrWordsReadingOrder(filtered)
    if (kind = "random") {
        rows := []
        curRow := {minY: filtered[1].y, maxY: filtered[1].y + filtered[1].h, text: filtered[1].text}
        Loop, % filtered.Length() {
            if (A_Index = 1)
                continue
            w := filtered[A_Index]
            if (Abs(w.y - curRow.minY) > 22) {
                rows.Push(curRow)
                curRow := {minY: w.y, maxY: w.y + w.h, text: w.text}
            } else {
                curRow.text .= " " . w.text
                if ((w.y + w.h) > curRow.maxY)
                    curRow.maxY := w.y + w.h
            }
        }
        rows.Push(curRow)

        for idx, row in rows {
            lastBandsDbg .= (idx > 1 ? " | " : "") . "[" . row.minY . ":" . Trim(row.text) . "]"
            if (MatchesDifficulty(row.text, diffLabel) && !MatchesOtherDifficulty(row.text, diffLabel)) {
                cy := Round((row.minY + row.maxY) / 2)
                if (cy < 395)
                    continue
                if (cy > 725) {
                    if (allowLowEdge && cy <= 810)
                        return cy + 10
                    continue
                }
                return Max(425, Min(730, cy + 15))
            }
        }
        for _, row in rows {
            if (CardTitleMatches(row.text, titleCandidates) && !MatchesOtherDifficulty(row.text, diffLabel)) {
                cy := Round((row.minY + row.maxY) / 2)
                if (cy < 395)
                    continue
                if (cy > 725) {
                    if (allowLowEdge && cy <= 810)
                        return cy + 10
                    continue
                }
                return Max(425, Min(730, cy + 15))
            }
        }
        return 0
    }

    bands := []
    curBand := {minY: filtered[1].y, maxY: filtered[1].y + filtered[1].h, lastY: filtered[1].y, text: filtered[1].text}
    Loop, % filtered.Length() {
        if (A_Index = 1)
            continue
        w := filtered[A_Index]
        if ((w.y - curBand.lastY) > 45 || (w.y - curBand.minY) > 75) {
            bands.Push(curBand)
            curBand := {minY: w.y, maxY: w.y + w.h, lastY: w.y, text: w.text}
        } else {
            curBand.text .= " " . w.text
            curBand.lastY := w.y
            if ((w.y + w.h) > curBand.maxY)
                curBand.maxY := w.y + w.h
        }
    }
    bands.Push(curBand)

    for idx, band in bands {
        lastBandsDbg .= (idx > 1 ? " | " : "") . "[" . band.minY . ":" . Trim(band.text) . "]"
        diffMatched := MatchesDifficulty(band.text, diffLabel)
        if (!CardTitleMatches(band.text, titleCandidates))
            continue
        if (MatchesOtherDifficulty(band.text, diffLabel))
            continue
        if (HasAnyDifficulty(band.text) && !diffMatched)
            continue
        cy := Round((band.minY + band.maxY) / 2)
        if (cy < 395)
            continue
        if (cy > 725) {
            if (allowLowEdge && cy <= 805)
                return cy + 10
            continue
        }
        return Max(425, Min(730, cy + 20))
    }
    return 0
}

PrepTitleMatches(shotPath, titleCandidates) {
    words := RapidOcr_CropAndRun(shotPath, 30, 120, 480, 70)
    if (!IsObject(words) || words.Length() = 0)
        return true
    txt := ""
    for _, w in words
        txt .= w.text . " "
    return CardTitleMatches(txt, titleCandidates)
}

OpenTargetBattle(serial, battleId, title, diffLabel, kind, ByRef cachedTapY := 0, isFarmMode := false) {
    global g_DataDir
    shot := g_DataDir . "\_screen.png"
    titleCandidates := GetTitleCandidates(battleId, title)

    if (isFarmMode) {
        pFast0 := GrabFrameBmp(serial)
        if (pFast0) {
            alreadyPrep := IsPrepScreenOpen(pFast0)
            Gdip_DisposeImage(pFast0)
            if (alreadyPrep) {
                if (GrabDeviceShot(serial, shot) && PrepTitleMatches(shot, titleCandidates))
                    return true
                ClosePrepToLobby(serial, 6000)
                cachedTapY := 0
            }
        }
        if (cachedTapY > 0) {
            cacheDeadline := A_TickCount + 3000
            nextCacheTap := 0
            while (A_TickCount <= cacheDeadline) {
                if (!WaitPausedOrStop())
                    return false
                if (A_TickCount >= nextCacheTap) {
                    Tap(serial, 370, cachedTapY)
                    nextCacheTap := A_TickCount + 1200
                }
                Sleep, 150
                pFastC := GrabFrameBmp(serial)
                if (pFastC) {
                    prepC := IsPrepScreenOpen(pFastC)
                    Gdip_DisposeImage(pFastC)
                    if (prepC)
                        return true
                }
            }
            cachedTapY := 0
        }
    } else {
        pBmp := GrabFrameBmp(serial)
        if (pBmp) {
            prep := IsPrepScreenOpen(pBmp)
            Gdip_DisposeImage(pBmp)
            if (prep)
                ClosePrepToLobby(serial, 6000)
        }
    }

    lastBands := ""
    tapY := 0
    if (GrabDeviceShot(serial, shot))
        tapY := FindVisibleBattleCardY(shot, titleCandidates, diffLabel, kind, lastBands)
    if (tapY <= 0) {
        if (!WaitPausedOrStop())
            return false
        Sleep, 500
        if (GrabDeviceShot(serial, shot)) {
            pBmp := LoadShotBmp(shot)
            if (pBmp) {
                prep := IsPrepScreenOpen(pBmp)
                Gdip_DisposeImage(pBmp)
                if (prep)
                    ClosePrepToLobby(serial, 6000)
            }
            tapY := FindVisibleBattleCardY(shot, titleCandidates, diffLabel, kind, lastBands)
        }
    }

    if (tapY <= 0) {
        for _, swipeCmd in ["400 700 400 470 800", "400 470 400 700 800"] {
            prevBands := lastBands
            staleSteps := 0
            Loop, 18 {
                if (!WaitPausedOrStop())
                    return false
                AdbShell(serial, "input swipe " . swipeCmd)
                Sleep, 700
                if (GrabDeviceShot(serial, shot))
                    tapY := FindVisibleBattleCardY(shot, titleCandidates, diffLabel, kind, lastBands)
                if (tapY > 0)
                    break
                if (lastBands != "" && lastBands = prevBands) {
                    staleSteps++
                    if (staleSteps >= 2)
                        break
                } else {
                    staleSteps := 0
                }
                prevBands := lastBands
            }
            if (tapY > 0)
                break
        }
    }

    if (tapY <= 0 && GrabDeviceShot(serial, shot))
        tapY := FindVisibleBattleCardY(shot, titleCandidates, diffLabel, kind, lastBands, true)

    if (tapY <= 0)
        return false

    deadline := A_TickCount + 12000
    nextTap := 0
    Loop {
        if (!WaitPausedOrStop())
            return false
        pBmp := GrabFrameBmp(serial)
        if (pBmp) {
            prep := IsPrepScreenOpen(pBmp)
            Gdip_DisposeImage(pBmp)
            if (prep) {
                Sleep, 300
                GrabDeviceShot(serial, shot)
                if (!PrepTitleMatches(shot, titleCandidates)) {
                    ClosePrepToLobby(serial, 6000)
                    return false
                }
                cachedTapY := tapY
                return true
            }
        }
        if (A_TickCount > deadline)
            return false
        if (A_TickCount >= nextTap) {
            Tap(serial, 370, tapY)
            nextTap := A_TickCount + 1200
        }
        Sleep, 150
    }
}

AdvancePostVictoryToLobby(serial, kind, timeoutSec := 65, ByRef failReason := "", isFarmMode := false, ByRef outLandedInPrep := false) {
    global g_DataDir
    failReason := ""
    outLandedInPrep := false
    shot := g_DataDir . "\_screen.png"
    startTick := A_TickCount
    deadline := startTick + (timeoutSec * 1000)
    cleanLobbyFrames := 0
    cleanPrepFrames := 0
    nextTap := 0
    lastPopupCheck := 0
    while (A_TickCount <= deadline) {
        if (!WaitPausedOrStop())
            return false
        pBmp := GrabFrameBmp(serial)
        if (!pBmp) {
            Sleep, 150
            continue
        }
        lobby := IsCategoryLobby(pBmp)
        prep := IsPrepScreenOpen(pBmp)
        Gdip_DisposeImage(pBmp)

        if (lobby) {
            cleanPrepFrames := 0
            cleanLobbyFrames++
            if (cleanLobbyFrames >= 2) {
                if (isFarmMode)
                    return true
                if (kind != "random") {
                    Sleep, 350
                    return true
                }
                watchEnd := A_TickCount + 2000
                while (A_TickCount <= watchEnd) {
                    if (!WaitPausedOrStop())
                        return false
                    pBmp2 := GrabFrameBmp(serial)
                    if (pBmp2) {
                        prep2 := IsPrepScreenOpen(pBmp2)
                        Gdip_DisposeImage(pBmp2)
                        if (prep2)
                            return ClosePrepToLobby(serial, 6000)
                    }
                    Sleep, 150
                }
                return true
            }
            Sleep, 150
            continue
        }
        cleanLobbyFrames := 0

        if (isFarmMode && prep && (A_TickCount - startTick) >= 3000) {
            cleanPrepFrames++
            if (cleanPrepFrames >= 2) {
                outLandedInPrep := true
                return true
            }
            Sleep, 150
            continue
        }
        cleanPrepFrames := 0

        ; Check for unexpected defeat or error dialog only after 14s (skips OCR on normal fast wins)
        if (!prep && (A_TickCount - startTick) >= 14000 && (A_TickCount - lastPopupCheck) >= 5000) {
            lastPopupCheck := A_TickCount
            if (GrabDeviceShot(serial, shot)) {
                popKind := IsErrorOrDefeatPopup(shot)
                if (popKind != "") {
                    failReason := popKind . " screen detected after resume"
                    return false
                }
            }
        }

        if (A_TickCount >= nextTap) {
            if (prep) {
                Tap(serial, 270, 912)
                nextTap := A_TickCount + 1200
            } else {
                Tap(serial, 355, 905)
                nextTap := A_TickCount + 550
            }
        }
        Sleep, 150
    }
    failReason := "timed out returning to lobby"
    return false
}

ExecuteFastRun(serial, runObj, delaySec, ByRef errMsg := "", isFarmMode := false, ByRef outLandedInPrep := false) {
    global g_PrefsPath, g_Pkg, g_AdbExe, g_LastPushedHex, g_FarmWins, g_mbHudDeckLabel
    global g_EnableSpeed3x, g_TargetInstance, g_StopAfterRun
    errMsg := ""
    outLandedInPrep := false

    hexCacheKey := serial . "|" . runObj.hexPath
    if (g_LastPushedHex != hexCacheKey) {
        if (isFarmMode)
            MB_UpdateOverlay("Pushing deck", g_mbHudDeckLabel, "4ADE80")
        pushRes := AdbPushFile(serial, runObj.hexPath, "/data/local/tmp/mb_run.hex")
        if (pushRes.exitCode != 0) {
            g_LastPushedHex := ""
            errMsg := "Failed to push run hex: " . pushRes.stderr
            return false
        }
        g_LastPushedHex := hexCacheKey
    }

    ; Ensure Auto is OFF before starting
    offDeadline := A_TickCount + 15000
    Loop {
        if (!WaitPausedOrStop())
            return false
        pBmp := GrabFrameBmp(serial)
        if (!pBmp) {
            Sleep, 150
            continue
        }
        autoOn := IsAutoOn(pBmp)
        Gdip_DisposeImage(pBmp)
        if (!autoOn)
            break
        if (A_TickCount > offDeadline) {
            errMsg := "Could not turn Auto off."
            return false
        }
        Tap(serial, 485, 905)
        Sleep, 400
    }

    if (isFarmMode)
        MB_UpdateOverlay("Starting battle", g_mbHudDeckLabel, "4ADE80")
    RunWait, "%g_AdbExe%" -s %serial% shell "rm -f %g_PrefsPath% && input tap 270 815", , Hide UseErrorLevel

    prefDeadline := A_TickCount + 45000
    nextBattleTap := A_TickCount + 2200
    prev := 0
    stable := 0
    stableSince := 0
    ready := false
    while (A_TickCount <= prefDeadline) {
        if (!WaitPausedOrStop())
            return false
        Sleep, 300
        r := AdbShell(serial, "stat -c '%s' " . g_PrefsPath . " 2>/dev/null || echo 0")
        szStr := Trim(StrReplace(r.stdout, "`r"), "`n ")
        sz := RegExMatch(szStr, "^\d+$") ? (szStr + 0) : 0
        if (sz > 1000) {
            if (sz = prev) {
                stable++
                if (!stableSince)
                    stableSince := A_TickCount
            } else {
                stable := 0
                stableSince := 0
            }
        } else {
            stable := 0
            stableSince := 0
        }
        prev := sz

        menuVis := false
        if (sz > 1000) {
            pBmp := GrabFrameBmp(serial)
            if (pBmp) {
                menuVis := IsBattleMenuVisible(pBmp)
                Gdip_DisposeImage(pBmp)
            }
        }
        if (sz > 1000 && stable >= 1 && menuVis) {
            ready := true
            break
        }
        if (sz > 1000 && stableSince > 0 && (A_TickCount - stableSince) >= 4500) {
            ready := true
            break
        }
        if (sz <= 1000 && A_TickCount >= nextBattleTap) {
            pBmp := GrabFrameBmp(serial)
            if (pBmp) {
                prep := IsPrepScreenOpen(pBmp)
                Gdip_DisposeImage(pBmp)
                if (prep) {
                    Tap(serial, 270, 815)
                    nextBattleTap := A_TickCount + 2200
                }
            }
        }
    }
    if (!ready) {
        AdbShell(serial, "rm -f " . g_PrefsPath)
        errMsg := "Timed out waiting for live battle prefs."
        return false
    }

    ; Batched force-stop -> wait exit -> helper inject -> am start (single ADB shell)
    if (isFarmMode)
        MB_UpdateOverlay("Injecting & rebooting", g_mbHudDeckLabel, "7AA2F7")
    batchCmd := "am force-stop " . g_Pkg
        . "; i=0; while [ $i -lt 40 ] && pidof " . g_Pkg . " >/dev/null 2>&1; do (sleep 0.1 2>/dev/null || sleep 1); i=$((i+1)); done"
        . "; if pidof " . g_Pkg . " >/dev/null 2>&1; then rm -f " . g_PrefsPath . "; echo MB_ERR_STOP; exit 11; fi"
        . "; /data/ptcgp/main-battle-helper battle --record /data/local/tmp/mb_run.hex || { rm -f " . g_PrefsPath . "; am start -n " . g_Pkg . "/com.unity3d.player.UnityPlayerActivity >/dev/null 2>&1; echo MB_ERR_INJ; exit 12; }"
        . "; am start -n " . g_Pkg . "/com.unity3d.player.UnityPlayerActivity >/dev/null 2>&1"
    batchRes := AdbShell(serial, batchCmd)
    if (batchRes.exitCode != 0) {
        g_LastPushedHex := ""
        comb := Trim(batchRes.stdout . " " . batchRes.stderr)
        if (InStr(comb, "MB_ERR_STOP"))
            errMsg := "Game process did not exit after force-stop."
        else if (InStr(comb, "MB_ERR_INJ"))
            errMsg := "Helper inject failed: " . StrReplace(comb, "MB_ERR_INJ", "")
        else
            errMsg := "Batched inject/restart failed: " . comb
        return false
    }

    Sleep, 1500

    launchTick := A_TickCount
    relaunchedOnce := false
    speedAppliedBoot := false
    bootDeadline := A_TickCount + 45000
    nextWelcomeTap := 0
    resumeFound := false
    while (A_TickCount <= bootDeadline) {
        if (!WaitPausedOrStop()) {
            AdbShell(serial, "rm -f " . g_PrefsPath)
            return false
        }
        if (!speedAppliedBoot && g_EnableSpeed3x && (A_TickCount - launchTick) >= 2500) {
            MB_SetGameSpeed(g_TargetInstance, 3)
            speedAppliedBoot := true
        }
        if (!relaunchedOnce && (A_TickCount - launchTick) > 10000) {
            prChk := AdbShell(serial, "pidof " . g_Pkg . " 2>/dev/null || echo")
            if (Trim(StrReplace(prChk.stdout, "`r"), "`n ") = "") {
                AdbShell(serial, "am start -n " . g_Pkg . "/com.unity3d.player.UnityPlayerActivity")
                speedAppliedBoot := false
                Sleep, 1500
            }
            relaunchedOnce := true
        }
        pBmp := GrabFrameBmp(serial)
        if (pBmp) {
            isRes := IsResumePopupOpen(pBmp)
            Gdip_DisposeImage(pBmp)
            if (isRes) {
                resumeFound := true
                break
            }
        }
        if (A_TickCount >= nextWelcomeTap) {
            Tap(serial, 270, 800)
            nextWelcomeTap := A_TickCount + 1200
        }
        Sleep, 180
    }
    if (!resumeFound) {
        AdbShell(serial, "rm -f " . g_PrefsPath)
        errMsg := "Timed out waiting for Resume battle popup."
        return false
    }

    if (isFarmMode)
        MB_UpdateOverlay("Resuming battle", g_mbHudDeckLabel, "4ADE80")
    confirmDeadline := A_TickCount + 10000
    nextTap := 0
    while (A_TickCount <= confirmDeadline) {
        if (!WaitPausedOrStop())
            return false
        pBmp := GrabFrameBmp(serial)
        if (pBmp) {
            popupUp := IsResumePopupOpen(pBmp)
            Gdip_DisposeImage(pBmp)
            if (!popupUp)
                break
        }
        if (A_TickCount >= nextTap) {
            Tap(serial, 388, 638)
            nextTap := A_TickCount + 1000
        }
        Sleep, 150
    }

    if (g_EnableSpeed3x)
        MB_SetGameSpeed(g_TargetInstance, 3)

    Sleep, 1500
    if (isFarmMode)
        MB_UpdateOverlay("Claiming rewards", g_mbHudDeckLabel, "4ADE80")
    advErr := ""
    if (!AdvancePostVictoryToLobby(serial, runObj.kind, 65, advErr, isFarmMode, outLandedInPrep)) {
        errMsg := (advErr != "") ? advErr : "Failed advancing post-victory to lobby."
        return false
    }

    if (delaySec > 0 && !g_StopAfterRun) {
        ms := delaySec * 1000
        endTick := A_TickCount + ms
        while (A_TickCount < endTick && WaitPausedOrStop())
            Sleep, 200
    }
    return true
}

;===============================================================================
; Gift Box auto-claim (RAM inbox check + OCR/pixel fallback + bot restart skip)
;===============================================================================

MB_ReadPresentsRam(serial) {
    res := {ok: false, hasClaimable: false, packCount: 0, packTotal: 0, otherClaimable: 0
        , maxPerPackId: 0, missingPackId: false, totalClaimable: 0, singleBatch: false
        , moreLikely: false, partial: false}
    cmd := "if [ -x /data/ptcgp/ptcgpb ]; then "
        . "rm -f /data/local/tmp/mb_presents.json; "
        . "/data/ptcgp/ptcgpb --present --json --out /data/local/tmp/mb_presents.json >/dev/null 2>&1; "
        . "rc=$?; [ $rc -eq 0 ] && cat /data/local/tmp/mb_presents.json 2>/dev/null; "
        . "rm -f /data/local/tmp/mb_presents.json; "
        . "else echo __NO_HELPER__; fi"
    r := AdbShell(serial, cmd)
    raw := Trim(StrReplace(r.stdout, "`r"), "`n`t ")
    if (raw = "" || InStr(raw, "__NO_HELPER__") || !InStr(raw, """presents"""))
        return res

    distinctIds := {}
    perPackId := {}
    if (RegExMatch(raw, """items""\s*:\s*\[([^\]]*)\]", itemsArr)) {
        pos := 1
        while (p := RegExMatch(itemsArr1, "\{([^\}]*)\}", objM, pos)) {
            body := objM1
            isEmpty := (RegExMatch(body, """empty""\s*:\s*true") > 0)
            if (!isEmpty) {
                k := "", idVal := "", amtVal := 1
                if (RegExMatch(body, """kind""\s*:\s*""([^""]*)""", km))
                    k := km1
                if (RegExMatch(body, """id""\s*:\s*""([^""]*)""", im))
                    idVal := im1
                if (RegExMatch(body, """amount""\s*:\s*(-?\d+)", am) && (am1 + 0) > 0)
                    amtVal := am1 + 0
                if (k = "pack") {
                    res.packCount++
                    res.packTotal += amtVal
                    if (idVal != "") {
                        if (!distinctIds.HasKey(idVal)) {
                            distinctIds[idVal] := true
                            perPackId[idVal] := amtVal
                        } else {
                            perPackId[idVal] += amtVal
                        }
                        if (perPackId[idVal] > res.maxPerPackId)
                            res.maxPerPackId := perPackId[idVal]
                    } else {
                        res.missingPackId := true
                    }
                } else if (k != "" && k != "theme_deck_recipe") {
                    res.otherClaimable++
                }
            }
            pos := p + StrLen(objM)
        }
    } else if (RegExMatch(raw, """presents""\s*:\s*\[([^\]]*)\]", pArr)) {
        pos := 1
        while (p := RegExMatch(pArr1, """([^""]*)""", pM, pos)) {
            k := pM1
            if (k = "pack") {
                res.packCount++
                res.packTotal++
                res.missingPackId := true
            } else if (k != "" && k != "theme_deck_recipe") {
                res.otherClaimable++
            }
            pos := p + StrLen(pM)
        }
    }

    res.partial := (RegExMatch(raw, """partial""\s*:\s*true") > 0)
    res.totalClaimable := res.packCount + res.otherClaimable
    res.hasClaimable := (res.partial || res.totalClaimable > 0)
    withinCaps := res.missingPackId ? (res.packTotal <= 10) : (res.maxPerPackId <= 10 && res.packTotal <= 20)
    res.singleBatch := (!res.partial && res.packTotal >= 1 && withinCaps && res.totalClaimable <= 100)
    res.moreLikely := (res.hasClaimable && !res.singleBatch)
    res.ok := true
    return res
}

MB_HasWhiteBottomNav(pBmp) {
    if (!pBmp)
        return false
    if (!DevRgb(pBmp, 120, 935, r1, g1, b1) || !DevRgb(pBmp, 420, 935, r2, g2, b2))
        return false
    return (r1 > 225 && g1 > 225 && b1 > 225 && r2 > 225 && g2 > 225 && b2 > 225)
}

MB_IsHomeScreen(shotPath, pBmp) {
    if (!pBmp || !MB_HasWhiteBottomNav(pBmp))
        return false
    if (IsPrepScreenOpen(pBmp) || IsCategoryLobby(pBmp) || IsSoloHub(shotPath, pBmp))
        return false
    words := RapidOcr_CropAndRun(shotPath, 30, 660, 480, 190)
    if (!IsObject(words) || words.Length() = 0)
        return false
    txt := ""
    for _, w in words
        txt .= w.text . " "
    norm := SB_NormOcrText(txt)
    return HasAnyKeyword(norm, ["shop", "negozio", "boutique", "laden", "tienda", "missions", "missioni", "wonder pick", "pesca", "social", "cards", "carte", "battle", "lotta"])
}

MB_IsGiftScreenVisible(shotPath) {
    words := RapidOcr_CropAndRun(shotPath, 120, 30, 300, 95)
    if (!IsObject(words) || words.Length() = 0)
        return false
    txt := ""
    for _, w in words
        txt .= w.text . " "
    norm := SB_NormOcrText(txt)
    return HasAnyKeyword(norm, ["gifts", "gift", "regali", "geschenke", "cadeaux", "regalos", "present"])
}

MB_GiftHasActiveClaimAll(shotPath, pBmp) {
    if (!pBmp)
        return false
    words := RapidOcr_CropAndRun(shotPath, 40, 260, 460, 340)
    if (IsObject(words) && words.Length() > 0) {
        txt := ""
        for _, w in words
            txt .= w.text . " "
        norm := SB_NormOcrText(txt)
        if (HasAnyKeyword(norm, ["noclaimable", "nogifts", "nessun", "keine", "aucun", "sinobjetos"]))
            return false
    }
    haloHits := 0
    for _, y in [728, 781] {
        for _, x in [360, 390, 420, 450, 480, 505] {
            if (DevRgb(pBmp, x, y, r, g, b) && r >= 115 && r <= 170 && g >= 140 && g <= 190 && b >= 170 && b <= 215 && (b - r) >= 25)
                haloHits++
        }
    }
    whiteHits := 0
    for _, x in [355, 385, 455, 485] {
        if (DevRgb(pBmp, x, 755, r, g, b) && r > 220 && g > 220 && b > 220)
            whiteHits++
    }
    return (haloHits >= 6 && whiteHits >= 3)
}

MB_IsGiftReceivedPopup(shotPath) {
    words := RapidOcr_CropAndRun(shotPath, 60, 200, 420, 220)
    if (!IsObject(words) || words.Length() = 0)
        return false
    txt := ""
    for _, w in words
        txt .= w.text . " "
    norm := SB_NormOcrText(txt)
    return HasAnyKeyword(norm, ["received", "ricevut", "erhalten", "recu", "recibido", "obtained"])
}

MB_IsPackTraceScreen(shotPath) {
    words := RapidOcr_CropAndRun(shotPath, 80, 190, 380, 130)
    if (!IsObject(words) || words.Length() = 0)
        return false
    txt := ""
    for _, w in words
        txt .= w.text . " "
    norm := SB_NormOcrText(txt)
    return HasAnyKeyword(norm, ["traceline", "linetoopen", "trace", "traccia", "ligne", "linie", "linea"])
}

MB_NavigateToHome(serial, timeoutMs := 40000, allowRestart := true) {
    global g_DataDir, g_EnableSpeed3x, g_TargetInstance
    shot := g_DataDir . "\_gift_screen.png"
    startTick := A_TickCount
    deadline := startTick + timeoutMs
    nextTap := 0
    tapStep := 0
    while (A_TickCount <= deadline) {
        if (!WaitPausedOrStop())
            return false
        if (!GrabDeviceShot(serial, shot)) {
            Sleep, 250
            continue
        }
        pBmp := LoadShotBmp(shot)
        if (!pBmp) {
            Sleep, 250
            continue
        }
        if (MB_IsHomeScreen(shot, pBmp)) {
            Gdip_DisposeImage(pBmp)
            return true
        }
        prep := IsPrepScreenOpen(pBmp)
        lobby := IsCategoryLobby(pBmp)
        hub := IsSoloHub(shot, pBmp)
        hasNav := MB_HasWhiteBottomNav(pBmp)
        Gdip_DisposeImage(pBmp)
        if (!hasNav && !prep && !lobby && !hub) {
            if (allowRestart && MB_IsPackTraceScreen(shot))
                return MB_RestartAppToHome(serial, 50000)
            if (allowRestart && (A_TickCount - startTick) >= 15000)
                return MB_RestartAppToHome(serial, 50000)
        }
        if (A_TickCount >= nextTap) {
            if (prep) {
                Tap(serial, 270, 912)
                nextTap := A_TickCount + 1000
            } else if (lobby || hub) {
                Tap(serial, 65, 925)
                nextTap := A_TickCount + 1100
            } else if (hasNav) {
                if (MB_IsGiftScreenVisible(shot))
                    AdbShell(serial, "input keyevent 111")
                else
                    Tap(serial, 65, 925)
                nextTap := A_TickCount + 1100
            } else {
                tapStep++
                m := Mod(tapStep, 3)
                if (m = 1)
                    Tap(serial, 270, 800)
                else if (m = 2)
                    Tap(serial, 270, 865)
                else
                    AdbShell(serial, "input keyevent 111")
                if (g_EnableSpeed3x && (tapStep = 3 || tapStep = 8))
                    MB_SetGameSpeed(g_TargetInstance, 3)
                nextTap := A_TickCount + 1200
            }
        }
        Sleep, 250
    }
    return false
}

MB_RestartAppToHome(serial, timeoutMs := 50000) {
    global g_Pkg, g_EnableSpeed3x, g_TargetInstance
    cmd := "am force-stop " . g_Pkg
        . "; i=0; while [ $i -lt 40 ] && pidof " . g_Pkg . " >/dev/null 2>&1; do (sleep 0.1 2>/dev/null || sleep 1); i=$((i+1)); done"
        . "; am start -n " . g_Pkg . "/com.unity3d.player.UnityPlayerActivity >/dev/null 2>&1"
    AdbShell(serial, cmd)
    Sleep, 1500
    launchTick := A_TickCount
    while ((A_TickCount - launchTick) < 2500) {
        if (!WaitPausedOrStop())
            return false
        Sleep, 200
    }
    if (g_EnableSpeed3x)
        MB_SetGameSpeed(g_TargetInstance, 3)
    return MB_NavigateToHome(serial, timeoutMs, false)
}

MB_DrainGiftBox(serial, isStartup := false, ByRef outBatches := 0, ByRef errMsg := "") {
    global g_DataDir, g_StopRequested
    outBatches := 0
    errMsg := ""
    maxBatches := 50
    shot := g_DataDir . "\_gift_screen.png"

    Loop, %maxBatches% {
        batchIdx := A_Index
        if (!WaitPausedOrStop() || g_StopRequested)
            return false
        prefix := isStartup ? "Startup check | " : ""
        MB_UpdateOverlay("Claiming Gift Box", prefix . "Batch #" . batchIdx, "7AA2F7")
        SetStatus("Gift Box: " . prefix . "opening batch #" . batchIdx . "...", "7AA2F7")

        if (!MB_NavigateToHome(serial, 40000, true)) {
            errMsg := "Could not navigate to Home for Gift Box."
            return false
        }

        ; Tap Gift Box icon on Home (top-right) until Gifts screen is visible
        openDeadline := A_TickCount + 12000
        nextOpenTap := 0
        onGifts := false
        while (A_TickCount <= openDeadline) {
            if (!WaitPausedOrStop() || g_StopRequested)
                return false
            if (GrabDeviceShot(serial, shot)) {
                pBmp := LoadShotBmp(shot)
                onHome := false
                if (pBmp) {
                    onHome := MB_IsHomeScreen(shot, pBmp)
                    Gdip_DisposeImage(pBmp)
                }
                if (onHome) {
                    if (A_TickCount >= nextOpenTap) {
                        Tap(serial, 471, 104)
                        nextOpenTap := A_TickCount + 2200
                    }
                } else if (MB_IsGiftScreenVisible(shot)) {
                    onGifts := true
                    break
                }
            }
            Sleep, 300
        }
        if (!onGifts) {
            errMsg := "Gift Box screen did not open."
            return false
        }

        Sleep, 700
        pi := ""
        Loop, 4 {
            pi := MB_ReadPresentsRam(serial)
            if (IsObject(pi) && pi.ok)
                break
            Sleep, 300
        }

        hasClaimable := false
        hasPacks := true
        moreLikely := true
        if (IsObject(pi) && pi.ok) {
            hasClaimable := pi.hasClaimable
            hasPacks := (pi.packTotal > 0 || pi.partial)
            moreLikely := pi.moreLikely
            if (hasClaimable) {
                cntLbl := (pi.packTotal > 0 ? (pi.packTotal . (pi.partial ? "+" : "") . " packs") : (pi.otherClaimable . " item(s)"))
                MB_UpdateOverlay("Claiming Gift Box", "Batch #" . batchIdx . " | " . cntLbl, "7AA2F7")
            }
        } else if (GrabDeviceShot(serial, shot)) {
            pBmp := LoadShotBmp(shot)
            if (pBmp) {
                hasClaimable := MB_GiftHasActiveClaimAll(shot, pBmp)
                Gdip_DisposeImage(pBmp)
            }
        }

        if (!hasClaimable) {
            AdbShell(serial, "input keyevent 111")
            Sleep, 500
            return true
        }

        ; Tap Claim All inside Gift Box
        Tap(serial, 405, 761)
        claimTick := A_TickCount
        claimDeadline := claimTick + 20000
        retapped := false
        sawReceivedPopup := false
        nonPackDone := false
        leftGifts := false
        while (A_TickCount <= claimDeadline) {
            if (!WaitPausedOrStop() || g_StopRequested)
                return false
            Sleep, 450
            if (!GrabDeviceShot(serial, shot))
                continue
            if (MB_IsPackTraceScreen(shot)) {
                leftGifts := true
                break
            }
            pBmp := LoadShotBmp(shot)
            if (!pBmp)
                continue
            isHome := MB_IsHomeScreen(shot, pBmp)
            activeBtn := MB_GiftHasActiveClaimAll(shot, pBmp)
            Gdip_DisposeImage(pBmp)

            if (MB_IsGiftReceivedPopup(shot)) {
                AdbShell(serial, "input keyevent 111")
                Sleep, 900
                sawReceivedPopup := true
                if (!hasPacks) {
                    rePi := MB_ReadPresentsRam(serial)
                    if (IsObject(rePi) && rePi.ok && !rePi.hasClaimable) {
                        nonPackDone := true
                        break
                    }
                    if (GrabDeviceShot(serial, shot)) {
                        pChk := LoadShotBmp(shot)
                        if (pChk) {
                            stillActive := MB_GiftHasActiveClaimAll(shot, pChk)
                            Gdip_DisposeImage(pChk)
                            if (!stillActive) {
                                nonPackDone := true
                                break
                            }
                        }
                    }
                }
                continue
            }

            isGift := MB_IsGiftScreenVisible(shot)
            if (!isGift && !isHome) {
                leftGifts := true
                break
            }

            if (!hasPacks && (sawReceivedPopup || (A_TickCount - claimTick) >= 2500) && isGift && !activeBtn) {
                nonPackDone := true
                break
            }

            if (!retapped && isGift && (A_TickCount - claimTick) >= 4500) {
                Tap(serial, 405, 761)
                retapped := true
            }
        }

        if (nonPackDone) {
            outBatches++
            AdbShell(serial, "input keyevent 111")
            Sleep, 500
            return true
        }

        if (leftGifts) {
            ; Wait briefly so server commits ClaimPresentBox before force-stop fast-skip
            Sleep, 1200
            outBatches++
            MB_UpdateOverlay("Gift batch #" . outBatches . " claimed", "Restarting app (bot fast-skip)", "4ADE80")
            if (!MB_RestartAppToHome(serial, 50000)) {
                errMsg := "App restart after gift claim timed out."
                return false
            }
            if (IsObject(pi) && pi.ok && !moreLikely)
                return true
            continue
        }

        ; No transition observed after Claim All
        errMsg := "Gift Box Claim All did not trigger a claim response."
        AdbShell(serial, "input keyevent 111")
        Sleep, 500
        return false
    }
    return true
}

RunExpertRandomFarm() {
    global g_TargetSerial, g_TargetInstance, g_PlanFingerprint, g_FarmConfig
    global g_Running, g_Paused, g_StopRequested, g_StopAfterRun, g_PrefsPath, g_Pkg
    global g_FarmWins, g_FarmTargetWins, g_FarmStartTick, g_FarmTotalSec, g_FarmRowColors
    global g_FarmAvgSec, g_FarmRph, g_FarmCachedTapY, g_mbHudDeckLabel, g_FarmEventHist
    global g_LastPushedHex, g_EnableSpeed3x, g_AutoClaimGifts, g_FarmWinsSinceGift
    global uiChkOwned, uiDelayEdit

    Gui, MainB:Submit, NoHide
    if (!IsObject(g_FarmConfig) || g_PlanFingerprint != CurrentPlanFingerprint()) {
        SetStateBadge("LOADING", "7AA2F7")
        if (!RefreshFarmTarget(true)) {
            SetStateBadge("ERROR", "E06C75")
            return
        }
    }
    if (!IsObject(g_FarmConfig) || g_FarmConfig.battleId = "") {
        SetStatus("No Expert Random Battle available to farm.", "E06C75")
        SetStateBadge("ERROR", "E06C75")
        return
    }
    if (g_FarmConfig.skelHex = "" || !FileExist(g_FarmConfig.skelHex)) {
        SetStatus("Selected skeleton file missing: " . g_FarmConfig.skelHex, "E06C75")
        SetStateBadge("ERROR", "E06C75")
        return
    }
    if (uiChkOwned && g_FarmConfig.skelMissing > 0) {
        SetStatus("No 100%-owned skeleton found (missing " . g_FarmConfig.skelMissing . " card(s)). Capture one or uncheck 'Only cards owned by Main'.", "E06C75")
        SetStateBadge("ERROR", "E06C75")
        return
    }
    resErr := ""
    if (!CheckDeviceResolution(g_TargetSerial, resErr)) {
        SetStatus(resErr, "E06C75")
        SetStateBadge("ERROR", "E06C75")
        return
    }
    if (!g_FarmConfig.campaignActive) {
        closeStr := (g_FarmConfig.campaignClose != "") ? (" (ended " . FormatUtcCompact(g_FarmConfig.campaignClose) . ")") : ""
        MsgBox, 0x24, Farm Expert Random, Promo drop campaign is currently inactive%closeStr%. Continue farming Expert Random anyway?
        IfMsgBox, No
            return
    }

    targetWins := GetFarmTargetWins()
    delaySec := (uiDelayEdit + 0 >= 0) ? (uiDelayEdit + 0) : 1
    g_Running := true
    g_Paused := false
    g_StopRequested := false
    g_StopAfterRun := false
    g_FarmWins := 0
    g_FarmTotalSec := 0
    g_FarmAvgSec := 0
    g_FarmRph := 0
    g_FarmStartTick := A_TickCount
    g_FarmRowColors := {}
    g_FarmCachedTapY := 0
    g_LastPushedHex := ""

    g_FarmEventHist := LoadFarmHistory(MB_GetFarmEventKey(g_FarmConfig), g_TargetInstance)
    g_FarmWinsSinceGift := IsObject(g_FarmEventHist) ? g_FarmEventHist.winsSinceGift : 0
    MB_UptimeStart(IsObject(g_FarmEventHist) ? g_FarmEventHist.totalSec : 0)
    Gui, MainB:Default
    LV_Delete()
    UpdateFarmSummaryChips(g_FarmConfig, 0, targetWins, 0, 0)
    UpdateFarmLiveRow("RUN", g_FarmConfig.title, g_FarmConfig.skelName, "Starting session", 0x4ADE80)
    UpdateFarmDustRow(g_FarmConfig, 0, 0, targetWins)
    UpdateFarmHistRow(g_FarmConfig, g_FarmEventHist)
    g_mbHudDeckLabel := g_FarmConfig.skelName

    SetStateBadge("FARMING", "4ADE80")
    GuiControl, MainB:Disable, uiBtnRefresh
    GuiControl, MainB:Disable, uiBtnStart
    GuiControl, MainB:Disable, uiBtnCapture
    GuiControl, MainB:Disable, uiInstDDL
    GuiControl, MainB:Disable, uiModeDDL
    GuiControl, MainB:Disable, uiChkStepUp
    GuiControl, MainB:Disable, uiChkRandom
    GuiControl, MainB:Disable, uiChkInfinite
    GuiControl, MainB:Disable, uiChkOwned
    GuiControl, MainB:Disable, uiChkSpeed3x
    GuiControl, MainB:Disable, uiChkAutoClaimGifts
    GuiControl, MainB:Disable, uiAutoClaimEveryEdit
    GuiControl, MainB:Disable, uiDelayEdit
    GuiControl, MainB:Disable, uiFarmTargetEdit
    GuiControl, MainB:Enable, uiBtnPause
    GuiControl, MainB:Enable, uiBtnStop

    ; Hide main GUI right after start (reopen anytime via HUD GUI button or tray)
    Gui, MainB:Hide
    MB_UpdateOverlay("Starting farm", g_mbHudDeckLabel, "4ADE80")
    MB_RefreshFarmHudMetrics()
    MB_SyncHudButtons()
    if (g_EnableSpeed3x)
        MB_SetGameSpeed(g_TargetInstance, 3)

    runObj := {index: 1, kind: "random", diff: "Expert", battleId: g_FarmConfig.battleId, title: g_FarmConfig.title, skel: g_FarmConfig.skelName, hexPath: g_FarmConfig.skelHex, tasks: "Promo Farm"}
    consecErrors := 0
    inLobby := false
    landedInPrep := false
    hadError := false
    lastErr := ""

    try {
        if (g_AutoClaimGifts && WaitPausedOrStop() && !g_StopRequested) {
            UpdateFarmLiveRow("GIFT", g_FarmConfig.title, g_FarmConfig.skelName, "Checking Gift Box...", 0x7AA2F7)
            startupBatches := 0
            giftErr := ""
            MB_DrainGiftBox(g_TargetSerial, true, startupBatches, giftErr)
            if (startupBatches > 0) {
                g_FarmWinsSinceGift := 0
                ResetFarmWinsSinceGift(g_FarmConfig, g_TargetInstance)
                AppendFarmEventRow("GIFT", g_FarmConfig.title, g_FarmConfig.skelName, "Startup drain: claimed " . startupBatches . " batch(es)", 0x4ADE80)
            }
            if (giftErr != "" && !g_StopRequested) {
                AppendFarmEventRow("GIFT", g_FarmConfig.title, g_FarmConfig.skelName, "Warning: " . giftErr, 0xE5C07B)
            }
            inLobby := false
            landedInPrep := false
            g_FarmCachedTapY := 0
            if (!g_StopRequested) {
                MB_UptimeStart(IsObject(g_FarmEventHist) ? g_FarmEventHist.totalSec : 0)
                g_FarmStartTick := A_TickCount
                MB_RefreshOverlayUptime()
            }
        }
        while (WaitPausedOrStop() && !g_StopAfterRun && (targetWins = 0 || g_FarmWins < targetWins)) {
            runStartTick := A_TickCount
            targetLabel := (targetWins > 0) ? ((g_FarmWins + 1) . "/" . targetWins) : ("#" . (g_FarmWins + 1))
            SetStatus("Farming win " . targetLabel . ": " . g_FarmConfig.title . " [" . g_FarmConfig.skelName . "]", "7AA2F7")

            stepErr := ""
            if (landedInPrep) {
                pChk := GrabFrameBmp(g_TargetSerial)
                if (pChk) {
                    stillPrep := IsPrepScreenOpen(pChk)
                    Gdip_DisposeImage(pChk)
                    if (!stillPrep)
                        landedInPrep := false
                } else {
                    landedInPrep := false
                }
            }

            if (!landedInPrep) {
                if (!inLobby) {
                    MB_UpdateOverlay("Entering lobby", g_mbHudDeckLabel, "4ADE80")
                    if (!EnterCategoryLobby(g_TargetSerial, "random")) {
                        if (g_StopRequested)
                            break
                        stepErr := "Failed to enter random lobby."
                    } else {
                        inLobby := true
                    }
                }
                if (stepErr = "") {
                    MB_UpdateOverlay("Opening Expert", g_mbHudDeckLabel, "4ADE80")
                    if (!OpenTargetBattle(g_TargetSerial, runObj.battleId, runObj.title, runObj.diff, "random", g_FarmCachedTapY, true)) {
                        if (g_StopRequested)
                            break
                        stepErr := "Failed to open battle: " . runObj.title
                        inLobby := false
                        g_FarmCachedTapY := 0
                    }
                }
            }

            nextLandedInPrep := false
            if (stepErr = "") {
                runErr := ""
                if (!ExecuteFastRun(g_TargetSerial, runObj, delaySec, runErr, true, nextLandedInPrep)) {
                    if (g_StopRequested)
                        break
                    stepErr := (runErr != "") ? runErr : ("Run failed on " . runObj.title)
                    inLobby := false
                    landedInPrep := false
                    g_FarmCachedTapY := 0
                    g_LastPushedHex := ""
                }
            }

            if (stepErr != "") {
                if (g_StopAfterRun) {
                    AdbShell(g_TargetSerial, "rm -f " . g_PrefsPath)
                    break
                }
                consecErrors++
                if (consecErrors >= 3) {
                    UpdateFarmLiveRow("FAIL", g_FarmConfig.title, g_FarmConfig.skelName, stepErr, 0xE06C75)
                    AppendFarmEventRow("FAIL", g_FarmConfig.title, g_FarmConfig.skelName, stepErr . " (3/3 exhausted)", 0xE06C75)
                    MB_UpdateOverlay("FAIL (3/3 retries exhausted)", stepErr, "E06C75")
                    hadError := true
                    lastErr := stepErr
                    break
                }
                AppendFarmEventRow("RETRY", g_FarmConfig.title, g_FarmConfig.skelName, stepErr . " (" . consecErrors . "/3)", 0xE5C07B)
                SetStatus("Transient error (" . consecErrors . "/3): " . stepErr . " - recovering...", "E5C07B")
                MB_UpdateOverlay("Retry " . consecErrors . "/3 | Recovering", stepErr, "E5C07B")
                inLobby := false
                landedInPrep := false
                g_FarmCachedTapY := 0
                g_LastPushedHex := ""
                AdbShell(g_TargetSerial, "rm -f " . g_PrefsPath)
                prChk := AdbShell(g_TargetSerial, "pidof " . g_Pkg . " 2>/dev/null || echo")
                if (Trim(StrReplace(prChk.stdout, "`r"), "`n ") = "")
                    AdbShell(g_TargetSerial, "am start -n " . g_Pkg . "/com.unity3d.player.UnityPlayerActivity")
                Loop, 10 {
                    if (!WaitPausedOrStop())
                        break
                    Sleep, 250
                }
                if (g_EnableSpeed3x)
                    MB_SetGameSpeed(g_TargetInstance, 3)
                continue
            }

            consecErrors := 0
            landedInPrep := nextLandedInPrep
            inLobby := !nextLandedInPrep
            g_FarmWins++
            runSec := Round((A_TickCount - runStartTick) / 1000.0, 1)
            g_FarmEventHist := RecordFarmHistoryWin(g_FarmConfig, g_TargetInstance, runSec, (g_FarmWins = 1))
            g_FarmWinsSinceGift := IsObject(g_FarmEventHist) ? g_FarmEventHist.winsSinceGift : (g_FarmWinsSinceGift + 1)
            g_FarmTotalSec += runSec
            g_FarmAvgSec := Round(g_FarmTotalSec / g_FarmWins, 1)
            elapsedHr := Max(0.001, MB_GetSessionUptimeSec() / 3600.0)
            g_FarmRph := Round(g_FarmWins / elapsedHr, 1)
            promos := g_FarmConfig.campaignActive ? Round(g_FarmWins * g_FarmConfig.dropPct / 100.0) : 0
            f := CalcPromoDustForecast(g_FarmWins, g_FarmRph, g_FarmConfig.campaignActive ? g_FarmConfig.dropPct : 0, targetWins)

            liveDetail := g_FarmWins . " wins | " . Round(g_FarmAvgSec) . "s avg | " . Round(g_FarmRph) . "/h" . (g_FarmConfig.campaignActive ? (" | " . FormatDustCompact(f.earned) . " dust") : "")
            UpdateFarmLiveRow("RUN", g_FarmConfig.title, g_FarmConfig.skelName, liveDetail, 0x4ADE80)
            UpdateFarmDustRow(g_FarmConfig, g_FarmWins, g_FarmRph, targetWins)
            UpdateFarmHistRow(g_FarmConfig, g_FarmEventHist)
            UpdateFarmSummaryChips(g_FarmConfig, g_FarmWins, targetWins, g_FarmAvgSec, g_FarmRph)
            MB_UpdateOverlay("Last win: " . Round(runSec) . "s", g_mbHudDeckLabel, "4ADE80")
            MB_RefreshFarmHudMetrics()

            claimEvery := GetAutoClaimGiftEvery()
            if (g_AutoClaimGifts && !g_StopAfterRun && !g_StopRequested && (targetWins = 0 || g_FarmWins < targetWins) && g_FarmWinsSinceGift >= claimEvery) {
                midBatches := 0
                giftErr := ""
                MB_DrainGiftBox(g_TargetSerial, false, midBatches, giftErr)
                g_FarmWinsSinceGift := 0
                ResetFarmWinsSinceGift(g_FarmConfig, g_TargetInstance)
                if (midBatches > 0)
                    AppendFarmEventRow("GIFT", g_FarmConfig.title, g_FarmConfig.skelName, "Auto-claimed " . midBatches . " batch(es) at win #" . g_FarmWins, 0x4ADE80)
                if (giftErr != "" && !g_StopRequested)
                    AppendFarmEventRow("GIFT", g_FarmConfig.title, g_FarmConfig.skelName, "Warning: " . giftErr, 0xE5C07B)
                inLobby := false
                landedInPrep := false
                g_FarmCachedTapY := 0
            }
        }
    } catch e {
        lastErr := "Unexpected error: " . (IsObject(e) ? e.Message : e)
        hadError := true
    } finally {
        MB_UptimeStop()
        MB_RefreshOverlayUptime()
        g_Running := false
        g_Paused := false
        if (g_EnableSpeed3x)
            MB_SetGameSpeed(g_TargetInstance, 1)
        GuiControl, MainB:, uiBtnPause, Pause
        Ui_ClearButtonAccent("MainB", "uiBtnPause")
        GuiControl, MainB:Disable, uiBtnPause
        GuiControl, MainB:, uiBtnStop, Stop
        Ui_SetButtonAccent("MainB", "uiBtnStop", 0x531F22, 0x6E2A2A, 0x3D1619, 0x8F383D, 0xC45858)
        GuiControl, MainB:Disable, uiBtnStop
        GuiControl, MainB:Enable, uiBtnRefresh
        GuiControl, MainB:Enable, uiBtnStart
        GuiControl, MainB:Enable, uiBtnCapture
        GuiControl, MainB:Enable, uiInstDDL
        GuiControl, MainB:Enable, uiModeDDL
        GuiControl, MainB:Enable, uiChkOwned
        GuiControl, MainB:Enable, uiChkSpeed3x
        GuiControl, MainB:Enable, uiDelayEdit
        SyncModeUiState()
        MB_SyncHudButtons()
    }

    promosFinal := g_FarmConfig.campaignActive ? Round(g_FarmWins * g_FarmConfig.dropPct / 100.0) : 0
    fFinal := CalcPromoDustForecast(g_FarmWins, g_FarmRph, g_FarmConfig.campaignActive ? g_FarmConfig.dropPct : 0, targetWins)
    dustSuffix := (g_FarmConfig.campaignActive && fFinal.earned > 0) ? (", " . FormatDustCompact(fFinal.earned) . " dust") : ""
    promoSuffix := g_FarmConfig.campaignActive ? (", " . promosFinal . " promo(s)") : ""
    avgSuffix := (g_FarmWins > 0) ? (", " . Round(g_FarmAvgSec) . "s avg") : ""
    UpdateFarmDustRow(g_FarmConfig, g_FarmWins, g_FarmRph, targetWins)
    MB_RefreshFarmHudMetrics()
    if (g_StopAfterRun)
        MB_ExitCleanly()
    if (hadError) {
        SetStatus("Farm error: " . lastErr . " (" . g_FarmWins . " wins" . promoSuffix . dustSuffix . avgSuffix . ")", "E06C75")
        SetStateBadge("ERROR", "E06C75")
        MB_UpdateOverlay("Error: " . lastErr, g_mbHudDeckLabel, "E06C75")
        return
    }
    if (g_StopRequested) {
        UpdateFarmLiveRow("STOP", g_FarmConfig.title, g_FarmConfig.skelName, "Stopped | " . g_FarmWins . " wins" . dustSuffix, 0xE5C07B)
        SetStatus("Farm stopped after " . g_FarmWins . " win(s)" . promoSuffix . dustSuffix . avgSuffix . ".", "E5C07B")
        SetStateBadge("STOPPED", "E5C07B")
        MB_UpdateOverlay("Stopped", g_mbHudDeckLabel, "E5C07B")
        return
    }
    UpdateFarmLiveRow("DONE", g_FarmConfig.title, g_FarmConfig.skelName, "Done | " . g_FarmWins . " wins" . dustSuffix . avgSuffix, 0x6CC644)
    SetStatus("Farm target reached: " . g_FarmWins . " win(s)" . promoSuffix . dustSuffix . avgSuffix . ".", "6CC644")
    SetStateBadge("DONE", "6CC644")
    MB_UpdateOverlay("Target reached", g_mbHudDeckLabel, "6CC644")
}

OnRefreshPlan:
    if (g_Running)
        return
    if (g_RunMode = "farm") {
        SetStateBadge("LOADING", "7AA2F7")
        if (!RefreshFarmTarget(false))
            SetStateBadge("ERROR", "E06C75")
        return
    }
    SetStateBadge("PLANNING", "7AA2F7")
    if (!RefreshAndPlan())
        SetStateBadge("ERROR", "E06C75")
return

OnStart:
    if (g_Running)
        return
    if (g_RunMode = "farm") {
        RunExpertRandomFarm()
        return
    }
    Gui, MainB:Submit, NoHide
    if (g_PlanRuns.Length() = 0 || g_PlanFingerprint != CurrentPlanFingerprint()) {
        SetStateBadge("PLANNING", "7AA2F7")
        if (!RefreshAndPlan()) {
            SetStateBadge("ERROR", "E06C75")
            return
        }
    }
    if (g_PlanRuns.Length() = 0) {
        SetStatus("Nothing pending! All active tasks are complete.", "6CC644")
        SetStateBadge("ALL DONE", "6CC644")
        return
    }
    resErr := ""
    if (!CheckDeviceResolution(g_TargetSerial, resErr)) {
        SetStatus(resErr, "E06C75")
        SetStateBadge("ERROR", "E06C75")
        return
    }

    delaySec := (uiDelayEdit + 0 >= 0) ? (uiDelayEdit + 0) : 5
    g_Running := true
    g_Paused := false
    g_StopRequested := false
    g_StopAfterRun := false
    SetStateBadge("RUNNING", "4ADE80")
    GuiControl, MainB:Disable, uiBtnRefresh
    GuiControl, MainB:Disable, uiBtnStart
    GuiControl, MainB:Disable, uiBtnCapture
    GuiControl, MainB:Disable, uiInstDDL
    GuiControl, MainB:Disable, uiModeDDL
    GuiControl, MainB:Disable, uiChkStepUp
    GuiControl, MainB:Disable, uiChkRandom
    GuiControl, MainB:Disable, uiChkInfinite
    GuiControl, MainB:Disable, uiChkOwned
    GuiControl, MainB:Disable, uiChkSpeed3x
    GuiControl, MainB:Disable, uiChkAutoClaimGifts
    GuiControl, MainB:Disable, uiAutoClaimEveryEdit
    GuiControl, MainB:Disable, uiDelayEdit
    GuiControl, MainB:Disable, uiFarmTargetEdit
    GuiControl, MainB:Enable, uiBtnPause
    GuiControl, MainB:Enable, uiBtnStop

    ; Hide main GUI right after start (reopen anytime via HUD GUI button or tray)
    Gui, MainB:Hide
    MB_UptimeStart(0)
    MB_UpdateOverlay("BattleTry Plan starting", "0 / " . g_PlanRuns.Length() . " runs", "4ADE80")
    MB_SetMetricsPanel({cards: [{label: "RUNS", sub: "", val: "0/" . g_PlanRuns.Length(), valCol: Ui_RgbToBgr(0x4ADE80)}
            , {label: "PACE", sub: "", val: "--", valCol: Ui_RgbToBgr(0x7AA2F7)}
            , {label: "ETA", sub: "", val: "--", valCol: Ui_RgbToBgr(0xE5C07B)}]})
    MB_SyncHudButtons()
    if (g_EnableSpeed3x)
        MB_SetGameSpeed(g_TargetInstance, 3)

    okCnt := 0
    hadError := false
    lastErr := ""
    currentKind := ""
    planStartTick := A_TickCount
    planTotalSec := 0
    try {
        Gui, MainB:Default
        for idx, runObj in g_PlanRuns {
            if (!WaitPausedOrStop())
                break
            rStartTick := A_TickCount
            LV_Modify(0, "-Select")
            LV_Modify(idx, "Select Focus Vis")
            SetStatus("Run " . idx . "/" . g_PlanRuns.Length() . ": " . runObj.title . " [" . runObj.skel . "] -> " . runObj.tasks, "7AA2F7")
            MB_UpdateOverlay("Run " . idx . "/" . g_PlanRuns.Length() . " | " . runObj.title, runObj.skel . " | " . runObj.tasks, "4ADE80")
            if (currentKind != runObj.kind) {
                if (!EnterCategoryLobby(g_TargetSerial, runObj.kind)) {
                    lastErr := "Failed to enter " . runObj.kind . " lobby."
                    hadError := true
                    break
                }
                currentKind := runObj.kind
            }
            if (!OpenTargetBattle(g_TargetSerial, runObj.battleId, runObj.title, runObj.diff, runObj.kind)) {
                lastErr := "Failed to open battle: " . runObj.title
                hadError := true
                break
            }
            runErr := ""
            if (!ExecuteFastRun(g_TargetSerial, runObj, delaySec, runErr)) {
                if (g_StopRequested)
                    break
                lastErr := (runErr != "") ? runErr : ("Run failed on " . runObj.title)
                hadError := true
                currentKind := ""
                break
            }
            okCnt++
            planTotalSec += Round((A_TickCount - rStartTick) / 1000.0, 1)
            pAvg := Round(planTotalSec / okCnt, 1)
            pRph := Round(okCnt / Max(0.001, MB_GetSessionUptimeSec() / 3600.0), 1)
            pEta := (okCnt < g_PlanRuns.Length()) ? FormatDurationCompact((g_PlanRuns.Length() - okCnt) * pAvg) : "0s"
            MB_SetMetricsPanel({cards: [{label: "RUNS", sub: "", val: okCnt . "/" . g_PlanRuns.Length(), valCol: Ui_RgbToBgr(0x4ADE80)}
                    , {label: "PACE", sub: Round(pAvg) . "s", subCol: Ui_RgbToBgr(0x9AA4B4), val: Round(pRph) . "/h", valCol: Ui_RgbToBgr(0x7AA2F7)}
                    , {label: "ETA", sub: "", val: pEta, valCol: Ui_RgbToBgr(0xE5C07B)}]})
            if (g_StopAfterRun)
                break
        }
    } catch e {
        lastErr := "Unexpected error: " . (IsObject(e) ? e.Message : e)
        hadError := true
    } finally {
        MB_UptimeStop()
        MB_RefreshOverlayUptime()
        g_Running := false
        g_Paused := false
        if (g_EnableSpeed3x)
            MB_SetGameSpeed(g_TargetInstance, 1)
        GuiControl, MainB:, uiBtnPause, Pause
        Ui_ClearButtonAccent("MainB", "uiBtnPause")
        GuiControl, MainB:Disable, uiBtnPause
        GuiControl, MainB:, uiBtnStop, Stop
        Ui_SetButtonAccent("MainB", "uiBtnStop", 0x531F22, 0x6E2A2A, 0x3D1619, 0x8F383D, 0xC45858)
        GuiControl, MainB:Disable, uiBtnStop
        GuiControl, MainB:Enable, uiBtnRefresh
        GuiControl, MainB:Enable, uiBtnStart
        GuiControl, MainB:Enable, uiBtnCapture
        GuiControl, MainB:Enable, uiInstDDL
        GuiControl, MainB:Enable, uiModeDDL
        GuiControl, MainB:Enable, uiChkOwned
        GuiControl, MainB:Enable, uiChkSpeed3x
        GuiControl, MainB:Enable, uiDelayEdit
        SyncModeUiState()
        MB_SyncHudButtons()
    }

    if (g_StopAfterRun)
        MB_ExitCleanly()
    if (hadError) {
        SetStatus(lastErr . " (completed " . okCnt . "/" . g_PlanRuns.Length() . ")", "E06C75")
        SetStateBadge("ERROR", "E06C75")
        MB_UpdateOverlay("ERROR: " . lastErr, "Completed " . okCnt . "/" . g_PlanRuns.Length() . " runs", "E06C75")
        return
    }
    if (g_StopRequested) {
        SetStatus("Stopped after " . okCnt . "/" . g_PlanRuns.Length() . " run(s).", "E5C07B")
        SetStateBadge("STOPPED", "E5C07B")
        MB_UpdateOverlay("STOPPED", "Completed " . okCnt . "/" . g_PlanRuns.Length() . " runs", "E5C07B")
        return
    }

    SetStatus("Finished " . okCnt . "/" . g_PlanRuns.Length() . " planned run(s). Re-reading RAM status...", "9AA0A6")
    SetStateBadge("PLANNING", "7AA2F7")
    MB_UpdateOverlay("DONE: Finished " . okCnt . "/" . g_PlanRuns.Length() . " runs", "Refreshing RAM status...", "6CC644")
    if (!RefreshAndPlan())
        SetStateBadge("ERROR", "E06C75")
return

OnPause:
    if (!g_Running)
        return
    g_Paused := !g_Paused
    MB_UptimeSetPaused(g_Paused)
    GuiControl, MainB:, uiBtnPause, % g_Paused ? "Resume" : "Pause"
    if (g_Paused) {
        Ui_SetButtonAccent("MainB", "uiBtnPause", 0x6E5625, 0x85682D, 0x57431D, 0xE5C07B, 0xF0D290)
        SetStateBadge("PAUSED", "E5C07B")
        SetStatus("Paused.", "E5C07B")
        MB_UpdateOverlay("Paused", (g_RunMode = "farm") ? g_mbHudDeckLabel : "Click Resume to continue", "E5C07B")
    } else {
        Ui_ClearButtonAccent("MainB", "uiBtnPause")
        SetStateBadge((g_RunMode = "farm") ? "FARMING" : "RUNNING", "4ADE80")
        SetStatus("Resumed.", "7AA2F7")
        MB_UpdateOverlay("Resumed", (g_RunMode = "farm") ? g_mbHudDeckLabel : "Running BattleTry plan", "4ADE80")
    }
    MB_SyncHudButtons()
return

OnStop:
    if (!g_Running || g_StopAfterRun)
        return
    g_StopAfterRun := true
    if (g_Paused) {
        g_Paused := false
        MB_UptimeSetPaused(false)
        GuiControl, MainB:, uiBtnPause, Pause
        Ui_ClearButtonAccent("MainB", "uiBtnPause")
    }
    GuiControl, MainB:, uiBtnStop, Stopping
    GuiControl, MainB:Disable, uiBtnStop
    Ui_SetButtonAccent("MainB", "uiBtnStop", 0x6E5625, 0x85682D, 0x57431D, 0xE5C07B, 0xF0D290)
    SetStateBadge("STOPPING", "E5C07B")
    SetStatus("Stopping after current win...", "E5C07B")
    curLine1 := (g_mbOverlayLastL1 != "") ? g_mbOverlayLastL1 : "Finishing run"
    MB_UpdateOverlay(curLine1, "Stopping after win", "E5C07B")
    MB_SyncHudButtons()
return

OnCaptureSkeleton:
    global g_TargetInstance, g_TargetSerial, g_SkelDir, g_DataDir, g_PlannerExe, g_HelperBin, g_AdbExe, g_OwnedJson
    if (g_Running)
        return
    Gui, MainB:Submit, NoHide
    if (!FileExist(g_PlannerExe)) {
        SetStatus("Missing planner binary: " . g_PlannerExe, "E06C75")
        SetStateBadge("ERROR", "E06C75")
        return
    }
    if (!FileExist(g_HelperBin)) {
        SetStatus("Missing helper binary: " . g_HelperBin, "E06C75")
        SetStateBadge("ERROR", "E06C75")
        return
    }
    metaPath := g_DataDir . "\card_meta.json"
    if (!FileExist(metaPath)) {
        SetStatus("card_meta.json missing. Run Refresh & Plan first.", "E06C75")
        SetStateBadge("ERROR", "E06C75")
        return
    }
    FileCreateDir, %g_SkelDir%

    g_TargetInstance := uiInstDDL
    g_TargetSerial := ResolveInstanceSerial(g_TargetInstance, true)
    if (g_TargetSerial = "") {
        SetStatus("Instance '" . g_TargetInstance . "' not found or not running.", "E06C75")
        SetStateBadge("ERROR", "E06C75")
        return
    }
    if (!AdbEnsureRootAndHelper(g_TargetSerial)) {
        SetStateBadge("ERROR", "E06C75")
        return
    }
    InputBox, skelName, Capture Skeleton, Enter skeleton name (e.g. mono_grass_c3):, , 340, 140
    if (ErrorLevel || Trim(skelName) = "")
        return
    skelName := SanitizeFilename(skelName)
    localHex := g_SkelDir . "\" . skelName . ".hex"
    localJson := g_SkelDir . "\" . skelName . ".json"
    if (FileExist(localHex) || FileExist(localJson)) {
        MsgBox, 0x24, Capture Skeleton, Skeleton '%skelName%' already exists. Overwrite?
        IfMsgBox, No
            return
    }

    GuiControl, MainB:Disable, uiBtnRefresh
    GuiControl, MainB:Disable, uiBtnStart
    GuiControl, MainB:Disable, uiBtnCapture
    GuiControl, MainB:Disable, uiInstDDL
    okCapture := false
    summary := ""
    try {
        SetStateBadge("CAPTURING", "E5C07B")
        SetStatus("Watching " . g_TargetInstance . " for live battle... Play & WIN the battle now (up to 240s).", "E5C07B")
        remoteCap := "/data/local/tmp/cap_" . skelName . ".hex"
        w := AdbShell(g_TargetSerial, "/data/ptcgp/main-battle-helper watch-record --out " . remoteCap . " --timeout 240")
        if (w.exitCode != 0) {
            SetStatus("Capture failed: " . w.stderr, "E06C75")
            SetStateBadge("ERROR", "E06C75")
            return
        }
        pullRes := AdbPullFile(g_TargetSerial, remoteCap, localHex)
        if (pullRes.exitCode != 0) {
            SetStatus("Failed to pull captured hex (remote file kept at " . remoteCap . "): " . pullRes.stderr, "E06C75")
            SetStateBadge("ERROR", "E06C75")
            return
        }
        AdbShell(g_TargetSerial, "rm -f " . remoteCap)
        ownedFlag := (g_OwnedJson != "" && FileExist(g_OwnedJson)) ? (" --owned """ . g_OwnedJson . """") : ""
        a := ExecCapture("""" . g_PlannerExe . """ analyze-skeleton --name """ . skelName . """ --hex """ . localHex . """ --card-meta """ . metaPath . """" . ownedFlag . " --out """ . localJson . """")
        if (a.exitCode != 0) {
            SetStatus("Analyze failed for '" . skelName . "': " . Trim(a.stderr), "E06C75")
            SetStateBadge("ERROR", "E06C75")
            return
        }
        summary := Trim(StrReplace(a.stdout, "`r"), "`n ")
        okCapture := true
    } finally {
        GuiControl, MainB:Enable, uiBtnRefresh
        GuiControl, MainB:Enable, uiBtnStart
        GuiControl, MainB:Enable, uiBtnCapture
        GuiControl, MainB:Enable, uiInstDDL
    }
    if (!okCapture)
        return
    RefreshSkeletonSummary()
    if (RefreshAndPlan()) {
        SetStatus("Captured & applied '" . skelName . "': " . summary, "6CC644")
        SetStateBadge("READY", "6CC644")
    } else {
        SetStateBadge("ERROR", "E06C75")
    }
return
