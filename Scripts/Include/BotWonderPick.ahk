; Wonder pick flow

; Wonder Pick reveals can show the first-time card-dex register tutorial.
; Skip dismisses it; no swipe needed.
TryWonderPickDexSwipeRegister() {
    global session

    if (!FindOrLoseImage("Create_SwipeForRegisterDexIcon", 0, 0, 20, 1))
        return false

    CreateStatusMessage("WonderPick: skip card dex tutorial...")
    adbClick_wbb(239, 497)
    Delay(1)
    session.set("failSafe", A_TickCount)
    return true
}

; Inspect the upper interior band (above button text in all languages) of the
; right confirm button on the Wonder Pick modal.
;   - Cyan fill (pulses between B-R 106..187): "ok" (enough stamina)
;   - White fill (B-R 13..15): "recover" (no stamina left)
; Returns "" if the screen is mid-transition or unrecognizable.
WonderPick_ConfirmButtonState() {
    global session

    hwnd := getMuMuHwnd(session.get("winTitle"))
    if (!hwnd)
        return ""
    pBitmap := ImageFrameCache_Get(hwnd)
    if (!pBitmap)
        return ""

    y := 452 + MuMuBias()
    cyanCount := 0
    whiteCount := 0
    for _, x in [159, 203, 246] {
        argb := Gdip_GetPixel(pBitmap, x, y)
        r := (argb >> 16) & 0xFF
        g := (argb >> 8) & 0xFF
        b := argb & 0xFF
        if (b >= 200 && g >= 170 && (b - r) >= 60)
            cyanCount++
        else if (r >= 205 && g >= 215 && b >= 220 && (b - r) <= 40)
            whiteCount++
    }
    if (cyanCount >= 2)
        return "ok"
    if (whiteCount >= 2)
        return "recover"
    return ""
}

; Count filled orange Wonder Stamina hearts on the Wonder Pick list top bar.
; Returns 0..5, or -1 if the window/bitmap cannot be captured.
WonderPick_ReadListStamina() {
    global session

    hwnd := getMuMuHwnd(session.get("winTitle"))
    if (!hwnd)
        return -1
    ImageFrameCache_Invalidate()
    pBitmap := ImageFrameCache_Get(hwnd)
    if (!pBitmap)
        return -1

    yBase := 91 + MuMuBias()
    xs := [101, 116, 130, 145, 160]
    fullCount := 0
    for _, hx in xs {
        orange := 0
        leftOrange := 0
        rightOrange := 0
        for _, dy in [-2, 0, 2] {
            for _, dx in [-2, 0, 2] {
                argb := Gdip_GetPixel(pBitmap, hx + dx, yBase + dy)
                r := (argb >> 16) & 0xFF
                g := (argb >> 8) & 0xFF
                b := argb & 0xFF
                if (r >= 190 && g >= 75 && g <= 215 && b <= 115 && (r - b) >= 95) {
                    orange++
                    if (dx = -2)
                        leftOrange++
                    else if (dx = 2)
                        rightOrange++
                }
            }
        }
        if (orange >= 5 && leftOrange >= 1 && rightOrange >= 1)
            fullCount++
    }
    return fullCount
}

; Locate a currently visible Wonder Pick slot via its centered orange stamina pill.
; Populates outSlotX/outSlotY inside the slot tray above the pill and outIsCost1.
WonderPick_FindVisibleSlot(preferCost1 := false, ByRef outSlotX := "", ByRef outSlotY := "", ByRef outIsCost1 := false) {
    global session

    outSlotX := ""
    outSlotY := ""
    outIsCost1 := false

    hwnd := getMuMuHwnd(session.get("winTitle"))
    if (!hwnd)
        return false
    ImageFrameCache_Invalidate()
    pBitmap := ImageFrameCache_Get(hwnd)
    if (!pBitmap)
        return false

    yBias := MuMuBias()
    yStart := 195 + yBias
    yEnd := 450 + yBias
    pills := []
    inCluster := false
    clStartY := 0
    clEndY := 0

    y := yStart
    while (y <= yEnd) {
        rowOrange := 0
        x := 125
        while (x <= 138) {
            argb := Gdip_GetPixel(pBitmap, x, y)
            r := (argb >> 16) & 0xFF
            g := (argb >> 8) & 0xFF
            b := argb & 0xFF
            if (r >= 190 && g >= 75 && g <= 215 && b <= 115 && (r - b) >= 95)
                rowOrange++
            x += 2
        }
        if (rowOrange >= 3) {
            if (!inCluster) {
                inCluster := true
                clStartY := y
                clEndY := y
            } else {
                clEndY := y
            }
        } else if (inCluster) {
            h := clEndY - clStartY + 1
            if (h >= 4 && h <= 12)
                pills.Push(((clStartY + clEndY) // 2) - yBias)
            inCluster := false
        }
        y += 2
    }
    if (inCluster) {
        h := clEndY - clStartY + 1
        if (h >= 4 && h <= 12)
            pills.Push(((clStartY + clEndY) // 2) - yBias)
    }

    if (pills.Length() = 0)
        return false

    candidates := []
    for _, pillY in pills {
        if (pillY < 195)
            continue
        py := pillY + yBias
        whiteFlank := 0
        for _, fx in [110, 114, 118, 156, 160, 164] {
            for _, fyOff in [-2, 0, 2] {
                argb := Gdip_GetPixel(pBitmap, fx, py + fyOff)
                r := (argb >> 16) & 0xFF
                g := (argb >> 8) & 0xFF
                b := argb & 0xFF
                if (r >= 225 && g >= 230 && b >= 235)
                    whiteFlank++
            }
        }
        if (whiteFlank < 14)
            continue

        darkCount := 0
        redCount := 0
        minX := 999
        maxX := 0
        dyTop := py - 6
        dyBot := py + 6
        x := 140
        while (x <= 154) {
            yy := dyTop
            while (yy <= dyBot) {
                argb := Gdip_GetPixel(pBitmap, x, yy)
                r := (argb >> 16) & 0xFF
                g := (argb >> 8) & 0xFF
                b := argb & 0xFF
                if (((r + g + b) // 3) < 185 && Abs(r - b) <= 35) {
                    darkCount++
                    if (x < minX)
                        minX := x
                    if (x > maxX)
                        maxX := x
                } else if (r >= 160 && (r - g) >= 50 && (r - b) >= 50) {
                    redCount++
                }
                yy++
            }
            x++
        }
        if (darkCount < 5 || redCount > 4)
            continue

        isCost1 := ((maxX - minX + 1) <= 4)
        tapY := pillY - 35
        if (tapY < 160)
            tapY := 160
        else if (tapY > 430)
            tapY := 430
        if (tapY > pillY - 25)
            continue
        candidates.Push({x: 75, y: tapY, isCost1: isCost1})
    }

    if (candidates.Length() = 0)
        return false

    for _, cand in candidates {
        if (cand.isCost1) {
            outSlotX := cand.x
            outSlotY := cand.y
            outIsCost1 := true
            return true
        }
    }
    if (preferCost1)
        return false

    outSlotX := candidates[1].x
    outSlotY := candidates[1].y
    outIsCost1 := candidates[1].isCost1
    return true
}

; Step through post-pick reveal/dex/results/thanks screens back to the Wonder Pick list.
WonderPick_ReturnToList(timeoutSec := 45) {
    global session

    startTick := A_TickCount
    Loop {
        elapsedSec := (A_TickCount - startTick) // 1000
        if (elapsedSec >= timeoutSec)
            return false

        if (FindOrLoseImage("WonderPick_WonderPickButtonInHome", 0, 0, , true)) {
            Sleep, 800
            if (FindOrLoseImage("WonderPick_WonderPickButtonInHome", 0, 0, , true))
                return true
        }

        if (TryWonderPickDexSwipeRegister())
            continue

        if (FindOrLoseImage("Mission_SkipEventReveal", 0, 0, , true)
            || FindOrLoseImage("Pack_SkipButtonAfterOpenPack", 0, 0, , true)
            || FindOrLoseImage("Pack_SkipButtonAfterOpenPack2", 0, 0, , true)
            || FindOrLoseImage("Pack_AnimationToReadyOpenPack", 0, 0, , true)) {
            adbClick_wbb(247, 500)
            Delay(1)
            continue
        }

        if (FindOrLoseImage("Pack_NextButtonAfterOpenPack", 0, 0, , true)
            || FindOrLoseImage("Next2", 0, 0, , true)
            || FindOrLoseImage("NextPromo", 0, 0, , true)) {
            adbClick_wbb(146, 489)
            Delay(1)
            continue
        }

        if (FindOrLoseImage("Common_PopupXButtonInMain", 0, 0, , true)) {
            adbClick_wbb(137, 480)
            Delay(1)
            continue
        }

        if (FindOrLoseImage("Common_CloseAlertWindowInMain", 0, 0, , true)) {
            adbClick_wbb(75, 365)
            Delay(1)
            continue
        }

        if (FindOrLoseImage("Common_ShopButtonInMain", 0, 0, , true)) {
            adbClick_wbb(59, 429)
            Delay(1)
            continue
        }

        adbInputEvent("111")
        DelayH(1500)
        elapsedSec := (A_TickCount - startTick) // 1000
        if (elapsedSec >= timeoutSec)
            return false
        CreateStatusMessage("Returning to WonderPick list`n(" . elapsedSec . "/" . timeoutSec . " seconds)")
    }
}

WonderPick_ProcessPickResult(result) {
    global botConfig

    if (!IsObject(result))
        return
    if (IsObject(result.cards) && result.cards.Length() > 0) {
        hasMissingRarity := (!IsObject(result.rarity) || result.rarity.Length() < result.cards.Length())
        if (!hasMissingRarity) {
            for _, rare in result.rarity {
                if (!rare)
                    hasMissingRarity := true
            }
        }
        if (hasMissingRarity) {
            if (!IsObject(result.rarity))
                result.rarity := []
            RecoverPtcgpbCardRarity()
            CardRarity_RestoreMissing(result.cards, result.rarity)
        }
        LogToCardDatabase(result)
    }
    if (result.shinedust != "" && (result.shinedust + 0) > 0)
        AddShinedustToDatabase(result.shinedust)
    if (botConfig.get("s4tEnabled") && IsObject(result.cards) && result.cards.Length() > 0)
        CheckCardsSimple(result, "Wonder Pick results", Chr(0x2728))
}

WonderPick_ExecuteSinglePick(preferCost1 := false, stayOnList := false) {
    global session, botConfig

    session.set("failSafe", A_TickCount)
    failSafeTime := 0
    pickAlreadyRevealed := false

    if (isTerminatePTCGPHelperApp()) {
        InitPackOpening()
    }

    SetGameSpeed(1)
    preferFreePick := false
    ramHasCost1 := -1
    ramActive := false
    slotX := ""
    slotY := ""
    scrolledForCost1 := false

    feed := GetPtcgpbFeedTimeline(2)
    if (feed.ok) {
        ramActive := true
        stamina := (feed.stamina >= 0) ? feed.stamina : WonderPick_ReadListStamina()
        ramHasCost1 := feed.hasCost1 ? 1 : 0
        LogInfo("WonderPick RAM | stamina=" . stamina . " | free=" . feed.activeFreeCount . " lucky=" . feed.activeLuckyCount . " someone=" . feed.activeSomeoneCount . " (c1=" . feed.activeCost1Count . ", c2=" . feed.activeCost2Count . ", c3+=" . feed.activeCost3PlusCount . ", minCost=" . feed.minActiveCost . ")")
        hasAffordable := (feed.stamina >= 0) ? feed.hasAffordablePick : ((feed.activeTotal > 0) && (feed.hasFreePick || (feed.minActiveCost >= 0 && stamina >= feed.minActiveCost)))
        if (!hasAffordable) {
            LogInfo("WonderPick RAM: no affordable pick available (stamina=" . stamina . ", minCost=" . feed.minActiveCost . ", free=" . feed.activeFreeCount . "), exiting immediately")
            SetGameSpeed(3)
            CreateStatusMessage("No WonderPick Energy left!",,,, false)
            TerminateHelper()
            return {picked: false, exhausted: true, onList: true}
        }
        if (feed.hasFreePick) {
            preferFreePick := true
            slotX := 140
            slotY := 290
        }
    } else {
        stamina := WonderPick_ReadListStamina()
        if (stamina = 0) {
            Sleep, 600
            stamina := WonderPick_ReadListStamina()
        }
        if (stamina = 0) {
            SetGameSpeed(3)
            CreateStatusMessage("No WonderPick Energy left!",,,, false)
            TerminateHelper()
            return {picked: false, exhausted: true, onList: true}
        }
    }

    if (!preferFreePick) {
        if ((preferCost1 && stamina >= 1) || stamina = 1) {
            if (ramActive && ramHasCost1 = 0) {
                scrolledForCost1 := false
                LogInfo("WonderPick RAM: no 1-cost pick in timeline, skipping cost-1 scroll")
                WonderPick_FindVisibleSlot(false, slotX, slotY)
            } else {
                scrolledForCost1 := true
                foundCost1 := false
                maxScrollSteps := 8
                Loop, % maxScrollSteps + 1 {
                    if (WonderPick_FindVisibleSlot(true, foundX, foundY)) {
                        slotX := foundX
                        slotY := foundY
                        foundCost1 := true
                        break
                    }
                    if (A_Index <= maxScrollSteps) {
                        adbSwipe("270 720 270 280 350")
                        Sleep, 1000
                    }
                }
                if (!foundCost1) {
                    if (stamina = 1) {
                        LogInfo("WonderPick: stamina=1 and no 1-cost pick found after scroll, exiting")
                        SetGameSpeed(3)
                        CreateStatusMessage("No 1-cost WonderPick available!",,,, false)
                        TerminateHelper()
                        return {picked: false, exhausted: true, onList: true}
                    }
                    Loop, 3 {
                        adbSwipe("270 280 270 780 300")
                        Sleep, 500
                    }
                    if (stamina >= 2)
                        WonderPick_FindVisibleSlot(false, slotX, slotY)
                }
            }
        } else if (stamina >= 1) {
            WonderPick_FindVisibleSlot(false, slotX, slotY)
        }
    }

    session.set("failSafe", A_TickCount)
    failSafeTime := 0
    offListNoModalTicks := 0
    sameSlotTaps := 0
    recoverScrollAttempts := 0
    Loop {
        if (TryWonderPickDexSwipeRegister()) {
            pickAlreadyRevealed := true
            break
        }
        onWpList := FindOrLoseImage("WonderPick_WonderPickButtonInHome", 0, 0, , true)
        if (onWpList) {
            offListNoModalTicks := 0
            if (slotX != "" && slotY != "") {
                sameSlotTaps++
                if (sameSlotTaps >= 3) {
                    slotX := ""
                    slotY := ""
                    sameSlotTaps := 0
                    if (preferFreePick)
                        preferFreePick := false
                    if (stamina = 0) {
                        LogInfo("WonderPick: bonus pick slot unreachable and stamina=0, exiting")
                        SetGameSpeed(3)
                        CreateStatusMessage("No WonderPick Energy left!",,,, false)
                        TerminateHelper()
                        return {picked: false, exhausted: true, onList: true}
                    }
                    adbSwipe("270 620 270 420 300")
                    Sleep, 800
                    if ((preferCost1 || stamina = 1) && !scrolledForCost1) {
                        scrolledForCost1 := true
                        Loop, 8 {
                            if (WonderPick_FindVisibleSlot(true, slotX, slotY))
                                break
                            adbSwipe("270 720 270 280 350")
                            Sleep, 1000
                        }
                    } else if (!WonderPick_FindVisibleSlot(preferCost1 || stamina = 1, slotX, slotY) && stamina >= 2) {
                        WonderPick_FindVisibleSlot(false, slotX, slotY)
                    }
                    continue
                }
                adbClick_wbb(slotX, slotY)
            } else {
                sameSlotTaps := 0
                adbClick_wbb(30, 390) ; first wonderpick slot
                adbClick_wbb(250, 460) ; backup, second wonderpick slot
            }
        } else {
            sameSlotTaps := 0
            if (FindOrLoseImage("Common_CloseAlertWindowInMain", 0, 0, , true)) {
                adbClick_wbb(75, 365)
                Sleep, 800
                offListNoModalTicks := 0
                continue
            }
            if (FindOrLoseImage("Common_ShopButtonInMain", 0, 0, , true)) {
                adbClick_wbb(59, 429)
                Sleep, 1500
                slotX := ""
                slotY := ""
                offListNoModalTicks := 0
                continue
            }
            if (FindOrLoseImage("WonderPick_EnergyStatusAfterSelect", 0, failSafeTime)) {
                offListNoModalTicks := 0
                btnState := WonderPick_ConfirmButtonState()
                if (btnState = "recover") {
                    Sleep, 1000
                    adbClick_wbb(137, 505)
                    Sleep, 1500
                    maxRecoverAttempts := (stamina >= 2) ? 3 : 1
                    if (stamina >= 1 && recoverScrollAttempts < maxRecoverAttempts && (stamina >= 2 || !scrolledForCost1)) {
                        recoverScrollAttempts++
                        scrolledForCost1 := true
                        slotX := ""
                        slotY := ""
                        foundAlt := false
                        maxScrollSteps := 8
                        if (stamina >= 2) {
                            ; Skip past the rejected higher-cost pick before checking cost-2 slots.
                            adbSwipe("270 720 270 280 350")
                            Sleep, 1000
                        }
                        Loop, % maxScrollSteps + 1 {
                            if (WonderPick_FindVisibleSlot(true, foundX, foundY)) {
                                slotX := foundX
                                slotY := foundY
                                foundAlt := true
                                break
                            }
                            if (stamina >= 2 && WonderPick_FindVisibleSlot(false, foundX, foundY)) {
                                slotX := foundX
                                slotY := foundY
                                foundAlt := true
                                break
                            }
                            if (A_Index <= maxScrollSteps) {
                                adbSwipe("270 720 270 280 350")
                                Sleep, 1000
                            }
                        }
                        if (foundAlt) {
                            session.set("failSafe", A_TickCount)
                            failSafeTime := 0
                            continue
                        }
                    }
                    SetGameSpeed(3)
                    CreateStatusMessage("No WonderPick Energy left!",,,, false)
                    Sleep, 1500
                    TerminateHelper()
                    return {picked: false, exhausted: true, onList: true}
                }
                if (btnState = "ok") {
                    adbClick_wbb(198, 456)
                    Delay(3)
                    SetGameSpeed(3)
                }
            } else if (preferFreePick && WonderPick_ConfirmButtonState() = "ok") {
                offListNoModalTicks := 0
                adbClick_wbb(198, 456)
                Delay(3)
                SetGameSpeed(3)
            }
            if (FindOrLoseImage("WonderPick_SelectCards", 0, failSafeTime))
                break
            offListNoModalTicks++
            if (offListNoModalTicks >= 4) {
                adbInputEvent("111")
                offListNoModalTicks := 0
            }
        }
        Delay(1)
        failSafeTime := (A_TickCount - session.get("failSafe")) // 1000
        CreateStatusMessage("Waiting for WonderPick`n(" . failSafeTime . "/45 seconds)")
        if (failSafeTime > 45) {
            LogWarn("WonderPick_ExecuteSinglePick timed out after 45s")
            SetGameSpeed(3)
            TerminateHelper()
            return {picked: false, exhausted: false, onList: false}
        }
    }
    SetGameSpeed(3)

    if (!pickAlreadyRevealed) {
        Sleep, 300
        if(botConfig.get("slowMotion"))
            Sleep, 3000
        session.set("failSafe", A_TickCount)
        failSafeTime := 0
        Loop {
            if (TryWonderPickDexSwipeRegister()) {
                pickAlreadyRevealed := true
                break
            }
            adbClick_wbb(183, 350) ; click card
            if(FindOrLoseImage("WonderPick_SelectCards", 1, failSafeTime)) {
                break
            }
            Delay(1)
            failSafeTime := (A_TickCount - session.get("failSafe")) // 1000
            CreateStatusMessage("Waiting for Card`n(" . failSafeTime . "/45 seconds)")
        }
    }
    session.set("failSafe", A_TickCount)
    TryWonderPickDexSwipeRegister()

    backOnList := false
    if (stayOnList) {
        backOnList := WonderPick_ReturnToList(45)
        if (!backOnList)
            GoToMain()
    } else {
        GoToMain()
    }

    result := EvaluatePack()
    if (result) {
        WonderPick_ProcessPickResult(result)
    }
    return {picked: true, exhausted: false, onList: (stayOnList && backOnList)}
}

DoWonderPickOnly(maxPicks := 1, setFlagOnSuccess := true) {
    global session

    maxPicks := maxPicks + 0
    if (maxPicks < 1)
        maxPicks := 1

    picksDone := 0
    exhausted := false
    onList := true

    Loop, %maxPicks% {
        if (!onList) {
            if (!FindOrLoseImage("WonderPick_WonderPickButtonInHome", 0, 0, , true)) {
                if (!FindOrLoseImage("Common_ShopButtonInMain", 0, 0, , true))
                    GoToMain()
                FindImageAndClick("WonderPick_WonderPickButtonInHome", 59, 429)
            }
            onList := true
        }

        if (picksDone > 0 && session.get("ptcgpbFeedTimelineUnsupported")) {
            remStamina := WonderPick_ReadListStamina()
            if (remStamina = 0) {
                Sleep, 800
                remStamina := WonderPick_ReadListStamina()
            }
            if (remStamina = 0 && FindOrLoseImage("WonderPick_WonderPickButtonInHome", 0, 0, , true)) {
                CreateStatusMessage("No WonderPick Energy left!",,,, false)
                exhausted := true
                break
            }
        }

        remainingPicks := maxPicks - picksDone
        preferCost1 := (remainingPicks > 1)
        stayOnList := (remainingPicks > 1)
        stepRes := WonderPick_ExecuteSinglePick(preferCost1, stayOnList)
        if (stepRes.picked) {
            picksDone++
            onList := stepRes.onList
            LogInfo("Wonder Pick completed | progress=" . picksDone . "/" . maxPicks)
        } else {
            exhausted := stepRes.exhausted
            onList := stepRes.onList
            break
        }
    }

    if (!FindOrLoseImage("Common_ShopButtonInMain", 0, 0, , true))
        GoToMain()

    if (exhausted) {
        SetWonderPickMetadataFlag(12)
    } else if (picksDone > 0 && setFlagOnSuccess) {
        SetWonderPickMetadataFlag(24)
    }
    return {picked: picksDone, exhausted: exhausted}
}

DoWonderPick() {
    global session

    FindImageAndClick("Common_ShopButtonInMain", 40, 515) ;click until at main menu

    session.set("failSafe", A_TickCount)
    failSafeTime := 0
    Loop {
        failSafeTime := (A_TickCount - session.get("failSafe")) // 1000
        if(FindOrLoseImage("WonderPick_WonderPickButtonInHome", 0, failSafeTime))
            break
        else if(FindOrLoseImage("Common_PopupXButtonInMain", 0, , , true)){
            adbClick_wbb(137, 480)
        }
        else
            adbClick_wbb(59, 429)
        Delay(1)
    }

    DoWonderPickOnly()

    session.set("failSafe", A_TickCount)
    failSafeTime := 0
    Loop {
        if (FindOrLoseImage("Common_PopupXButtonInMain", 0, , , true)) {
            adbClick_wbb(137, 480)
            Delay(1)
        } else {
            adbClick(261, 478)
            Sleep, 1000
        }
        if FindOrLoseImage("Mission_ActivatedBeginnerMissionTabButton", 0, failSafeTime)
            break
        else if FindOrLoseImage("Mission_GoToDexButtonIcon", 0, failSafeTime)
            break
        else if FindOrLoseImage("Mission_DailyMissionImage", 0, failSafeTime)
            break
        failSafeTime := (A_TickCount - session.get("failSafe")) // 1000
    }

    ;FindImageAndClick("WPMission", 150, 286, , 1000)
    FindImageAndClick("Mission_FirstWonderpickMissionIconInDetails", 150, 286, , 1000)
    session.set("failSafe", A_TickCount)
    failSafeTime := 0
    Loop {
        Delay(1)
        adbClick_wbb(139, 424)
        Delay(1)
        clickButton := FindOrLoseImage("Common_ColorChangeButton", 0, failSafeTime, 80)
        if(clickButton) {
            adbClick_wbb(110, 369)
        }
        else if(FindOrLoseImage("Common_ShopButtonInMain", 1, failSafeTime)){
            GoToMain()
            break
        }
        else if(FindOrLoseImage("Common_PopupXButtonInMain", 0, , , true)){
            adbClick_wbb(137, 480)
            Delay(1)
        }
        else
            break
        failSafeTime := (A_TickCount - session.get("failSafe")) // 1000
        CreateStatusMessage("Waiting for WonderPick`n(" . failSafeTime . "/45 seconds)")
    }
    return true
}
