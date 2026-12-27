;===============================================================================
; BotEntryGate.ahk - Clean boot & mode-entry gate (replaces Crinity_UnofficialPatch.ahk)
;
; Responsibilities:
;   - waitForAppBootScreen()   : waits for title/setup/main screen on app boot
;   - startPreProcess(method)  : dismisses known startup popups and navigates to
;                                the target screen for the active bot mode
;
; Note: getPackCoordXInHome() now lives in Packs.ahk and Welcome Back mission
; recovery after pack opening now lives in BotPackOpening.ahk.
;===============================================================================

IsFindingMainUiVisible() {
    return FindOrLoseImage("Pack_PackPointButton", 0, , , true)
        || FindOrLoseImage("Common_ActivatedHomeInMainMenu", 0, , , true)
        || FindOrLoseImage("Friend_BottomDarkHomeIcon", 0, , , true)
        || FindOrLoseImage("Common_ShopButtonInMain", 0, , , true)
        || FindOrLoseImage("WonderPick_WonderPickButtonInHome", 0, , , true)
}

IsTitleWelcomeScreen() {
    return FindOrLoseImage("Create_WelcomePopup", 0, 0, 30, true)
        || FindOrLoseImage("Boot_Welcome", 0, 0, 30, true)
        || FindOrLoseImage("Boot_Welcome2", 0, 0, 30, true)
}

TapToStartFromWelcome() {
    adbClick_wbb(140, 450)
    CreateStatusMessage("Entering game from Welcome...")
}

IsMainNavConfirmed() {
    return IsFindingMainUiVisible()
        || FindOrLoseImage("Common_ActivatedSocialInMainMenu", 0, 0, , true)
        || FindOrLoseImage("Common_InactiveSocialInMainMenu", 0, 0, , true)
        || FindOrLoseImage("Common_ActivatedMyCardsInMainMenu", 0, 0, , true)
        || FindOrLoseImage("Battle_Activated", 0, 0, , true)
}

EntryGate_AcceptPrivacyIfShown(timeoutMs := 20000) {
    if (!FindOrLoseImage("Privacy_Box", 0, 0, , true)
        || !FindOrLoseImage("Privacy_Box2", 0, 0, , true))
        return false

    CreateStatusMessage("Accepting Privacy and TOS popup.",,,, false)
    Delay(1.5)

    stepStart := A_TickCount
    Loop {
        adbClick(139, 329)
        Delay(1.5)
        if (FindOrLoseImage("Privacy_Cross", 0, 0, , true))
            break
        if ((A_TickCount - stepStart) > timeoutMs) {
            LogWarn("EntryGate: Privacy step 1 timed out", "ADB.txt")
            return true
        }
    }
    Delay(1.5)
    stepStart := A_TickCount
    Loop {
        adbClick(138, 479)
        Delay(1.5)
        if (!FindOrLoseImage("Privacy_Cross", 0, 0, , true))
            break
        if ((A_TickCount - stepStart) > timeoutMs) {
            LogWarn("EntryGate: Privacy step 2 timed out", "ADB.txt")
            return true
        }
    }
    Delay(1.5)

    stepStart := A_TickCount
    Loop {
        adbClick(40, 365)
        Delay(1.5)
        if (FindOrLoseImage("Privacy_Green", 0, 0, , true))
            break
        if ((A_TickCount - stepStart) > timeoutMs) {
            LogWarn("EntryGate: Privacy step 3 timed out", "ADB.txt")
            return true
        }
    }
    Delay(1)
    adbClick(138, 479)
    return true
}

EntryGate_TryAdvanceWelcomeBack(logContext, ByRef advancing, ByRef useSecondClick, failSafeTime := 0) {
    if (FindOrLoseImage("Common_AlertForAppCrachDuringOpenPack", 0, 0, , true)) {
        if (advancing) {
            LogInfo(logContext . ": Welcome Back done - pack recovery on screen", "ADB.txt")
            advancing := false
            useSecondClick := false
        }
        return false
    }

    if (FindOrLoseImage("Boot_WelcomeBack", 0, 0, 20, true)) {
        if (!advancing)
            LogInfo(logContext . ": Welcome Back during Finding - advancing pages", "ADB.txt")
        advancing := true
    } else if (advancing && IsFindingMainUiVisible()) {
        LogInfo(logContext . ": Welcome Back done (main UI visible) - resume mode click", "ADB.txt")
        advancing := false
        useSecondClick := false
        return false
    }

    if (!advancing)
        return false

    CreateStatusMessage("Dismissing Welcome Back`n(Finding mode target) " . failSafeTime . "/90s",,,, false)
    if (useSecondClick)
        adbClick_wbb(194, 433) ; OK / second-page button
    else
        adbClick_wbb(139, 432) ; Next
    useSecondClick := !useSecondClick
    Sleep, 500
    return true
}

EntryGate_DismissBlockingPopups(methodType, ByRef wbAdvancing, ByRef wbSecondClick, failSafeTime) {
    global session
    prof := Prof_Scope(A_ThisFunc)

    ; 1) Welcome Back multi-page popup
    if (EntryGate_TryAdvanceWelcomeBack("Entering gate", wbAdvancing, wbSecondClick, failSafeTime))
        return true

    ; 2) Pack-crash recovery popups (checked once each)
    if (FindOrLoseImage("Common_AlertForAppCrachDuringOpenPack", 0, 0, , true)) {
        CreateStatusMessage("Dismissing pack recovery`n(Finding) " . failSafeTime . "/90s",,,, false)
        adbClick_wbb(139, 371)
        Delay(1)
        return true
    }
    pCrash := GetNeedle(getScriptBaseFolder() . "\Scripts\Needles\CrashWhilePackOpen.png")
    if (IsObject(pCrash) && pCrash.needle && ImageSearchClient(pCrash, 20, 180, 35, 182, 20, vPosXY) = 1) {
        CreateStatusMessage("Clearing problem opening pack pop-up",,,, false)
        adbClick_wbb(145, 370)
        Delay(1)
        return true
    }

    ; 3) Mid-boot data download prompt
    if (DownloadUpdate(true, 3, !IsTitleWelcomeScreen())) {
        session.set("failSafe", A_TickCount)
        return true
    }

    ; 4) Title Welcome screen / quit dialog covering Welcome
    if (IsTitleWelcomeScreen()) {
        TapToStartFromWelcome()
        Delay(2)
        return true
    }
    if (FindOrLoseImage("Common_CloseAlertWindowInMain", 0, 0, , true) && !IsMainNavConfirmed()) {
        adbClick_wbb(75, 365)
        Sleep, 1200
        if (IsTitleWelcomeScreen()) {
            TapToStartFromWelcome()
            Delay(2)
        }
        return true
    }

    ; 5) Privacy & TOS / close X
    if (EntryGate_AcceptPrivacyIfShown())
        return true
    if (FindOrLoseImage("Common_PopupXButtonInMain", 0, 0, 20, true)) {
        adbClick_wbb(137, 480)
        Sleep, 1000
        return true
    }

    ; 6) ESC-dismissable informational overlays
    if (FindOrLoseImage("Common_LevelUpBackground", 0, 0, 20, true)
        || FindOrLoseImage("TradeUnlocked", 0, 0, 20, true)) {
        adbInputEvent("111")
        Sleep, 1000
        return true
    }
    pLang := GetNeedle(getScriptBaseFolder() . "\Scripts\Needles\LanguageBox.png")
    if (IsObject(pLang) && pLang.needle && ImageSearchClient(pLang, 8, 374, 30, 398, 20, vPosXY) = 1) {
        adbInputEvent("111")
        Sleep, 1000
        return true
    }

    ; 7) Social-specific friend-flow blocking popup
    if (methodType = "Inject Wonderpick 96P+" && DismissFriendFlowBlockingPopup("Entering Social"))
        return true

    return false
}

EntryGate_ResolveTarget(methodType) {
    if (methodType = "Create Bots (13P)")
        return {label: "Country", needle: "Create_CountryComboBoxButton", altNeedle: "", clickX: 143, clickY: 370, requiresMainNav: false}
    if (methodType = "Inject 13p+") {
        packX := IsFunc("getPackCoordXInHome") ? Func("getPackCoordXInHome").Call() : 140
        return {label: "Points", needle: "Common_InactiveSocialInMainMenu", altNeedle: "", clickX: packX, clickY: 203, requiresMainNav: true}
    }
    if (methodType = "Inject Wonderpick 96P+")
        return {label: "Social", needle: "Common_ActivatedSocialInMainMenu", altNeedle: "", clickX: 143, clickY: 518, requiresMainNav: true}
    if (methodType = "Battle Tutorial")
        return {label: "Battle", needle: "Battle_Activated", altNeedle: "", clickX: 186, clickY: 512, requiresMainNav: true}
    if (methodType = "Rename Account")
        return {label: "Home", needle: "Common_InactiveSocialInMainMenu", altNeedle: "", clickX: 33, clickY: 511, requiresMainNav: true}
    ; Inject Rewards, Claim Shop Packs, Solo Battles (and fallback)
    return {label: "Home", needle: "Friend_BottomDarkHomeIcon", altNeedle: "Common_ActivatedHomeInMainMenu", clickX: 33, clickY: 511, requiresMainNav: true}
}

waitForAppBootScreen() {
    global session
    prof := Prof_Scope(A_ThisFunc)

    if (IsFunc("markRunStartEpochIfPending"))
        Func("markRunStartEpochIfPending").Call(session.get("scriptName"))

    bootTimeoutSec := 90
    session.set("failSafe", A_TickCount)
    CreateStatusMessage("Waiting for app boot screen...",,,, false)
    LogInfo("Boot gate: waiting for startup screen", "ADB.txt")

    lastStatusSec := -1
    Loop {
        if (handleAppHealthDuringSearch("boot", true))
            return false

        failSafeTime := (A_TickCount - session.get("failSafe")) // 1000
        if (IsTitleWelcomeScreen()) {
            LogInfo("Boot gate: Welcome title screen ready - Tap to Start", "ADB.txt")
            TapToStartFromWelcome()
            Delay(2)
            return true
        }
        if (FindOrLoseImage("Create_CinematicBackground", 0, , , true)
            || FindOrLoseImage("Create_DownloadComplete", 0, , , true)
            || FindOrLoseImage("Create_DownloadAlertWindow", 0, , , true)
            || FindOrLoseImage("Create_NintendoLink", 0, , , true)) {
            LogInfo("Boot gate: setup/download screen ready", "ADB.txt")
            return true
        }
        if (IsMainNavConfirmed()) {
            LogInfo("Boot gate: main screen ready (skipped Welcome)", "ADB.txt")
            return true
        }

        if (failSafeTime != lastStatusSec) {
            lastStatusSec := failSafeTime
            CreateStatusMessage("Waiting for boot screen...`n(" . failSafeTime . "/" . bootTimeoutSec . "s)",,,, false)
        }
        if (failSafeTime >= bootTimeoutSec) {
            LogWarn("Boot gate: timeout after " . bootTimeoutSec . "s", "ADB.txt")
            TriggerGameRestart("Stuck at boot screen...")
            return false
        }
        Sleep, 500
    }
}

startPreProcess(methodType) {
    global session
    prof := Prof_Scope(A_ThisFunc)

    target := EntryGate_ResolveTarget(methodType)
    findImageName := target.label . "`n(Selected pack: " . session.get("openPack") . ")"

    if (!session.get("packFavoriteSet"))
        session.set("isSkipSelectExpansion", 0)

    session.set("failSafe", A_TickCount)
    wbAdvancing := false
    wbSecondClick := false
    lastNavTapTick := 0
    Loop {
        if (handleAppHealthDuringSearch(findImageName))
            break

        failSafeTime := (A_TickCount - session.get("failSafe")) // 1000
        if (FindOrLoseImage(target.needle, 0, failSafeTime, , true)
            || (target.altNeedle != "" && FindOrLoseImage(target.altNeedle, 0, failSafeTime, , true)))
            break

        if (failSafeTime > 90) {
            LogWarn("Entering gate: stuck Finding after 90s - " . findImageName, "ADB.txt")
            if (session.get("injectMethod") && session.get("loadedAccount") && session.get("friended"))
                IniWrite, 1, % session.get("scriptIniFile"), UserSettings, DeadCheck
            restartGameInstance("Stuck at Finding " . findImageName . "...")
            return false
        }

        if (EntryGate_DismissBlockingPopups(methodType, wbAdvancing, wbSecondClick, failSafeTime))
            continue

        if (!target.requiresMainNav || IsMainNavConfirmed()) {
            if (!lastNavTapTick || (A_TickCount - lastNavTapTick) >= 500) {
                adbClick_wbb(target.clickX, target.clickY)
                lastNavTapTick := A_TickCount
            }
        }

        CreateStatusMessage("Entering...(" . failSafeTime . "/90 seconds)`nFinding: " . findImageName)
        DelayH(250)
    }
}
