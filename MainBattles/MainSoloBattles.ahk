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
global g_PlanRuns := []
global g_PlanFingerprint := ""

global uiInstDDL, uiChkStepUp, uiChkRandom, uiChkOwned, uiDelayEdit
global uiStatus, uiLV, uiBtnRefresh, uiBtnStart, uiBtnPause, uiBtnStop, uiBtnCapture, uiBtnClose
global uiStateBadge, uiSubHeader, uiHintText, uiSkelSummary
global g_mbMainHwnd, g_mbInstDDLHwnd, g_mbDelayHwnd, g_mbLVHwnd, g_mbChipsHwnd
global g_LastOwnedCnt := 0, g_LastTotalRuns := 0, g_LastUncoveredCnt := 0, g_HasPlan := false

; Parse optional /instance <name> and /owned <path>
Loop, % A_Args.Length() {
    if (A_Args[A_Index] = "/instance" && A_Index < A_Args.Length())
        g_TargetInstance := A_Args[A_Index + 1]
    else if (A_Args[A_Index] = "/owned" && A_Index < A_Args.Length())
        g_OwnedJson := A_Args[A_Index + 1]
}

DetectToolPaths()
BuildGui()
return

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
    global g_TargetInstance, uiChkOwned
    return g_TargetInstance . "|" . GetSelectedCategories() . "|" . (uiChkOwned ? "1" : "0")
}

InvalidatePlan(reason := "") {
    global g_PlanRuns, g_PlanFingerprint, g_HasPlan, g_LastTotalRuns, g_LastUncoveredCnt, g_LastOwnedCnt
    g_PlanRuns := []
    g_PlanFingerprint := ""
    g_HasPlan := false
    g_LastTotalRuns := 0
    g_LastUncoveredCnt := 0
    g_LastOwnedCnt := 0
    Gui, MainB:Default
    LV_Delete()
    UpdateSummaryChips(0, 0, 0, false)
    GuiControl, MainB:+c9AA0A6, uiHintText
    GuiControl, MainB:, uiHintText, % (reason != "") ? reason : "Click ""Refresh & Plan"" to read live RAM status and build a minimal run plan."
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
    global g_TargetInstance
    global uiInstDDL, uiChkStepUp, uiChkRandom, uiChkOwned, uiDelayEdit
    global uiStatus, uiLV, uiBtnRefresh, uiBtnStart, uiBtnPause, uiBtnStop, uiBtnCapture, uiBtnClose
    global uiStateBadge, uiSubHeader, uiHintText, uiSkelSummary
    global g_mbMainHwnd, g_mbInstDDLHwnd, g_mbDelayHwnd, g_mbLVHwnd, g_mbChipsHwnd

    dpiScale := A_ScreenDPI / 96.0
    Gui, MainB:Destroy
    Gui, MainB:New, +MinimizeBox -MaximizeBox +LastFound +Hwndg_mbMainHwnd, Main Solo Battles
    Gui, MainB:Color, 0B0C0E, 15171B
    Gui, MainB:Font, s9 Norm cWhite, Segoe UI

    ; === Left Column (x16, w268): Target, Categories, Safety, Actions, Skeletons ===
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
    Gui, MainB:Add, DropDownList, x16 y49 w268 +Hwndg_mbInstDDLHwnd gOnInstChanged Background15171B cWhite vuiInstDDL Choose%selIdx%, %ddlList%
    if (g_mbInstDDLHwnd) {
        SendMessage, 0x0153, -1, % Round(18 * dpiScale), , ahk_id %g_mbInstDDLHwnd%
        SendMessage, 0x0153, 0, % Round(22 * dpiScale), , ahk_id %g_mbInstDDLHwnd%
        SendMessage, 0x0160, % Round(268 * dpiScale), 0, , ahk_id %g_mbInstDDLHwnd%
    }

    Ui_AddSectionHeader("MainB", 16, 90, 268, "CATEGORIES", "7AA2F7")
    Gui, MainB:Font, s9 Norm cE8E8E8, Segoe UI
    Gui, MainB:Add, Checkbox, x16 y112 w268 h20 Checked gOnFilterChanged vuiChkStepUp, Step-Up Battles
    Gui, MainB:Add, Checkbox, x16 y138 w268 h20 Checked gOnFilterChanged vuiChkRandom, Random Battles

    Ui_AddSectionHeader("MainB", 16, 174, 268, "SAFETY && TIMING", "4ADE80")
    Gui, MainB:Font, s9 Norm cE8E8E8, Segoe UI
    Gui, MainB:Add, Checkbox, x16 y196 w268 h20 Checked gOnFilterChanged vuiChkOwned, Only cards owned by Main
    Gui, MainB:Add, Text, x16 y227 w196 +0x80 cE8E8E8, Delay between runs (s)
    Gui, MainB:Add, Edit, x222 y223 w62 h22 -E0x200 Number Right +Hwndg_mbDelayHwnd Background15171B cWhite vuiDelayEdit, 5
    Ui_AddInputFrame("MainB", 222, 223, 62, 22)
    Ui_PadEdit(g_mbDelayHwnd, 6, 3)
    Gui, MainB:Font, s8 Norm c9AA0A6, Segoe UI
    Gui, MainB:Add, Text, x16 y253 w268 +0x80 c9AA0A6, Checks live RAM ownership and exact copy count

    Ui_AddSectionHeader("MainB", 16, 286, 268, "ACTIONS", "7AA2F7")
    Gui, MainB:Font, s9 Bold cWhite, Segoe UI
    Gui, MainB:Add, Button, x16 y308 w268 h28 Default gOnRefreshPlan vuiBtnRefresh BackgroundTrans, Refresh && Plan
    Gui, MainB:Add, Button, x16 y344 w268 h28 gOnStart vuiBtnStart BackgroundTrans, Start
    Gui, MainB:Add, Button, x16 y380 w130 h26 Disabled gOnPause vuiBtnPause BackgroundTrans, Pause
    Gui, MainB:Add, Button, x154 y380 w130 h26 Disabled gOnStop vuiBtnStop BackgroundTrans, Stop

    Ui_AddSectionHeader("MainB", 16, 424, 268, "SKELETONS", "E5C07B")
    Gui, MainB:Font, s8 Norm c9AA0A6, Segoe UI
    Gui, MainB:Add, Text, x16 y442 w268 +0x80 c9AA0A6 vuiSkelSummary, Checking skeletons...
    Gui, MainB:Font, s9 Norm cWhite, Segoe UI
    Gui, MainB:Add, Button, x16 y462 w268 h26 gOnCaptureSkeleton vuiBtnCapture BackgroundTrans, Capture Skeleton

    ; === Vertical Divider ===
    Gui, MainB:Add, Progress, x298 y16 w1 h490 Background22262E c22262E, 100

    ; === Right Column (x312, w652): Header, Plan Summary Chips, Planned Runs ===
    Gui, MainB:Font, s12 Bold cWhite, Segoe UI
    Gui, MainB:Add, Text, x312 y14 w470 +0x4080, Main Solo Battles
    Gui, MainB:Font, s8 Bold c6CC644, Segoe UI
    Gui, MainB:Add, Text, x792 y18 w172 Right +0x80 vuiStateBadge, READY
    Gui, MainB:Font, s8 Norm cB8C4D0, Segoe UI
    Gui, MainB:Add, Text, x312 y38 w652 +0x80 vuiSubHeader, BattleTry planner and instant-clear runner

    Ui_AddSectionHeader("MainB", 312, 60, 652, "PLAN SUMMARY", "E5C07B")
    g_mbChipsHwnd := Ui_CreateDynamicChipCloud("MainB", 312, 78, 652, 44, "0B0C0E", 8)

    Ui_AddSectionHeader("MainB", 312, 128, 652, "PLANNED RUNS", "7AA2F7")
    Gui, MainB:Font, s8 Norm c9AA0A6, Segoe UI
    Gui, MainB:Add, Text, x312 y145 w652 +0x80 c9AA0A6 vuiHintText, Click "Refresh & Plan" to read live RAM status and build a minimal run plan.

    Gui, MainB:Font, s9 Norm cE8E8E8, Segoe UI
    Gui, MainB:Add, ListView, x312 y164 w652 h340 -Multi +AltSubmit -LV0x10 +0x8 +NoSortHdr -E0x200 +Border Background15171B cE8E8E8 +Hwndg_mbLVHwnd vuiLV, #|Cat|Diff|Battle|Skeleton|Tasks Covered

    ; === Bottom Action Bar ===
    Gui, MainB:Add, Progress, x16 y516 w948 h1 Background22262E c22262E, 100
    Gui, MainB:Font, s9 Norm c9AA0A6, Segoe UI
    Gui, MainB:Add, Text, x16 y531 w844 +0x80 c9AA0A6 vuiStatus, Ready.
    Gui, MainB:Font, s9 Norm cWhite, Segoe UI
    Gui, MainB:Add, Button, x878 y526 w86 h28 gMainBGuiClose vuiBtnClose BackgroundTrans, Close

    ; Apply PTCGPB dark theme & semantic button accents
    Ui_ApplyDarkTheme("MainB")
    if (g_mbDelayHwnd) {
        padPx := Round(6 * dpiScale)
        SendMessage, 0x00D3, 3, (padPx << 16) | padPx, , ahk_id %g_mbDelayHwnd% ; EM_SETMARGINS scaled by DPI
    }
    Ui_SetButtonAccent("MainB", "uiBtnRefresh", 0x20509B, 0x2A63BC, 0x193E7A, 0x4680D9, 0x669BEB)
    Ui_SetButtonAccent("MainB", "uiBtnStart",   0x134E3A, 0x18644B, 0x0F3D2D, 0x248263, 0x34D399)
    Ui_SetButtonAccent("MainB", "uiBtnStop",    0x531F22, 0x6E2A2A, 0x3D1619, 0x8F383D, 0xC45858)

    Gui, MainB:Show, w980 h566

    Ui_FitListViewCols(g_mbLVHwnd, [32, 62, 78, 148, 145, 0], 6)
    Ui_LockListViewHeader(g_mbLVHwnd)

    RefreshSkeletonSummary()
    UpdateSummaryChips(0, 0, 0, false)
}

MainBGuiClose:
    if (g_Running) {
        MsgBox, 0x24, Main Solo Battles, A run is currently in progress. Stop and close?
        IfMsgBox, No
            return
    }
    g_StopRequested := true
    g_Paused := false
    SafeFileDelete(g_DataDir . "\_screen.png")
    if (g_pToken)
        Gdip_Shutdown(g_pToken)
    ExitApp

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

OnInstChanged:
    Gui, MainB:Submit, NoHide
    if (uiInstDDL != g_TargetInstance) {
        g_TargetInstance := uiInstDDL
        InvalidatePlan("Target instance changed. Click ""Refresh & Plan"" to reload.")
        SetStatus("Target changed to " . g_TargetInstance . ". Refreshing required.", "9AA0A6")
        SetStateBadge("READY", "9AA0A6")
    }
return

OnFilterChanged:
    Gui, MainB:Submit, NoHide
    if (g_HasPlan && g_PlanFingerprint != CurrentPlanFingerprint()) {
        InvalidatePlan("Options changed. Click ""Refresh & Plan"" to rebuild the plan.")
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
        Sleep, 1500
        ExecCapture("""" . g_AdbExe . """ connect " . serial)
        chk2 := AdbShell(serial, "id -u; stat -c '%s' /data/ptcgp/main-battle-helper 2>/dev/null || echo 0")
        lines2 := StrSplit(Trim(StrReplace(chk2.stdout, "`r"), "`n "), "`n")
        uid := (lines2.Length() >= 1) ? Trim(lines2[1]) : ""
        remoteSz := (lines2.Length() >= 2) ? Trim(lines2[2]) : "0"
        if (chk2.exitCode != 0 || uid != "0") {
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

        SetStatus("Reading live BattleTry status from RAM on " . g_TargetInstance . "...", "7AA2F7")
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
    global g_UiDiffLabels
    n := SB_NormOcrText(diff)
    tier := ""
    out := []
    seen := {}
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
        for _, v in ["expert", "pro", "meister", "avanzada"
            , Chr(0x30A8) . Chr(0x30AD) . Chr(0x30B9) . Chr(0x30D1) . Chr(0x30FC) . Chr(0x30C8)
            , Chr(0xC5D1) . Chr(0xC2A4) . Chr(0xD37C) . Chr(0xD2B8)
            , Chr(0x7CBE) . Chr(0x82F1)]
            addKw.Call(v)
    } else if (n != "") {
        addKw.Call(n)
    }

    if (tier != "" && g_UiDiffLabels.HasKey(tier)) {
        for _, lbl in g_UiDiffLabels[tier]
            addKw.Call(lbl)
    }
    return out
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
    AdbShell(serial, "input tap " . x . " " . y)
}

ClosePrepToLobby(serial, timeoutMs := 6000) {
    global g_DataDir
    shot := g_DataDir . "\_screen.png"
    deadline := A_TickCount + timeoutMs
    nextTap := 0
    while (A_TickCount <= deadline) {
        if (!WaitPausedOrStop())
            return false
        if (GrabDeviceShot(serial, shot)) {
            pBmp := LoadShotBmp(shot)
            if (!pBmp) {
                Sleep, 150
                continue
            }
            prep := IsPrepScreenOpen(pBmp)
            lobby := IsCategoryLobby(pBmp)
            Gdip_DisposeImage(pBmp)
            if (!prep && lobby)
                return true
            if (prep && A_TickCount >= nextTap) {
                Tap(serial, 270, 912)
                nextTap := A_TickCount + 1000
            }
        }
        Sleep, 150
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
        if (GrabDeviceShot(serial, shot)) {
            pBmp := LoadShotBmp(shot)
            if (!pBmp) {
                Sleep, 200
                continue
            }
            lobby := IsCategoryLobby(pBmp)
            Gdip_DisposeImage(pBmp)
            if (lobby)
                return true
        }
        if (A_TickCount > deadline)
            return false
        if (A_TickCount >= nextTap) {
            Tap(serial, tapX, tapY)
            nextTap := A_TickCount + 1400
        }
        Sleep, 200
    }
}

FindVisibleBattleCardY(shotPath, titleCandidates, diffLabel, kind, ByRef lastBandsDbg := "") {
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
        filtered.Push(w)
    }
    if (filtered.Length() = 0) {
        lastBandsDbg := "no_valid_words"
        return 0
    }

    SB_SortOcrWordsReadingOrder(filtered)
    bands := []
    curBand := {minY: filtered[1].y, maxY: filtered[1].y + filtered[1].h, lastY: filtered[1].y, text: filtered[1].text}
    Loop, % filtered.Length() {
        if (A_Index = 1)
            continue
        w := filtered[A_Index]
        if ((w.y - curBand.lastY) > 60) {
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
        if (kind = "random") {
            if (diffMatched || CardTitleMatches(band.text, titleCandidates))
                return Max(425, Min(740, Round((band.minY + band.maxY) / 2) + 25))
            continue
        }
        if (!CardTitleMatches(band.text, titleCandidates))
            continue
        if (HasAnyDifficulty(band.text) && !diffMatched)
            continue
        cy := Round((band.minY + band.maxY) / 2)
        if (cy < 405 || cy > 760)
            continue
        return Max(425, Min(740, cy + 25))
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

OpenTargetBattle(serial, battleId, title, diffLabel, kind) {
    global g_DataDir
    shot := g_DataDir . "\_screen.png"
    titleCandidates := GetTitleCandidates(battleId, title)
    if (GrabDeviceShot(serial, shot)) {
        pBmp := LoadShotBmp(shot)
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
        Sleep, 600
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

    if (tapY <= 0)
        return false

    deadline := A_TickCount + 12000
    nextTap := 0
    Loop {
        if (!WaitPausedOrStop())
            return false
        if (GrabDeviceShot(serial, shot)) {
            pBmp := LoadShotBmp(shot)
            if (!pBmp) {
                Sleep, 200
                continue
            }
            prep := IsPrepScreenOpen(pBmp)
            Gdip_DisposeImage(pBmp)
            if (prep) {
                Sleep, 350
                GrabDeviceShot(serial, shot)
                if (!PrepTitleMatches(shot, titleCandidates)) {
                    ClosePrepToLobby(serial, 6000)
                    return false
                }
                return true
            }
        }
        if (A_TickCount > deadline)
            return false
        if (A_TickCount >= nextTap) {
            Tap(serial, 270, tapY)
            nextTap := A_TickCount + 1400
        }
        Sleep, 200
    }
}

AdvancePostVictoryToLobby(serial, kind, timeoutSec := 65, ByRef failReason := "") {
    global g_DataDir
    failReason := ""
    shot := g_DataDir . "\_screen.png"
    deadline := A_TickCount + (timeoutSec * 1000)
    cleanLobbyFrames := 0
    nextTap := 0
    lastPopupCheck := 0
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
        lobby := IsCategoryLobby(pBmp)
        prep := IsPrepScreenOpen(pBmp)
        Gdip_DisposeImage(pBmp)

        if (lobby) {
            cleanLobbyFrames++
            if (cleanLobbyFrames >= 2) {
                if (kind != "random") {
                    Sleep, 350
                    return true
                }
                watchEnd := A_TickCount + 2000
                while (A_TickCount <= watchEnd) {
                    if (!WaitPausedOrStop())
                        return false
                    if (GrabDeviceShot(serial, shot)) {
                        pBmp2 := LoadShotBmp(shot)
                        if (!pBmp2) {
                            Sleep, 150
                            continue
                        }
                        prep2 := IsPrepScreenOpen(pBmp2)
                        Gdip_DisposeImage(pBmp2)
                        if (prep2)
                            return ClosePrepToLobby(serial, 6000)
                    }
                    Sleep, 150
                }
                return true
            }
            Sleep, 250
            continue
        }
        cleanLobbyFrames := 0

        ; Periodically check for unexpected defeat or error dialog
        if (!prep && (A_TickCount - lastPopupCheck) >= 3500) {
            lastPopupCheck := A_TickCount
            popKind := IsErrorOrDefeatPopup(shot)
            if (popKind != "") {
                failReason := popKind . " screen detected after resume"
                return false
            }
        }

        if (A_TickCount >= nextTap) {
            if (prep) {
                Tap(serial, 270, 912)
                nextTap := A_TickCount + 1400
            } else {
                Tap(serial, 355, 905)
                nextTap := A_TickCount + 950
            }
        }
        Sleep, 200
    }
    failReason := "timed out returning to lobby"
    return false
}

ExecuteFastRun(serial, runObj, delaySec, ByRef errMsg := "") {
    global g_PrefsPath, g_Pkg, g_DataDir
    errMsg := ""
    shot := g_DataDir . "\_screen.png"

    pushRes := AdbPushFile(serial, runObj.hexPath, "/data/local/tmp/mb_run.hex")
    if (pushRes.exitCode != 0) {
        errMsg := "Failed to push run hex: " . pushRes.stderr
        return false
    }

    ; Ensure Auto is OFF before starting
    offDeadline := A_TickCount + 15000
    Loop {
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
        autoOn := IsAutoOn(pBmp)
        Gdip_DisposeImage(pBmp)
        if (!autoOn)
            break
        if (A_TickCount > offDeadline) {
            errMsg := "Could not turn Auto off."
            return false
        }
        Tap(serial, 485, 905)
        Sleep, 500
    }

    AdbShell(serial, "rm -f " . g_PrefsPath)
    Tap(serial, 270, 815)

    prefDeadline := A_TickCount + 45000
    nextBattleTap := A_TickCount + 2500
    prev := 0
    stable := 0
    stableSince := 0
    ready := false
    while (A_TickCount <= prefDeadline) {
        if (!WaitPausedOrStop())
            return false
        Sleep, 600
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
        if (sz > 1000 && GrabDeviceShot(serial, shot)) {
            pBmp := LoadShotBmp(shot)
            if (pBmp) {
                menuVis := IsBattleMenuVisible(pBmp)
                Gdip_DisposeImage(pBmp)
            }
        }
        if (sz > 1000 && stable >= 1 && menuVis) {
            ready := true
            break
        }
        if (sz > 1000 && stableSince > 0 && (A_TickCount - stableSince) >= 5000) {
            ready := true
            break
        }
        if (sz <= 1000 && A_TickCount >= nextBattleTap && GrabDeviceShot(serial, shot)) {
            pBmp := LoadShotBmp(shot)
            if (pBmp) {
                prep := IsPrepScreenOpen(pBmp)
                Gdip_DisposeImage(pBmp)
                if (prep) {
                    Tap(serial, 270, 815)
                    nextBattleTap := A_TickCount + 2500
                }
            }
        }
    }
    if (!ready) {
        AdbShell(serial, "rm -f " . g_PrefsPath)
        errMsg := "Timed out waiting for live battle prefs."
        return false
    }

    ; Force-stop and verify PID exited before mutating SoloBattleResumeUserPrefs
    AdbShell(serial, "am force-stop " . g_Pkg)
    stopDeadline := A_TickCount + 5000
    Loop {
        pr := AdbShell(serial, "pidof " . g_Pkg . " 2>/dev/null || echo")
        if (Trim(StrReplace(pr.stdout, "`r"), "`n ") = "")
            break
        if (A_TickCount > stopDeadline) {
            AdbShell(serial, "rm -f " . g_PrefsPath)
            errMsg := "Game process did not exit after force-stop."
            return false
        }
        AdbShell(serial, "am force-stop " . g_Pkg)
        Sleep, 400
    }
    Sleep, 300

    inj := AdbShell(serial, "/data/ptcgp/main-battle-helper battle --record /data/local/tmp/mb_run.hex")
    if (inj.exitCode != 0) {
        errMsg := "Helper inject failed: " . Trim(inj.stderr . " " . inj.stdout)
        AdbShell(serial, "rm -f " . g_PrefsPath)
        AdbShell(serial, "monkey -p " . g_Pkg . " -c android.intent.category.LAUNCHER 1")
        return false
    }

    AdbShell(serial, "monkey -p " . g_Pkg . " -c android.intent.category.LAUNCHER 1")
    Sleep, 2500

    bootDeadline := A_TickCount + 45000
    nextWelcomeTap := 0
    resumeFound := false
    while (A_TickCount <= bootDeadline) {
        if (!WaitPausedOrStop()) {
            AdbShell(serial, "rm -f " . g_PrefsPath)
            return false
        }
        if (GrabDeviceShot(serial, shot)) {
            pBmp := LoadShotBmp(shot)
            if (pBmp) {
                isRes := IsResumePopupOpen(pBmp)
                Gdip_DisposeImage(pBmp)
                if (isRes) {
                    resumeFound := true
                    break
                }
            }
        }
        if (A_TickCount >= nextWelcomeTap) {
            Tap(serial, 270, 800)
            nextWelcomeTap := A_TickCount + 2500
        }
        Sleep, 350
    }
    if (!resumeFound) {
        AdbShell(serial, "rm -f " . g_PrefsPath)
        errMsg := "Timed out waiting for Resume battle popup."
        return false
    }

    confirmDeadline := A_TickCount + 10000
    nextTap := 0
    while (A_TickCount <= confirmDeadline) {
        if (!WaitPausedOrStop())
            return false
        if (GrabDeviceShot(serial, shot)) {
            pBmp := LoadShotBmp(shot)
            if (!pBmp) {
                Sleep, 250
                continue
            }
            popupUp := IsResumePopupOpen(pBmp)
            Gdip_DisposeImage(pBmp)
            if (!popupUp)
                break
        }
        if (A_TickCount >= nextTap) {
            Tap(serial, 388, 638)
            nextTap := A_TickCount + 1500
        }
        Sleep, 250
    }

    Sleep, 4000
    advErr := ""
    if (!AdvancePostVictoryToLobby(serial, runObj.kind, 65, advErr)) {
        errMsg := (advErr != "") ? advErr : "Failed advancing post-victory to lobby."
        return false
    }

    if (delaySec > 0) {
        ms := delaySec * 1000
        endTick := A_TickCount + ms
        while (A_TickCount < endTick && WaitPausedOrStop())
            Sleep, 250
    }
    return true
}

OnRefreshPlan:
    if (g_Running)
        return
    SetStateBadge("PLANNING", "7AA2F7")
    if (!RefreshAndPlan())
        SetStateBadge("ERROR", "E06C75")
return

OnStart:
    if (g_Running)
        return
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
    SetStateBadge("RUNNING", "4ADE80")
    GuiControl, MainB:Disable, uiBtnRefresh
    GuiControl, MainB:Disable, uiBtnStart
    GuiControl, MainB:Disable, uiBtnCapture
    GuiControl, MainB:Disable, uiInstDDL
    GuiControl, MainB:Disable, uiChkStepUp
    GuiControl, MainB:Disable, uiChkRandom
    GuiControl, MainB:Disable, uiChkOwned
    GuiControl, MainB:Disable, uiDelayEdit
    GuiControl, MainB:Enable, uiBtnPause
    GuiControl, MainB:Enable, uiBtnStop

    okCnt := 0
    hadError := false
    lastErr := ""
    currentKind := ""
    try {
        Gui, MainB:Default
        for idx, runObj in g_PlanRuns {
            if (!WaitPausedOrStop())
                break
            LV_Modify(0, "-Select")
            LV_Modify(idx, "Select Focus Vis")
            SetStatus("Run " . idx . "/" . g_PlanRuns.Length() . ": " . runObj.title . " [" . runObj.skel . "] -> " . runObj.tasks, "7AA2F7")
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
        }
    } catch e {
        lastErr := "Unexpected error: " . (IsObject(e) ? e.Message : e)
        hadError := true
    } finally {
        g_Running := false
        g_Paused := false
        GuiControl, MainB:, uiBtnPause, Pause
        Ui_ClearButtonAccent("MainB", "uiBtnPause")
        GuiControl, MainB:Disable, uiBtnPause
        GuiControl, MainB:Disable, uiBtnStop
        GuiControl, MainB:Enable, uiBtnRefresh
        GuiControl, MainB:Enable, uiBtnStart
        GuiControl, MainB:Enable, uiBtnCapture
        GuiControl, MainB:Enable, uiInstDDL
        GuiControl, MainB:Enable, uiChkStepUp
        GuiControl, MainB:Enable, uiChkRandom
        GuiControl, MainB:Enable, uiChkOwned
        GuiControl, MainB:Enable, uiDelayEdit
    }

    if (hadError) {
        SetStatus(lastErr . " (completed " . okCnt . "/" . g_PlanRuns.Length() . ")", "E06C75")
        SetStateBadge("ERROR", "E06C75")
        return
    }
    if (g_StopRequested) {
        SetStatus("Stopped after " . okCnt . "/" . g_PlanRuns.Length() . " run(s).", "E5C07B")
        SetStateBadge("STOPPED", "E5C07B")
        return
    }

    SetStatus("Finished " . okCnt . "/" . g_PlanRuns.Length() . " planned run(s). Re-reading RAM status...", "9AA0A6")
    SetStateBadge("PLANNING", "7AA2F7")
    if (!RefreshAndPlan())
        SetStateBadge("ERROR", "E06C75")
return

OnPause:
    if (!g_Running)
        return
    g_Paused := !g_Paused
    GuiControl, MainB:, uiBtnPause, % g_Paused ? "Resume" : "Pause"
    if (g_Paused) {
        Ui_SetButtonAccent("MainB", "uiBtnPause", 0x6E5625, 0x85682D, 0x57431D, 0xE5C07B, 0xF0D290)
        SetStateBadge("PAUSED", "E5C07B")
        SetStatus("Paused.", "E5C07B")
    } else {
        Ui_ClearButtonAccent("MainB", "uiBtnPause")
        SetStateBadge("RUNNING", "4ADE80")
        SetStatus("Resumed.", "7AA2F7")
    }
return

OnStop:
    if (!g_Running)
        return
    g_StopRequested := true
    g_Paused := false
    GuiControl, MainB:, uiBtnPause, Pause
    Ui_ClearButtonAccent("MainB", "uiBtnPause")
    SetStateBadge("STOPPING", "E06C75")
    SetStatus("Stop requested.", "E06C75")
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
