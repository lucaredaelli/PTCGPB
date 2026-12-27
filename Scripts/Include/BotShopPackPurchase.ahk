;-------------------------------------------------------------------------------
; GoToShopFromHome - Click the Shop tile on the Home screen.
; Requires the Home screen (Common_ShopButtonInMain visible). Clicks the tile
; and returns true as soon as Home has been left (the Shop needle disappears),
; false if Home was not detected or the click had no effect within the timeout.
;-------------------------------------------------------------------------------
GoToShopFromHome(timeoutSeconds := 20) {
    global session
    prof := Prof_Scope(A_ThisFunc)

    if (!FindOrLoseImage("Common_ShopButtonInMain", 0, 0, , true)) {
        LogDebug("GoToShopFromHome: Home not detected, moving to Main first")
        Loop, 10 {
            if (FindOrLoseImage("Common_ShopButtonInMain", 0, 0, , true))
                break
            if (FindOrLoseImage("Shop_TicketIcon", 0, 0, , true)
                || FindOrLoseImage("Shop_PackDialogOK", 0, 0, , true)) {
                adbClick_wbb(141, 500) ; shop close X
                DelayH(600)
                continue
            }
            adbClick_wbb(40, 516) ; bottom-nav Home icon
            DelayH(500)
            if (FindOrLoseImage("Common_ShopButtonInMain", 0, 0, , true))
                break
            adbClick_wbb(175, 445) ; dismiss any overlay/popup
            DelayH(500)
        }
        if (!FindOrLoseImage("Common_ShopButtonInMain", 0, 0, , true)) {
            LogWarn("GoToShopFromHome: Home screen not detected (Common_ShopButtonInMain missing)")
            return false
        }
    }

    GoToMain()
    if (!FindOrLoseImage("Common_ShopButtonInMain", 0, 0, , true)) {
        LogWarn("GoToShopFromHome: Home screen lost after GoToMain")
        return false
    }

    ; Tap once and wait. The same coordinates hit a shop item once the shop is
    ; open, so only tap again if Home is still showing after a long wait.
    session.set("failSafe", A_TickCount)
    failSafeTime := 0
    lastTap := 0
    Loop {
        if (lastTap = 0 || (A_TickCount - lastTap > 2000 && FindOrLoseImage("Common_ShopButtonInMain", 0, 0, , true) && FindOrLoseImage("Friend_BottomDarkHomeIcon", 0, 0, , true))) {
            adbClick_wbb(207, 391)
            lastTap := A_TickCount
        }
        Delay(0.4)

        ; The Home "Shop" label is gone once the shop page is open.
        if (FindOrLoseImage("Common_ShopButtonInMain", 1, 0, , true)) {
            LogDebug("GoToShopFromHome: left Home screen, shop opened")
            return true
        }

        failSafeTime := (A_TickCount - session.get("failSafe")) // 1000
        CreateStatusMessage("Opening Shop...(" . failSafeTime . "/" . timeoutSeconds . " seconds)")
        if (failSafeTime > timeoutSeconds) {
            LogWarn("GoToShopFromHome: timed out waiting for shop to open")
            return false
        }
    }
}

;-------------------------------------------------------------------------------
; ClaimShopDailyGift - Open the shop from Home and claim the free daily gift.
; If the red "!" dot (Shop_DailyGiftDot) is on the gift card, click the card,
; wait for the blue OK button of the "Exchange completed" dialog, confirm it
; and return to Main with GoToMain().
; Returns true if a gift was claimed, false if there was nothing to claim or
; something timed out (GoToMain is called in every case after the shop opened).
;-------------------------------------------------------------------------------
ClaimShopDailyGift(loadTimeoutSeconds := 60, purchaseTimeoutSeconds := 30) {
    global session
    prof := Prof_Scope(A_ThisFunc)

    if (!GoToShopFromHome())
        return false

    ; The shop content loads after the page opens: the ticket icon at the top
    ; shows up once it is loaded.
    shopLoaded := false
    session.set("failSafe", A_TickCount)
    failSafeTime := 0
    Loop {
        if (FindOrLoseImage("Shop_TicketIcon", 0, 0, , true)) {
            shopLoaded := true
            LogDebug("ClaimShopDailyGift: shop loaded after " . failSafeTime . "s")
            break
        }
        Delay(1)
        failSafeTime := (A_TickCount - session.get("failSafe")) // 1000
        CreateStatusMessage("Waiting for shop to load...(" . failSafeTime . "/" . loadTimeoutSeconds . " seconds)")
        if (failSafeTime > loadTimeoutSeconds) {
            LogWarn("ClaimShopDailyGift: shop did not load in time")
            break
        }
    }

    ; Loaded: the dot is either there or the gift was already claimed. Give the
    ; page a moment to draw it, then decide.
    claimed := false
    if (shopLoaded) {
        Loop, 4 {
            if (FindOrLoseImage("Shop_DailyGiftDot", 0, 0, , true)) {
                adbClick(149, 234)
                claimed := true
                break
            }
            Delay(1)
        }
        if (!claimed)
            LogDebug("ClaimShopDailyGift: no daily gift dot found, nothing to claim")
    }

    if (claimed) {
        ; Wait for the purchase to complete: blue OK button.
        claimed := false
        session.set("failSafe", A_TickCount)
        failSafeTime := 0
        Loop {
            Delay(1)
            ; The OK button pulses in color, so use a higher tolerance (60).
            if (FindOrLoseImage("Shop_PurchaseOKButton", 0, 0, 60, true)) {
                adbClick_wbb(141, 364) ; OK
                Delay(1)
                claimed := true
                LogDebug("ClaimShopDailyGift: daily gift claimed")
                break
            }
            failSafeTime := (A_TickCount - session.get("failSafe")) // 1000
            CreateStatusMessage("Waiting for purchase to complete...(" . failSafeTime . "/" . purchaseTimeoutSeconds . " seconds)")
            if (failSafeTime > purchaseTimeoutSeconds) {
                LogWarn("ClaimShopDailyGift: timed out waiting for purchase OK button")
                break
            }
        }
    }

    GoToMain()
    return claimed
}

; Logical position of the pack tile GoToShopPack opened last (BuyShopPack reopens it).
global g_shopPackTapX := 0
global g_shopPackTapY := 0

; Localised name of a shop pack (Txt_ShopPack_<ItemID> of the dictionary in the
; bot language), for log and status messages. Falls back to English, then the ID.
ShopPack_Name(packID) {
    global botConfig, dictionaryData

    name := dictionaryData[botConfig.get("defaultBotLanguage")]["Txt_ShopPack_" . packID]
    if (name = "")
        name := dictionaryData["en"]["Txt_ShopPack_" . packID]
    return (name = "") ? packID : name
}

ShopPack_DeviceToLogicalY(deviceY) {
    return Round(deviceY * 488 / 960 + 40)
}

;-------------------------------------------------------------------------------
; ShopPack_PickPack - Choose the pack to claim: random from the packs selected
; in "Select Pack", or the first pack of the list (Genetic Apex: Mewtwo) if
; nothing is selected. The account's claimedShopPacks only counts how many
; packs were claimed, so previously claimed packs can be picked again.
;-------------------------------------------------------------------------------
ShopPack_PickPack() {
    global session

    shopPackOrder := session.get("shopPackOrder")
    selectedMap := GetSelectedShopPackIDs()

    candidates := []
    For idx, packID in shopPackOrder {
        if (selectedMap.HasKey(packID))
            candidates.Push(packID)
    }
    if (candidates.MaxIndex() = "")
        return shopPackOrder[1] ; nothing selected: first pack (Genetic Apex: Mewtwo)

    Random, pick, 1, % candidates.MaxIndex()
    return candidates[pick]
}

;-------------------------------------------------------------------------------
; ShopPack_ScrollToRow - Scroll the (freshly opened, still at the top) pack list
; so grid row `row` (0-based) is on screen. Every drag moves the list by
; ~200px (the grid rows are 285px apart) and the list stops at the bottom
; after ~2094px.
; Returns the device Y of the center of the pack artwork of that row.
;-------------------------------------------------------------------------------
ShopPack_ScrollToRow(row) {
    SHOP_DRAG_SHIFT := 200
    SHOP_DRAG_X := 8 ; far left gutter: left of the tiles, so a drag never taps a pack
    SHOP_LIST_MAX_SHIFT := 2094

    dragCommand := "input motionevent DOWN " . SHOP_DRAG_X . " 650;"
    Loop, 10
        dragCommand .= "input motionevent MOVE " . SHOP_DRAG_X . " " . (650 - A_Index * 25) . ";"
    dragCommand .= "sleep 0.4;input motionevent UP " . SHOP_DRAG_X . " 400"

    ; Device pixels. The artwork of row 0 starts at y=252 and is ~140px high.
    ; Aim for the artwork top at ~y=300.
    ; Rows 0 and 1 are already fully visible when the list is opened.
    drags := (row <= 1) ? 0 : Max(1, Round((285 * row - 48) / SHOP_DRAG_SHIFT))
    Loop, % drags {
        adbWriteRaw(dragCommand)
        ; adbWriteRaw returns when the drag is done; let the list settle.
        DelayH(1500)
    }
    shift := Min(drags * SHOP_DRAG_SHIFT, SHOP_LIST_MAX_SHIFT)
    return 252 + 285 * row - shift + 70
}

;-------------------------------------------------------------------------------
; ShopPack_RefineTapY - Find the exact vertical position of the pack tile.
; The scroll position is only an estimate (drag distances differ a bit and the
; event title above the grid wraps onto 1-3 lines depending on the language), so
; look for the gold pack badge in the top right corner of the visible tiles of
; the first column and take the one closest to the estimate. The estimate is at
; most half a row (~72px) off, so the closest badge is always the right row.
; Returns the logical Y to tap; the estimate itself if no badge is found.
;-------------------------------------------------------------------------------
ShopPack_RefineTapY(estimatedTapY) {
    global session, needlesDict

    SHOP_BADGE_TO_TAP_Y := 30 ; needle (inner part of the badge) top -> center of the tile artwork
    needleObj := needlesDict.Get("Shop_TileBadge")
    pNeedle := GetNeedle(A_ScriptDir . "\Needles\ShopTileBadge.png")
    c := needleObj.coords
    count := ImageSearchClient(pNeedle, c.startX, c.startY, c.endX, c.endY, 70, badgeList, "", 0)

    bestY := ""
    bestDiff := 100000
    Loop, Parse, badgeList, `n
    {
        pos := StrSplit(A_LoopField, ",")
        if (pos[2] = "")
            continue
        tapY := pos[2] - MuMuBias() + SHOP_BADGE_TO_TAP_Y
        diff := Abs(tapY - estimatedTapY)
        if (diff < bestDiff) {
            bestDiff := diff
            bestY := tapY
        }
    }

    if (bestY = "" || bestDiff > 72) {
        LogWarn("ShopPack_RefineTapY: no matching tile badge (found " . count . "), using estimate " . estimatedTapY, "ShopClaim.txt")
        return estimatedTapY
    }
    LogDebug("ShopPack_RefineTapY: estimate " . estimatedTapY . " -> " . bestY, "ShopClaim.txt")
    return bestY
}

;-------------------------------------------------------------------------------
; ShopPack_OpenDialog - Tap the pack tile at logical (tapX, tapY) until the
; purchase dialog of the pack is open (its blue OK button is visible).
; Never press OK blindly: if the tile tap was ignored, the OK position would
; hit another pack of the list. Returns true when the dialog is open and the
; OK button is enabled (a greyed-out OK means not enough currency).
;-------------------------------------------------------------------------------
ShopPack_OpenDialog(tapX, tapY, timeoutSeconds := 15) {
    global session

    session.set("failSafe", A_TickCount)
    lastTap := 0
    Loop {
        if (A_TickCount - lastTap > 3000) {
            adbClick_wbb(tapX, tapY)
            lastTap := A_TickCount
        }
        Delay(2)
        if (FindOrLoseImage("Shop_PackDialogOK", 0, 0, 60, true)) {
            DelayH(1000) ; let the dialog finish animating in
            return true
        }
        if ((A_TickCount - session.get("failSafe")) // 1000 > timeoutSeconds) {
            adbTakeScreenshot(A_ScriptDir . "\..\Logs\ShopClaim_dialog_fail.png")
            LogWarn("ShopPack_OpenDialog: pack dialog did not open", "ShopClaim.txt")
            return false
        }
    }
}

;-------------------------------------------------------------------------------
; GoToShopPack - Open the shop from Home, go to "Limited Time / Events" and
; open the purchase dialog of the pack `packID` (ItemID from packdata.dat).
; Returns true when the dialog is open and a pack can be bought with
; BuyShopPack(). Returns false if the shop did not load, the pack dialog did
; not open or there is no currency (0 tickets). The caller is responsible for
; calling GoToMain() afterwards in every case.
;-------------------------------------------------------------------------------
GoToShopPack(packID, loadTimeoutSeconds := 60) {
    global session, g_shopPackTapX, g_shopPackTapY

    SHOP_PACK_COLUMNS_X := [68, 141, 228]

    packIndex := 0
    For idx, id in session.get("shopPackOrder") {
        if (id = packID)
            packIndex := idx - 1
    }
    if (!packIndex && session.get("shopPackOrder")[1] != packID) {
        LogWarn("GoToShopPack: unknown pack " . ShopPack_Name(packID), "ShopClaim.txt")
        return false
    }

    if (!GoToShopFromHome())
        return false

    shopLoaded := false
    session.set("failSafe", A_TickCount)
    failSafeTime := 0
    Loop {
        if (FindOrLoseImage("Shop_TicketIcon", 0, 0, , true)) {
            shopLoaded := true
            break
        }
        Delay(1)
        failSafeTime := (A_TickCount - session.get("failSafe")) // 1000
        CreateStatusMessage("Waiting for shop to load...(" . failSafeTime . "/" . loadTimeoutSeconds . " seconds)")
        if (failSafeTime > loadTimeoutSeconds) {
            LogWarn("GoToShopPack: shop did not load in time", "ShopClaim.txt")
            return false
        }
    }

    ; The tab is ignored while the shop content is still loading, and tapping
    ; the already active tab is harmless, so tap it twice.
    Delay(3)
    adbClick_wbb(204, 458)
    Delay(2)
    adbClick_wbb(204, 458)
    Delay(3)
    ; finding correct tab
    session.set("failSafe", A_TickCount)
    failSafeTime := 0
    Loop {
        if (FindOrLoseImage("Shop_SpecialTicket", 0, 0, , true)) {
            break
        }
        adbClick_wbb(204, 458)
        Delay(3)
        adbClick_wbb(155, 428)
        Delay(5)
        failSafeTime := (A_TickCount - session.get("failSafe")) // 1000
        CreateStatusMessage("Waiting for navigation...(" . failSafeTime . "/" . loadTimeoutSeconds . " seconds)")
        if (failSafeTime > loadTimeoutSeconds) {
            LogWarn("GoToShopPack: navigation failed", "ShopClaim.txt")
            return false
        }
    }

    if (ShopPack_HasNoCurrency()) {
        LogDebug("GoToShopPack: 0 tickets, nothing to buy", "ShopClaim.txt")
        return false
    }

    row := packIndex // 3
    col := Mod(packIndex, 3) + 1
    deviceY := ShopPack_ScrollToRow(row)
    DelayH(1000)
    LogDebug("GoToShopPack: pack=" . ShopPack_Name(packID) . " row=" . row . " col=" . col . " deviceY=" . deviceY, "ShopClaim.txt")
    CreateStatusMessage("Opening shop pack " . ShopPack_Name(packID))
    g_shopPackTapX := SHOP_PACK_COLUMNS_X[col]
    g_shopPackTapY := ShopPack_RefineTapY(ShopPack_DeviceToLogicalY(deviceY))

    return ShopPack_OpenDialog(g_shopPackTapX, g_shopPackTapY)
}

;-------------------------------------------------------------------------------
; ShopPack_HasNoCurrency - True if the ticket counter at the top of the shop
; list shows 0.
;-------------------------------------------------------------------------------
ShopPack_HasNoCurrency() {
    return FindOrLoseImage("Shop_NoTickets", 0, 0, 60, true)
}

;-------------------------------------------------------------------------------
; BuyShopPack - Buy the pack GoToShopPack() opened, once. After a purchase the
; game returns to the pack list, so the same pack tile is opened again when
; needed; call it repeatedly while it returns true to buy more of the pack.
; Returns true when a pack was bought and false if nothing was bought (no
; currency left, the dialog did not open or the purchase did not complete).
; The caller is responsible for GoToMain() afterwards.
;-------------------------------------------------------------------------------
BuyShopPack(purchaseTimeoutSeconds := 30) {
    global session, g_shopPackTapX, g_shopPackTapY

    if (!g_shopPackTapX) {
        LogWarn("BuyShopPack: no pack opened, call GoToShopPack first", "ShopClaim.txt")
        return false
    }

    ; Dialog closed (after a previous purchase the list is shown again)?
    if (!FindOrLoseImage("Shop_PackDialogOK", 0, 0, 60, true)) {
        if (ShopPack_HasNoCurrency()) {
            LogDebug("BuyShopPack: 0 tickets left", "ShopClaim.txt")
            return false
        }
        if (!ShopPack_OpenDialog(g_shopPackTapX, g_shopPackTapY))
            return false
    }

    adbClick_wbb(202, 387)

    session.set("failSafe", A_TickCount)
    failSafeTime := 0
    lastOkTap := A_TickCount
    Loop {
        Delay(1)
        if (FindOrLoseImage("Shop_ExchangeDoneButton", 0, 0, 60, true)) {
            adbClick_wbb(141, 364) ; OK of "Exchange completed"
            Delay(1)
            LogDebug("BuyShopPack: bought pack", "ShopClaim.txt")
            return true
        }
        ; The OK tap is ignored while the dialog is still animating in: tap
        ; again every 4s, but only while the pack dialog is open.
        if (A_TickCount - lastOkTap > 4000 && FindOrLoseImage("Shop_PackDialogOK", 0, 0, 60, true)) {
            adbClick_wbb(202, 387)
            lastOkTap := A_TickCount
        }
        failSafeTime := (A_TickCount - session.get("failSafe")) // 1000
        CreateStatusMessage("Waiting for purchase to complete...(" . failSafeTime . "/" . purchaseTimeoutSeconds . " seconds)")
        if (failSafeTime > purchaseTimeoutSeconds) {
            LogWarn("BuyShopPack: timed out waiting for purchase to complete", "ShopClaim.txt")
            return false
        }
    }
}

;-------------------------------------------------------------------------------
; ShopMonthlyHG_FindNeedleCenter - Locate a needle in its Coords.ahk rect using
; ImageSearchClient and return exact adbClick logical coordinates centered on
; the matched needle, compensating for MuMu client width (e.g. 275 vs 283).
;-------------------------------------------------------------------------------
ShopMonthlyHG_FindNeedleCenter(needleKey, ByRef outX, ByRef outY, variation := 50) {
    global needlesDict, session

    outX := 0
    outY := 0
    needleObj := needlesDict.Get(needleKey)
    if (!IsObject(needleObj))
        return false
    pNeedle := GetNeedle(A_ScriptDir . "\Needles\" . needleObj.imageName . ".png")
    if (!IsObject(pNeedle) || !pNeedle.needle)
        return false
    c := needleObj.coords
    count := ImageSearchClient(pNeedle, c.startX, c.startY, c.endX, c.endY, variation, matchList, "", 1)
    if (count < 1 || matchList = "")
        return false
    firstLine := StrSplit(matchList, "`n")[1]
    pos := StrSplit(firstLine, ",")
    if (pos[1] = "" || pos[2] = "")
        return false
    needleW := Gdip_GetImageWidth(pNeedle.needle)
    needleH := Gdip_GetImageHeight(pNeedle.needle)
    if (needleW <= 0)
        needleW := 14
    if (needleH <= 0)
        needleH := 14
    clientW := 283
    hwnd := getMuMuHwnd(session.get("winTitle"))
    if (hwnd) {
        VarSetCapacity(rc, 16, 0)
        if (DllCall("GetClientRect", "ptr", hwnd, "ptr", &rc)) {
            cw := NumGet(rc, 8, "int")
            if (cw > 0)
                clientW := cw
        }
    }
    outX := Round(((pos[1] + 0) + (needleW / 2)) * 283 / clientW)
    outY := Round(((pos[2] + 0) - MuMuBias()) + (needleH / 2))
    return true
}

;-------------------------------------------------------------------------------
; ShopMonthlyHG_RowHasMonthlyBadge - Return true when the row containing a
; matched Pack Hourglass at rowClientY displays the slate-grey Monthly expiry
; pill (clock + timer, checked language-independently via RGB in Col2 & Col3,
; skipping Col1 where overlays may sit). Starter rows have 0 slate pixels;
; Monthly rows have ~185-198 pixels.
;-------------------------------------------------------------------------------
ShopMonthlyHG_RowHasMonthlyBadge(rowClientY, minSlatePx := 40) {
    global session

    hwnd := getMuMuHwnd(session.get("winTitle"))
    if (!hwnd)
        return false
    pBmp := ImageFrameCache_Get(hwnd)
    if (!pBmp)
        return false
    clientW := Gdip_GetImageWidth(pBmp)
    clientH := Gdip_GetImageHeight(pBmp)
    if (clientW <= 0 || clientH <= 0)
        return false
    y1 := Max(40, rowClientY - 44)
    y2 := Min(clientH - 1, rowClientY - 32)
    if (y2 < y1)
        return false

    scaleX := clientW / 275.0
    cols := [[Round(96 * scaleX), Round(127 * scaleX)], [Round(181 * scaleX), Round(212 * scaleX)]]
    slateCount := 0
    for _, col in cols {
        x1 := Max(0, col[1])
        x2 := Min(clientW - 1, col[2])
        y := y1
        while (y <= y2) {
            x := x1
            while (x <= x2) {
                argb := Gdip_GetPixel(pBmp, x, y)
                r := (argb >> 16) & 0xFF
                g := (argb >> 8) & 0xFF
                b := argb & 0xFF
                if (r >= 105 && r <= 168 && g >= 120 && g <= 182 && b >= 145 && b <= 208 && (b - r) >= 20 && (b - r) <= 65) {
                    slateCount++
                    if (slateCount >= minSlatePx)
                        return true
                }
                x++
            }
            y++
        }
    }
    return false
}

;-------------------------------------------------------------------------------
; ShopMonthlyHG_FindTileMatchingType - Locate a Pack Hourglass tile in the safe
; viewport band (y=125..355) whose row matches wantMonthly (false=Starter,
; true=Monthly). Returns true and outputs exact adbClick logical coords.
;-------------------------------------------------------------------------------
ShopMonthlyHG_FindTileMatchingType(needleKey, wantMonthly, ByRef outX, ByRef outY, variation := 60) {
    global needlesDict, session

    outX := 0
    outY := 0
    needleObj := needlesDict.Get(needleKey)
    if (!IsObject(needleObj))
        return false
    pNeedle := GetNeedle(A_ScriptDir . "\Needles\" . needleObj.imageName . ".png")
    if (!IsObject(pNeedle) || !pNeedle.needle)
        return false
    c := needleObj.coords
    y1 := Max(c.startY, 145)
    y2 := Min(c.endY, 355)
    count := ImageSearchClient(pNeedle, c.startX, y1, c.endX, y2, variation, matchList, "", 0)
    if (count < 1 || matchList = "")
        return false

    needleW := Gdip_GetImageWidth(pNeedle.needle)
    needleH := Gdip_GetImageHeight(pNeedle.needle)
    if (needleW <= 0)
        needleW := 14
    if (needleH <= 0)
        needleH := 14
    clientW := 283
    hwnd := getMuMuHwnd(session.get("winTitle"))
    if (hwnd) {
        VarSetCapacity(rc, 16, 0)
        if (DllCall("GetClientRect", "ptr", hwnd, "ptr", &rc)) {
            cw := NumGet(rc, 8, "int")
            if (cw > 0)
                clientW := cw
        }
    }

    lines := StrSplit(matchList, "`n")
    for _, line in lines {
        pos := StrSplit(line, ",")
        if (pos[1] = "" || pos[2] = "")
            continue
        mx := pos[1] + 0
        my := pos[2] + 0
        isMonthly := ShopMonthlyHG_RowHasMonthlyBadge(my)
        if (wantMonthly = "" || isMonthly = wantMonthly) {
            outX := Round((mx + (needleW / 2)) * 283 / clientW)
            outY := Round((my - MuMuBias()) + (needleH / 2))
            return true
        }
    }
    return false
}

;-------------------------------------------------------------------------------
; ShopMonthlyHG_HasSpecialTicketSentinel - True when the Special Shop Ticket
; icon appears below the Hourglasses section, signalling we passed all HGs.
;-------------------------------------------------------------------------------
ShopMonthlyHG_HasSpecialTicketSentinel(variation := 65) {
    return ShopMonthlyHG_FindNeedleCenter("Shop_SpecialShopTicket", dummyX, dummyY, variation)
}

;-------------------------------------------------------------------------------
; ShopMonthlyHG_SlowScrollDown - Deterministic slow drag without fling inertia
; (~80px in 275x528 client space, less than 1/3 of the Shop viewport).
;-------------------------------------------------------------------------------
ShopMonthlyHG_SlowScrollDown() {
    prof := Prof_Scope(A_ThisFunc)
    adbSwipe("270 620 270 460 750")
    ImageFrameCache_Invalidate()
    DelayH(350)
}

;-------------------------------------------------------------------------------
; ShopMonthlyHG_BuyTileAt - Open a Pack Hourglass tile, tap the >> (MAX) button,
; confirm OK, wait for "Exchange completed", and refresh RAM balances.
; Returns true if at least one hourglass/bundle was purchased.
;-------------------------------------------------------------------------------
ShopMonthlyHG_BuyTileAt(tapX, tapY, ByRef curTickets, ByRef totalHgGained, ByRef totalTicketsSpent, minCost, purchaseTimeoutSeconds := 25) {
    global session
    prof := Prof_Scope(A_ThisFunc)

    if (curTickets >= 0 && curTickets < minCost)
        return false

    beforeTickets := curTickets
    beforeHg := -1
    if (IsObject(balBefore := GetPtcgpbBalances(2, 5000)) && balBefore.ok) {
        beforeTickets := balBefore.shopTickets
        beforeHg := balBefore.packHourglasses
        curTickets := beforeTickets
        if (curTickets < minCost)
            return false
    }

    dialogOpen := false
    openStart := A_TickCount
    lastTap := 0
    Loop {
        if (A_TickCount - lastTap > 2500) {
            adbClick_wbb(tapX, tapY)
            lastTap := A_TickCount
        }
        DelayH(100)
        if (FindOrLoseImage("Shop_PackDialogOK", 0, 0, 60, true)) {
            dialogOpen := true
            break
        }
        if ((A_TickCount - openStart) > 6500)
            break
    }

    if (!dialogOpen) {
        ; Dismiss a possible unaffordable/sold-out dialog (greyed-out OK) cleanly.
        if (!FindOrLoseImage("Shop_TicketIcon", 0, 0, , true)) {
            adbClick_wbb(141, 431)
            DelayH(450)
        }
        return false
    }

    DelayH(180)
    if (ShopMonthlyHG_FindNeedleCenter("Shop_DialogMaxButton", maxX, maxY, 50)) {
        LogDebug("ShopMonthlyHG_BuyTileAt: >> MAX needle matched logical=(" . maxX . "," . maxY . ")", "ShopClaim.txt")
        adbClick_wbb(maxX, maxY)
    } else {
        LogDebug("ShopMonthlyHG_BuyTileAt: >> MAX needle not found, using measured fallback (220,321)", "ShopClaim.txt")
        adbClick_wbb(220, 321)
    }
    DelayH(200)
    adbClick_wbb(201, 386) ; blue OK

    bought := false
    buyStart := A_TickCount
    lastOkTap := A_TickCount
    Loop {
        DelayH(100)
        if (FindOrLoseImage("Shop_ExchangeDoneButton", 0, 0, 60, true)
            || FindOrLoseImage("Shop_PurchaseOKButton", 0, 0, 60, true)) {
            adbClick_wbb(141, 364) ; OK of "Exchange completed"
            DelayH(180)
            dismissStart := A_TickCount
            while ((A_TickCount - dismissStart) < 720) {
                if (!FindOrLoseImage("Shop_ExchangeDoneButton", 0, 0, 60, true)
                    && !FindOrLoseImage("Shop_PurchaseOKButton", 0, 0, 60, true))
                    break
                Sleep, 60
            }
            bought := true
            break
        }
        if ((A_TickCount - lastOkTap) > 4000 && FindOrLoseImage("Shop_PackDialogOK", 0, 0, 60, true)) {
            adbClick_wbb(201, 386)
            lastOkTap := A_TickCount
        }
        if ((A_TickCount - buyStart) // 1000 > purchaseTimeoutSeconds) {
            LogWarn("ShopMonthlyHG_BuyTileAt: timed out waiting for Exchange completed", "ShopClaim.txt")
            adbClick_wbb(141, 431)
            DelayH(400)
            break
        }
    }

    if (bought) {
        balAfter := GetPtcgpbBalances()
        if (IsObject(balAfter) && balAfter.ok) {
            if (beforeTickets >= 0 && balAfter.shopTickets <= beforeTickets)
                totalTicketsSpent += (beforeTickets - balAfter.shopTickets)
            if (beforeHg >= 0 && balAfter.packHourglasses >= beforeHg)
                totalHgGained += (balAfter.packHourglasses - beforeHg)
            curTickets := balAfter.shopTickets
            da := GetCurrentDeviceAccountForMetadata()
            if (da != "" && (fnSetBal := Func("AccountMetadata_SetBalances")))
                fnSetBal.Call(da, balAfter.shinedust, balAfter.packHourglasses, balAfter.wonderHourglasses, balAfter.shopTickets, session.get("scriptName"), session.get("accountFileName"))
        }
    }
    return bought
}

;-------------------------------------------------------------------------------
; ClaimMonthlyShopPackHourglasses - Once per month (resets 1st 06:00 UTC),
; spend available Shop Tickets on Pack Hourglasses: cheap starter packs (2/12
; tickets) first if still available, then monthly packs (3/18 tickets).
; Skips opening the Shop entirely when RAM reports < 2 Shop Tickets.
;-------------------------------------------------------------------------------
ClaimMonthlyShopPackHourglasses(loadTimeoutSeconds := 60, ByRef navigatedToHome := "", accountMeta := "") {
    global session
    prof := Prof_Scope(A_ThisFunc)
    navigatedToHome := false

    curMonth := AccountEligibility_CurrentShopMonthUTC()
    minTickets := (IsObject(accountMeta) && Trim(accountMeta["monthlyShopCol1Month"]) = curMonth) ? 18 : 2
    scriptName := session.get("scriptName")
    accFile := session.get("accountFileName")
    da := GetCurrentDeviceAccountForMetadata()

    bal := GetPtcgpbBalances(2, 5000)
    hasBal := (IsObject(bal) && bal.ok)
    curTickets := hasBal ? bal.shopTickets : -1
    if (hasBal && da != "" && (fnSetBal := Func("AccountMetadata_SetBalances")))
        fnSetBal.Call(da, bal.shinedust, bal.packHourglasses, bal.wonderHourglasses, bal.shopTickets, scriptName, accFile)

    if (hasBal && curTickets < minTickets) {
        LogInfo("Monthly Shop HG skipped (tickets=" . curTickets . " < " . minTickets . ") | account=" . accFile, "ShopClaim.txt")
        return false
    }

    navigatedToHome := true
    GoToMain()
    if (!GoToShopFromHome()) {
        LogWarn("ClaimMonthlyShopPackHourglasses: failed to open Shop", "ShopClaim.txt")
        return false
    }

    shopLoaded := false
    session.set("failSafe", A_TickCount)
    failSafeTime := 0
    Loop {
        if (FindOrLoseImage("Shop_TicketIcon", 0, 0, , true)) {
            shopLoaded := true
            break
        }
        Delay(0.4)
        failSafeTime := (A_TickCount - session.get("failSafe")) // 1000
        CreateStatusMessage("Waiting for shop to load...(" . failSafeTime . "/" . loadTimeoutSeconds . " seconds)")
        if (failSafeTime > loadTimeoutSeconds) {
            LogWarn("ClaimMonthlyShopPackHourglasses: shop did not load in time", "ShopClaim.txt")
            break
        }
    }

    if (!shopLoaded) {
        GoToMain()
        return false
    }

    DelayH(350)
    totalHgGained := 0
    totalTicketsSpent := 0
    doneStarter := false
    doneMonthly := false
    hadBuyFailure := false
    monthlyBought := false
    monthlyCol3Cleared := false
    monthlyCol1Cleared := false
    reachedSentinel := false
    maxScrollSteps := 8

    ; Closed-loop, language-independent scroll over Main -> Tickets.
    ; Slow 160px/750ms drags (~80px client step) prevent fling overshoot.
    ; Starter rows have no slate expiry pill above them; Monthly rows have one.
    ; Special Shop Ticket acts as the deterministic stop sentinel below Monthly.
    Loop, % (maxScrollSteps + 1) {
        if (curTickets >= 0 && curTickets < minTickets)
            break

        if (!doneStarter) {
            starterFound := false
            starterFailed := false
            if (curTickets < 0 || curTickets >= 12) {
                if (ShopMonthlyHG_FindTileMatchingType("Shop_PackHourglass_Col3", false, tx, ty)) {
                    starterFound := true
                    LogDebug("ClaimMonthlyShopPackHourglasses: Starter Col3 at logical=(" . tx . "," . ty . ") step=" . (A_Index - 1), "ShopClaim.txt")
                    if (!ShopMonthlyHG_BuyTileAt(tx, ty, curTickets, totalHgGained, totalTicketsSpent, 12)) {
                        starterFailed := true
                        hadBuyFailure := true
                    }
                }
            }
            if (curTickets < 0 || curTickets >= 2) {
                if (ShopMonthlyHG_FindTileMatchingType("Shop_PackHourglass_Col1", false, tx, ty)) {
                    starterFound := true
                    LogDebug("ClaimMonthlyShopPackHourglasses: Starter Col1 at logical=(" . tx . "," . ty . ") step=" . (A_Index - 1), "ShopClaim.txt")
                    if (!ShopMonthlyHG_BuyTileAt(tx, ty, curTickets, totalHgGained, totalTicketsSpent, 2)) {
                        starterFailed := true
                        hadBuyFailure := true
                    }
                }
            }
            if (starterFound && !starterFailed)
                doneStarter := true
        }

        if (!doneMonthly) {
            monthlyFound := false
            monthlyFailed := false
            if (curTickets < 0 || curTickets >= 18) {
                if (ShopMonthlyHG_FindTileMatchingType("Shop_PackHourglass_Col3", true, tx, ty)) {
                    monthlyFound := true
                    LogDebug("ClaimMonthlyShopPackHourglasses: Monthly Col3 at logical=(" . tx . "," . ty . ") step=" . (A_Index - 1), "ShopClaim.txt")
                    if (ShopMonthlyHG_BuyTileAt(tx, ty, curTickets, totalHgGained, totalTicketsSpent, 18)) {
                        monthlyBought := true
                        if (curTickets < 0 || curTickets >= 18)
                            monthlyCol3Cleared := true
                    } else {
                        monthlyFailed := true
                        hadBuyFailure := true
                    }
                }
            }
            if (curTickets < 0 || curTickets >= 3) {
                if (ShopMonthlyHG_FindTileMatchingType("Shop_PackHourglass_Col1", true, tx, ty)) {
                    monthlyFound := true
                    LogDebug("ClaimMonthlyShopPackHourglasses: Monthly Col1 at logical=(" . tx . "," . ty . ") step=" . (A_Index - 1), "ShopClaim.txt")
                    if (ShopMonthlyHG_BuyTileAt(tx, ty, curTickets, totalHgGained, totalTicketsSpent, 3)) {
                        monthlyBought := true
                        if (curTickets < 0 || curTickets >= 3)
                            monthlyCol1Cleared := true
                    } else {
                        monthlyFailed := true
                        hadBuyFailure := true
                    }
                }
            }
            if (monthlyFound && !monthlyFailed) {
                doneMonthly := true
                break
            }
        }

        if (curTickets >= 0 && curTickets < ((minTickets >= 18) ? 18 : (doneStarter ? 3 : 2)))
            break

        if (ShopMonthlyHG_HasSpecialTicketSentinel()) {
            reachedSentinel := true
            if (!hadBuyFailure) {
                if (curTickets < 0 || curTickets >= 18)
                    monthlyCol3Cleared := true
                if (curTickets < 0 || curTickets >= 3)
                    monthlyCol1Cleared := true
            }
            LogDebug("ClaimMonthlyShopPackHourglasses: Special Shop Ticket sentinel reached at step=" . (A_Index - 1), "ShopClaim.txt")
            break
        }

        if (A_Index <= maxScrollSteps)
            ShopMonthlyHG_SlowScrollDown()
    }

    GoToMain()
    shouldStampMonth := (!hadBuyFailure && monthlyCol3Cleared && monthlyCol1Cleared)
    shouldStampCol1 := (!hadBuyFailure && !shouldStampMonth && monthlyCol1Cleared)
    if (da != "" && shouldStampMonth) {
        AccountMetadata_SetMonthlyShopPackMonth(da, curMonth, scriptName, accFile)
    } else if (da != "" && shouldStampCol1) {
        AccountMetadata_SetMonthlyShopCol1Month(da, curMonth, scriptName, accFile)
        LogInfo("Monthly Shop HG: stamped Col1 cleared for " . curMonth . " (minTickets=18) | account=" . accFile . " | monthlyBought=" . (monthlyBought ? 1 : 0) . " | reachedSentinel=" . (reachedSentinel ? 1 : 0) . " | remainingTickets=" . curTickets, "ShopClaim.txt")
    } else if (da != "") {
        LogInfo("Monthly Shop HG: skipped stamping month " . curMonth . " | account=" . accFile . " | hadBuyFailure=" . (hadBuyFailure ? 1 : 0) . " | monthlyBought=" . (monthlyBought ? 1 : 0) . " | col3Cleared=" . (monthlyCol3Cleared ? 1 : 0) . " | col1Cleared=" . (monthlyCol1Cleared ? 1 : 0) . " | reachedSentinel=" . (reachedSentinel ? 1 : 0) . " | remainingTickets=" . curTickets, "ShopClaim.txt")
    }
    LogInfo("Monthly Shop HG complete | account=" . accFile . " | bought=" . totalHgGained . " Pack HG | ticketsSpent=" . totalTicketsSpent . " | remainingTickets=" . curTickets, "ShopClaim.txt")
    return (totalHgGained > 0)
}
