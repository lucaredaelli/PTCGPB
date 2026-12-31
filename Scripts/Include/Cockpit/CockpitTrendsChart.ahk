;===============================================================================
; CockpitTrendsChart.ahk - Native GDI+ 6h trend charts for Cockpit "Trends"
;===============================================================================

CockpitTrends_RenderToPicture(hPic, W, H, paceCsv, avgCsv, stkCsv, liveRph, liveAvgSec, ByRef prevHbm) {
    if (!hPic || W <= 100 || H <= 80)
        return false

    pBmp := Gdip_CreateBitmap(W, H)
    if (!pBmp)
        return false

    G := Gdip_GraphicsFromImage(pBmp)
    if (!G) {
        Gdip_DisposeImage(pBmp)
        return false
    }
    Gdip_SetSmoothingMode(G, 4) ; AntiAlias
    Gdip_SetTextRenderingHint(G, 4) ; AntiAliasGridFit

    Gdip_GraphicsClear(G, 0xFF0B0C0E)

    gap := 12
    cw := Floor((W - gap * 2) / 3)
    ch := H

    paceRaw := Metrics_ParseCsvInts(paceCsv)
    paceVals := []
    completedSum := 0
    completedCnt := 0
    nPace := paceRaw.Length()
    Loop, %nPace% {
        valPerHour := (paceRaw[A_Index] + 0) * 2
        if (A_Index = nPace && (liveRph + 0) > 0) {
            paceVals.Push(liveRph + 0)
        } else {
            paceVals.Push(valPerHour)
            if (valPerHour > 0) {
                completedSum += valPerHour
                completedCnt++
            }
        }
    }
    while (paceVals.Length() < 12)
        paceVals.InsertAt(1, 0)
    paceBig := ((liveRph + 0) > 0) ? ((liveRph + 0) . "/h") : (paceVals[paceVals.Length()] > 0 ? (paceVals[paceVals.Length()] . "/h") : "-")
    paceSub := (completedCnt > 0) ? ("avg " . Round(completedSum / completedCnt) . "/h") : ""

    avgRaw := Metrics_ParseCsvInts(avgCsv)
    avgVals := []
    minAvg := 0
    lastNonZeroAvg := 0
    for _, v in avgRaw {
        vi := v + 0
        if (vi > 0) {
            lastNonZeroAvg := vi
            if (minAvg = 0 || vi < minAvg)
                minAvg := vi
        }
        avgVals.Push(vi)
    }
    if (lastNonZeroAvg > 0) {
        firstNonZeroIdx := 0
        Loop, % avgVals.Length() {
            if (avgVals[A_Index] > 0) {
                firstNonZeroIdx := A_Index
                break
            }
        }
        if (firstNonZeroIdx > 0) {
            fillVal := avgVals[firstNonZeroIdx]
            Loop, % avgVals.Length() {
                if (A_Index < firstNonZeroIdx)
                    continue
                if (avgVals[A_Index] > 0)
                    fillVal := avgVals[A_Index]
                else
                    avgVals[A_Index] := fillVal
            }
        }
    }
    while (avgVals.Length() < 12)
        avgVals.InsertAt(1, 0)
    avgBig := ((liveAvgSec + 0) > 0) ? Metrics_FormatDurationMS(liveAvgSec + 0) : "-"
    avgSub := (minAvg > 0) ? ("min " . Metrics_FormatDurationMS(minAvg)) : ""

    stkVals := Metrics_ParseCsvInts(stkCsv)
    while (stkVals.Length() < 12)
        stkVals.InsertAt(1, 0)

    CockpitTrends_DrawLineCard(G, 0, 0, cw, ch, "THROUGHPUT", paceBig, paceSub, paceVals, 0xFF4CC9F0, 0x2E4CC9F0)
    CockpitTrends_DrawLineCard(G, cw + gap, 0, cw, ch, "AVG RUN", avgBig, avgSub, avgVals, 0xFF63E6BE, 0x2E63E6BE)
    CockpitTrends_DrawBarCard(G, (cw + gap) * 2, 0, cw, ch, "STUCKS", stkVals, 0xFFFFD166, 0xFFEF476F)

    Gdip_DeleteGraphics(G)
    hBitmap := Gdip_CreateHBITMAPFromBitmap(pBmp, 0xFF0B0C0E)
    Gdip_DisposeImage(pBmp)
    if (!hBitmap)
        return false

    SendMessage, 0x172, 0, %hBitmap%, , ahk_id %hPic% ; STM_SETIMAGE, IMAGE_BITMAP
    if (prevHbm)
        DllCall("DeleteObject", "Ptr", prevHbm)
    prevHbm := hBitmap
    return true
}

CockpitTrends_DrawCardBase(G, x, y, w, h, title, bigVal, bigColor, rightSub) {
    brCard := Gdip_BrushCreateSolid(0xFF15171B)
    penBord := Gdip_CreatePen(0xFF262B36, 1)
    Gdip_FillRoundedRectangle(G, brCard, x, y, w - 1, h - 1, 8)
    Gdip_DrawRoundedRectangle(G, penBord, x, y, w - 1, h - 1, 8)
    Gdip_DeleteBrush(brCard)
    Gdip_DeletePen(penBord)

    Gdip_TextToGraphics(G, title, "x" . (x + 14) . " y" . (y + 11) . " w" . (w - 110) . " h16 Left Bold cFF95A1A8 s10", "Segoe UI")
    bigHex := Format("{:08X}", bigColor)
    Gdip_TextToGraphics(G, bigVal, "x" . (x + 14) . " y" . (y + 27) . " w140 h28 Left Bold c" . bigHex . " s20", "Segoe UI")
    if (rightSub != "")
        Gdip_TextToGraphics(G, rightSub, "x" . (x + w - 114) . " y" . (y + 13) . " w100 h16 Right cFF7D8790 s9", "Segoe UI")
}

CockpitTrends_DrawLineCard(G, x, y, w, h, title, bigVal, rightSub, vals, lineColor, fillColor) {
    CockpitTrends_DrawCardBase(G, x, y, w, h, title, bigVal, lineColor, rightSub)

    px := x + 16
    py := y + 66
    pw := w - 32
    ph := h - 98
    penGrid := Gdip_CreatePen(0xFF22262E, 1)
    Loop, 3 {
        gy := py + Round((A_Index - 1) * (ph / 2))
        Gdip_DrawLine(G, penGrid, px, gy, px + pw, gy)
    }
    Gdip_DeletePen(penGrid)

    n := vals.Length()
    if (n >= 2) {
        minV := vals[1]
        maxV := vals[1]
        for _, v in vals {
            if (v < minV)
                minV := v
            if (v > maxV)
                maxV := v
        }
        if (maxV > 0) {
            span := maxV - minV
            if (span < 4)
                span := 4
            pad := span * 0.18
            lo := (minV - pad > 0) ? (minV - pad) : 0
            hi := maxV + pad

            ptsStr := ""
            fillStr := px . "," . (py + ph)
            coords := []
            for i, v in vals {
                cx := px + Round((i - 1) * (pw / (n - 1)))
                cy := py + ph - Round(((v - lo) / (hi - lo)) * ph)
                coords.Push([cx, cy])
                ptsStr .= (ptsStr != "" ? "|" : "") . cx . "," . cy
                fillStr .= "|" . cx . "," . cy
            }
            fillStr .= "|" . (px + pw) . "," . (py + ph)

            brFill := Gdip_BrushCreateSolid(fillColor)
            Gdip_FillPolygon(G, brFill, fillStr)
            Gdip_DeleteBrush(brFill)

            penLine := Gdip_CreatePen(lineColor, 2.2)
            Gdip_DrawLines(G, penLine, ptsStr)
            Gdip_DeletePen(penLine)

            brDot := Gdip_BrushCreateSolid(lineColor)
            brRing := Gdip_BrushCreateSolid(0xFF15171B)
            for i, pt in coords {
                r := (i = n) ? 4.5 : 2.5
                if (i = n)
                    Gdip_FillEllipse(G, brRing, pt[1] - r - 1.5, pt[2] - r - 1.5, (r + 1.5) * 2, (r + 1.5) * 2)
                Gdip_FillEllipse(G, brDot, pt[1] - r, pt[2] - r, r * 2, r * 2)
            }
            Gdip_DeleteBrush(brDot)
            Gdip_DeleteBrush(brRing)
        }
    }

    CockpitTrends_DrawTimeAxis(G, px, py, pw, ph)
}

CockpitTrends_DrawTimeAxis(G, px, py, pw, ph) {
    tRight := A_Now
    tMid := tRight
    EnvAdd, tMid, -3, Hours
    tLeft := tRight
    EnvAdd, tLeft, -6, Hours
    FormatTime, sLeft, %tLeft%, HH:mm
    FormatTime, sMid, %tMid%, HH:mm
    FormatTime, sRight, %tRight%, HH:mm
    yLbl := py + ph + 7
    Gdip_TextToGraphics(G, sLeft, "x" . px . " y" . yLbl . " w44 h14 Left cFF6C757D s9", "Segoe UI")
    Gdip_TextToGraphics(G, sMid, "x" . (px + Round(pw / 2) - 22) . " y" . yLbl . " w44 h14 Center cFF6C757D s9", "Segoe UI")
    Gdip_TextToGraphics(G, sRight, "x" . (px + pw - 44) . " y" . yLbl . " w44 h14 Right cFF6C757D s9", "Segoe UI")
}

CockpitTrends_DrawBarCard(G, x, y, w, h, title, vals, barColor, peakColor) {
    n := vals.Length()
    total := 0
    maxV := 0
    for _, v in vals {
        vi := v + 0
        total += vi
        if (vi > maxV)
            maxV := vi
    }
    bigColor := (total > 0) ? barColor : 0xFF63E6BE
    rightSub := (total > 0) ? ("peak " . maxV) : ""
    CockpitTrends_DrawCardBase(G, x, y, w, h, title, total, bigColor, rightSub)

    px := x + 16
    py := y + 66
    pw := w - 32
    ph := h - 98
    penGrid := Gdip_CreatePen(0xFF22262E, 1)
    Loop, 3 {
        gy := py + Round((A_Index - 1) * (ph / 2))
        Gdip_DrawLine(G, penGrid, px, gy, px + pw, gy)
    }
    Gdip_DeletePen(penGrid)

    if (n > 0) {
        slotW := pw / n
        bw := (Floor(slotW * 0.62) > 6) ? Floor(slotW * 0.62) : 6
        scaleMax := (maxV > 0) ? maxV : 1
        brZero := Gdip_BrushCreateSolid(0xFF2A303C)
        brBar := Gdip_BrushCreateSolid(barColor)
        brPeak := Gdip_BrushCreateSolid(peakColor)
        for i, v in vals {
            vi := v + 0
            bx := px + Round((i - 1) * slotW + (slotW - bw) / 2)
            if (vi <= 0) {
                Gdip_FillRoundedRectangle(G, brZero, bx, py + ph - 3, bw, 3, 1.5)
            } else {
                bh := Round((vi / scaleMax) * (ph - 6))
                if (bh < 6)
                    bh := 6
                by := py + ph - bh
                Gdip_FillRoundedRectangle(G, (vi >= 2) ? brPeak : brBar, bx, by, bw, bh, 3)
            }
        }
        Gdip_DeleteBrush(brZero)
        Gdip_DeleteBrush(brBar)
        Gdip_DeleteBrush(brPeak)
    }

    CockpitTrends_DrawTimeAxis(G, px, py, pw, ph)
}
