;===============================================================================
; PreFlightChecks.ahk - StartConfirm pre-flight validation checks
;===============================================================================

PreFlight_CountRunningInstances(instances, includeMain := false) {
    instances := instances + 0
    if (instances <= 0 && !includeMain)
        return 0

    prevDHW := A_DetectHiddenWindows
    prevTMM := A_TitleMatchMode
    DetectHiddenWindows, On
    SetTitleMatchMode, 2

    running := 0
    if (instances > 0) {
        Loop, %instances% {
            if (WinExist("\Scripts\" . A_Index . ".ahk - AutoHotkey"))
                running++
        }
    }
    if (includeMain && WinExist("\Scripts\Main.ahk - AutoHotkey"))
        running++

    SetTitleMatchMode, %prevTMM%
    DetectHiddenWindows, %prevDHW%
    return running
}

PreFlight_IsSevtExpired(filePath, utcNow := "") {
    if (filePath = "" || !FileExist(filePath))
        return true
    IniRead, isPerm, %filePath%, TargetInfo, IsPermanent, 0
    if ((isPerm + 0) = 1)
        return false
    IniRead, expDate, %filePath%, TargetInfo, ExpiryDate,
    IniRead, expTime, %filePath%, TargetInfo, ExpiryTime, 235959
    expDate := RegExReplace(Trim(expDate), "\D", "")
    expTime := RegExReplace(Trim(expTime), "\D", "")
    if (StrLen(expDate) != 8)
        return false
    if (StrLen(expTime) < 6)
        expTime := SubStr(expTime . "235959", 1, 6)
    if (utcNow = "")
        utcNow := A_NowUTC
    diffSec := expDate . expTime
    EnvSub, diffSec, %utcNow%, Seconds
    return (diffSec < 0)
}

PreFlight_RunChecks(botConfig, baseDir := "") {
    if (baseDir = "")
        baseDir := A_ScriptDir

    checks := []
    method := botConfig.get("deleteMethod")
    instances := botConfig.get("Instances") + 0
    runMain := (botConfig.get("runMain") + 0) ? true : false

    isInjectWP := (method = "Inject Wonderpick 96P+")
    isInject13P := (method = "Inject 13P+")
    isCreateBots := (method = "Create Bots (13P)")
    isShopPacks := (method = "Claim Shop Packs")
    isSoloBattles := (method = "Solo Battles")
    usesS4T := botConfig.get("s4tEnabled") && (isInjectWP || isInject13P || isCreateBots || (isShopPacks && botConfig.get("receiveGift")))

    ; 1) MuMu / ADB
    mumuFolder := IsFunc("MuMuResolveFolder") ? MuMuResolveFolder(Trim(botConfig.get("folderPath"))) : Trim(botConfig.get("folderPath"))
    if (mumuFolder = "" || !FileExist(mumuFolder)) {
        checks.Push({ level: "error", text: "MuMu folder not found. Configure path in Tools & Settings." })
    } else if (IsFunc("findAdbPath") && findAdbPath(mumuFolder) = "") {
        checks.Push({ level: "error", text: "ADB executable not found inside MuMu folder." })
    }

    ; 2) Helper\carddb.exe
    if (!FileExist(baseDir . "\Helper\carddb.exe"))
        checks.Push({ level: "warn", text: "Helper\carddb.exe missing (metadata & CardDB features disabled)." })

    ; 3) Saved XML accounts
    if (!isCreateBots && instances > 0) {
        totalXml := 0
        emptyFolders := []
        Loop, %instances% {
            cnt := 0
            instDir := baseDir . "\Accounts\Saved\" . A_Index
            if (FileExist(instDir)) {
                Loop, Files, % instDir . "\*.xml", F
                    cnt++
            }
            totalXml += cnt
            if (cnt = 0)
                emptyFolders.Push(A_Index)
        }
        if (totalXml = 0) {
            checks.Push({ level: "error", text: "No XML accounts found in Accounts\Saved\1.." . instances . "." })
        } else if (emptyFolders.Length() > 0) {
            emptyCsv := ""
            for i, idx in emptyFolders
                emptyCsv .= (i > 1 ? ", " : "") . idx
            checks.Push({ level: "warn", text: "Empty Accounts\Saved folder(s) for instance(s): " . emptyCsv . "." })
        }
    }

    ; 4) Discord webhooks
    if (usesS4T && !botConfig.get("s4tSilent") && Trim(botConfig.get("s4tDiscordWebhookURL")) = "")
        checks.Push({ level: "warn", text: "Save for Trade is enabled but S4T Discord webhook is empty." })
    if (isInjectWP) {
        activeHook := botConfig.get("groupRerollEnabled") ? botConfig.get("groupRerollDiscordWebhookURL") : botConfig.get("discordWebhookURL")
        if (Trim(activeHook) = "")
            checks.Push({ level: "warn", text: "Discord webhook is empty (pack alerts will not be sent)." })
    }

    ; 5) Special Missions .sevt
    if ((isInjectWP || isInject13P) && botConfig.get("claimSpecialMissions")) {
        sevtDir := baseDir . "\SpecialEvents\Events"
        sevtTotal := 0
        sevtActive := 0
        utcNow := A_NowUTC
        if (FileExist(sevtDir)) {
            Loop, Files, % sevtDir . "\*.sevt", F
            {
                sevtTotal++
                if (!PreFlight_IsSevtExpired(A_LoopFileFullPath, utcNow))
                    sevtActive++
            }
        }
        if (sevtTotal = 0)
            checks.Push({ level: "warn", text: "Special Missions enabled but no .sevt events are saved." })
        else if (sevtActive = 0)
            checks.Push({ level: "warn", text: "All saved Special Event (.sevt) files are expired." })
    }

    ; 6) Solo Battles
    if (isSoloBattles && IsFunc("BattleConfig_Load") && IsFunc("BattleConfig_ComputeRewardSummary")) {
        fnLoad := Func("BattleConfig_Load")
        fnSum := Func("BattleConfig_ComputeRewardSummary")
        bmCfg := fnLoad.Call()
        bmSum := fnSum.Call(bmCfg)
        if ((bmSum.enabledCount + 0) = 0)
            checks.Push({ level: "warn", text: "Solo Battles mode selected but 0 battles are enabled." })
    }

    ; 7) Running instances
    runningCount := PreFlight_CountRunningInstances(instances, runMain)
    if (runningCount > 0)
        checks.Push({ level: "warn", text: runningCount . (runningCount = 1 ? " instance already running." : " instances already running.") })

    return checks
}
