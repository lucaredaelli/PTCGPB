;===============================================================================
; NativeEngine.ahk - Opt-in shared daemon capture (P1), AVX2 VisionCore (P2),
; and shared persistent RapidOCR broker (P3A). Controlled per-instance via
; PTCGPB_NATIVE_ENGINE env var, Scripts\NativeEngineOverrides.ini [Instances],
; or global Settings.ini [ToolsAndSystem] useNativeEngine (default 0).
;===============================================================================

global g_nativeFrameDirty := true
global g_nativeCapFlags := 0

NativeEngine_Enabled() {
    global botConfig, session
    static resolved := -1

    if (resolved >= 0)
        return (resolved = 1)

    EnvGet, envVal, PTCGPB_NATIVE_ENGINE
    if (envVal = "1" || envVal = "0") {
        resolved := (envVal = "1") ? 1 : 0
        return (resolved = 1)
    }

    scriptName := IsObject(session) ? session.get("scriptName") : ""
    if (scriptName != "") {
        ovrIni := NativeEngine_BinDir() . "\..\NativeEngineOverrides.ini"
        if (FileExist(ovrIni)) {
            IniRead, ovrVal, %ovrIni%, Instances, %scriptName%, %A_Space%
            ovrVal := Trim(ovrVal)
            if (ovrVal = "1" || ovrVal = "0") {
                resolved := (ovrVal = "1") ? 1 : 0
                return (resolved = 1)
            }
        }
    }

    iniPath := IsObject(session) ? session.get("scriptIniFile") : ""
    if (iniPath != "") {
        IniRead, instVal, %iniPath%, Performance, useNativeEngine, %A_Space%
        instVal := Trim(instVal)
        if (instVal = "1" || instVal = "0") {
            resolved := (instVal = "1") ? 1 : 0
            return (resolved = 1)
        }
    }

    if (IsObject(botConfig) && IsObject(session) && scriptName != "" && iniPath != "") {
        resolved := (botConfig.get("useNativeEngine") = "1") ? 1 : 0
        return (resolved = 1)
    }
    return IsObject(botConfig) ? (botConfig.get("useNativeEngine") = "1") : false
}

NativeEngine_ProfScope(name) {
    if (IsFunc("Prof_Scope"))
        return Func("Prof_Scope").Call(name)
    return ""
}

NativeEngine_BinDir() {
    static binDir := ""
    if (binDir != "")
        return binDir

    SplitPath, A_LineFile, , lineDir
    if (lineDir != "" && InStr(FileExist(lineDir), "D")) {
        binDir := lineDir
        return binDir
    }
    cand := A_ScriptDir . "\Include"
    if (InStr(FileExist(cand), "D")) {
        binDir := cand
        return binDir
    }
    if (IsFunc("getScriptBaseFolder")) {
        cand := Func("getScriptBaseFolder").Call() . "\Scripts\Include"
        if (InStr(FileExist(cand), "D")) {
            binDir := cand
            return binDir
        }
    }
    cand := A_ScriptDir . "\..\Scripts\Include"
    if (InStr(FileExist(cand), "D"))
        binDir := cand
    return binDir
}

NativeEngine_LoadClientDll() {
    static path := "", tried := false
    if (tried)
        return path
    tried := true
    dir := NativeEngine_BinDir()
    if (dir = "")
        return ""
    cand := dir . "\RegionCapClient.dll"
    if (FileExist(cand) && DllCall("LoadLibrary", "Str", cand, "Ptr"))
        path := cand
    return path
}

NativeEngine_LoadVisionDll() {
    static path := "", tried := false
    if (tried)
        return path
    tried := true
    dir := NativeEngine_BinDir()
    if (dir = "")
        return ""
    cand := dir . "\VisionCore.dll"
    if (FileExist(cand) && DllCall("LoadLibrary", "Str", cand, "Ptr"))
        path := cand
    return path
}

NativeEngine_HasAvx2() {
    static cached := -1
    if (cached >= 0)
        return cached
    dll := NativeEngine_LoadVisionDll()
    if (dll = "") {
        cached := 0
        return 0
    }
    cached := DllCall(dll . "\VC_HasAVX2", "Cdecl Int") ? 1 : 0
    return cached
}

NativeEngine_EnsureCapDaemon() {
    dll := NativeEngine_LoadClientDll()
    if (dll = "")
        return false
    if (DllCall(dll . "\RCC_Connect", "Cdecl Int"))
        return true

    binDir := NativeEngine_BinDir()
    exe := binDir . "\RegionCapDaemon.exe"
    if (!FileExist(exe))
        return false

    hMtx := DllCall("CreateMutexA", "ptr", 0, "int", 0, "astr", "Local\PTCGPB_CapDaemon_Launch", "ptr")
    if (hMtx)
        DllCall("WaitForSingleObject", "ptr", hMtx, "uint", 3000)

    ok := DllCall(dll . "\RCC_Connect", "Cdecl Int")
    if (!ok) {
        Run, "%exe%", %binDir%, Hide UseErrorLevel
        if (!ErrorLevel) {
            tStart := A_TickCount
            while (A_TickCount - tStart < 3000) {
                Sleep, 50
                if (DllCall(dll . "\RCC_Connect", "Cdecl Int")) {
                    ok := true
                    break
                }
            }
        }
    }

    if (hMtx) {
        DllCall("ReleaseMutex", "ptr", hMtx)
        DllCall("CloseHandle", "ptr", hMtx)
    }
    return (ok ? true : false)
}

NativeEngine_InitCapture(hwnd) {
    global g_regionCapMode, g_nativeCapFlags
    infoFn := IsFunc("LogInfo") ? "LogInfo" : ""
    warnFn := IsFunc("LogWarn") ? "LogWarn" : ""

    if (!hwnd)
        return 0
    if (!NativeEngine_EnsureCapDaemon()) {
        if (warnFn)
            %warnFn%("NativeEngine: RegionCapDaemon unavailable; falling back")
        return 0
    }
    dll := NativeEngine_LoadClientDll()
    if (dll = "")
        return 0

    VarSetCapacity(rc, 16, 0)
    DllCall("GetClientRect", "ptr", hwnd, "ptr", &rc)
    clientW := NumGet(rc, 8, "int"), clientH := NumGet(rc, 12, "int")
    if (clientW < 40 || clientH < 40)
        return 0

    candidates := [{flags: 4, name: "DWM"}]
    if (IsFunc("RegionCap_WgcSupportedOS") && Func("RegionCap_WgcSupportedOS").Call())
        candidates.Push({flags: 2, name: "WGC"})

    lastFail := ""
    for _, cand in candidates {
        passes := 0, tested := 0, text := "", lastOkText := "", failed := false
        grabFlags := cand.flags | 1
        Loop, 12 {
            w := clientW // 2, h := clientH // 3
            Random, x, 0, clientW - w
            Random, y, 0, clientH - h
            rect := x . "," . y . " " . w . "x" . h

            if (!RegionCap_PrintWindowRect(hwnd, x, y, w, h, ref)) {
                text := "PrintWindow reference failed"
                continue
            }
            if (RegionCap_IsPlain(ref, w, h)) {
                text := "reference at " . rect . " is plain, trying another rectangle"
                Sleep, 300
                continue
            }

            copied := false
            fw := 0, fh := 0, fStride := 0, fSeq := 0
            fPtr := 0
            Loop, 3 {
                fPtr := DllCall(dll . "\RCC_GrabFrameEx", "ptr", hwnd, "uint", 0, "uint", grabFlags, "int*", fw, "int*", fh, "int*", fStride, "uint64*", fSeq, "Cdecl Ptr")
                if (fPtr && x + w <= fw && y + h <= fh) {
                    copied := true
                    break
                }
                Sleep, 200
            }
            tested++
            if (!copied) {
                lastFail := cand.name . " failed at " . rect . " (err=" . DllCall(dll . "\RCC_LastErr", "Cdecl UInt") . ")"
                failed := true
                break
            }

            VarSetCapacity(buf, w * h * 4, 0)
            Loop, % h
                DllCall("RtlMoveMemory", "ptr", &buf + (A_Index - 1) * w * 4, "ptr", fPtr + (y + A_Index - 1) * fStride + x * 4, "uptr", w * 4)

            if (RegionCap_IsPlain(buf, w, h)) {
                lastFail := cand.name . " blank at " . rect
                failed := true
                break
            }
            match := RegionCap_MatchRatio(buf, ref, w, h)
            if (match < 0.5) {
                lastFail := cand.name . " differs from PrintWindow (" . Round(match * 100) . "% match)"
                failed := true
                break
            }
            passes++
            lastOkText := "ok, " . passes . " rectangle(s), last " . rect . " " . Round(match * 100) . "% match"
            text := lastOkText
            if (passes >= 2)
                break
        }

        if (!failed && (passes >= 2 || (passes > 0 && tested > 0))) {
            g_nativeCapFlags := cand.flags
            g_regionCapMode := 4
            NativeEngine_LoadVisionDll()
            if (infoFn)
                %infoFn%("Fast screen capture enabled with RegionCapDaemon [" . cand.name . "] (SHM + VisionCore AVX2=" . NativeEngine_HasAvx2() . "): " . (lastOkText != "" ? lastOkText : text))
            return 4
        }
        if (lastFail = "")
            lastFail := cand.name . " inconclusive (" . text . ")"
        if (!failed && tested = 0) {
            if (infoFn)
                %infoFn%("NativeEngine capture probe " . lastFail . "; skipping fallback")
            break
        }
        if (infoFn)
            %infoFn%("NativeEngine capture probe " . lastFail . "; trying next backend")
    }

    g_nativeCapFlags := 0
    if (warnFn)
        %warnFn%("NativeEngine capture test failed (" . lastFail . "); falling back")
    return 0
}

NativeEngine_InvalidateFrame() {
    global g_nativeFrameDirty
    g_nativeFrameDirty := true
}

NativeEngine_GrabFrame(hwnd, ByRef outPtr, ByRef outW, ByRef outH, ByRef outStride, forceFresh := false) {
    global g_nativeFrameDirty, g_nativeCapFlags
    static failCooldownUntil := 0
    prof := NativeEngine_ProfScope(A_ThisFunc)
    if (failCooldownUntil > 0 && DllCall("GetTickCount64", "Int64") < failCooldownUntil)
        return false
    dll := NativeEngine_LoadClientDll()
    if (dll = "" || !hwnd)
        return false
    maxAge := (forceFresh || g_nativeFrameDirty) ? 0 : 50
    outW := 0, outH := 0, outStride := 0, seq := 0
    outPtr := DllCall(dll . "\RCC_GrabFrameEx", "ptr", hwnd, "uint", maxAge, "uint", g_nativeCapFlags, "int*", outW, "int*", outH, "int*", outStride, "uint64*", seq, "Cdecl Ptr")
    if (!outPtr) {
        if (NativeEngine_EnsureCapDaemon()) {
            outW := 0, outH := 0, outStride := 0, seq := 0
            outPtr := DllCall(dll . "\RCC_GrabFrameEx", "ptr", hwnd, "uint", 0, "uint", g_nativeCapFlags, "int*", outW, "int*", outH, "int*", outStride, "uint64*", seq, "Cdecl Ptr")
        }
        if (!outPtr) {
            failCooldownUntil := DllCall("GetTickCount64", "Int64") + 5000
            return false
        }
    }
    failCooldownUntil := 0
    g_nativeFrameDirty := false
    return true
}

NativeEngine_CopyRectToBuffer(hwnd, x1, y1, w, h, dstBits) {
    if (!NativeEngine_GrabFrame(hwnd, fPtr, fw, fh, fStride, true))
        return false
    if (x1 < 0 || y1 < 0 || x1 + w > fw || y1 + h > fh)
        return false
    rowBytes := w * 4
    Loop, % h
        DllCall("RtlMoveMemory", "ptr", dstBits + (A_Index - 1) * rowBytes, "ptr", fPtr + (y1 + A_Index - 1) * fStride + x1 * 4, "uptr", rowBytes)
    return true
}

NativeEngine_VisionReady() {
    global g_regionCapMode
    return (g_regionCapMode = 4 && NativeEngine_Enabled() && NativeEngine_LoadVisionDll() != "")
}

NativeEngine_GetNeedleSlot(pNeedle) {
    static slotMap := {}, nextSlot := 0

    isObj := IsObject(pNeedle)
    if (!isObj)
        return -1
    if (pNeedle.HasKey("vcSlot") && pNeedle.vcSlot >= 0)
        return pNeedle.vcSlot

    needleBmp := pNeedle.needle
    if (!needleBmp)
        return -1
    if (slotMap.HasKey(needleBmp)) {
        pNeedle.vcSlot := slotMap[needleBmp]
        return slotMap[needleBmp]
    }
    if (nextSlot >= 1024)
        return -1

    vcDll := NativeEngine_LoadVisionDll()
    if (vcDll = "")
        return -1

    Gdip_GetImageDimensions(needleBmp, nw, nh)
    if (nw <= 0 || nh <= 0)
        return -1
    if (Gdip_LockBits(needleBmp, 0, 0, nw, nh, nStride, nScan, nData, 1))
        return -1

    slot := nextSlot
    ok := DllCall(vcDll . "\VC_LoadNeedle", "int", slot, "ptr", nScan, "int", nw, "int", nh, "int", nStride, "Cdecl Int")
    Gdip_UnlockBits(needleBmp, nData)
    if (!ok)
        return -1

    nextSlot++
    slotMap[needleBmp] := slot
    pNeedle.vcSlot := slot
    return slot
}

NativeEngine_ImageSearchClient(pNeedle, x1, y1, x2, y2, variation, ByRef outPos, instances := 1, hwnd := "") {
    global session
    prof := NativeEngine_ProfScope(A_ThisFunc)
    outPos := ""
    if (!NativeEngine_VisionReady())
        return -9999
    if (hwnd = "")
        hwnd := getMuMuHwnd(session.get("winTitle"))
    if (!NativeEngine_GrabFrame(hwnd, hayPtr, fw, fh, fStride, false))
        return -9999
    slot := NativeEngine_GetNeedleSlot(pNeedle)
    if (slot < 0)
        return -9999

    vcDll := NativeEngine_LoadVisionDll()
    maxOut := (instances = 0) ? 256 : instances
    VarSetCapacity(outXY, maxOut * 8, 0)
    r := DllCall(vcDll . "\VC_Search", "ptr", hayPtr, "int", fw, "int", fh, "int", fStride
        , "int", slot, "int", x1, "int", y1, "int", x2, "int", y2
        , "int", variation, "int", instances, "ptr", &outXY, "int", maxOut, "Cdecl Int")
    if (r < 0)
        return -9999
    if (r > 0) {
        cap := (r > maxOut) ? maxOut : r
        Loop, % cap {
            px := NumGet(outXY, (A_Index - 1) * 8, "int")
            py := NumGet(outXY, (A_Index - 1) * 8 + 4, "int")
            outPos .= (A_Index > 1 ? "`n" : "") . px . "," . py
        }
    }
    return r
}

NativeEngine_CardLoadingFindLayout(needleDir := "") {
    global session
    prof := NativeEngine_ProfScope(A_ThisFunc)
    if (!NativeEngine_VisionReady())
        return -1
    hwnd := getMuMuHwnd(session.get("winTitle"))
    if (!NativeEngine_GrabFrame(hwnd, hayPtr, fw, fh, fStride, false))
        return -1

    dir := (needleDir != "") ? needleDir : (A_ScriptDir . "\Needles")
    slots := []
    Loop, 6 {
        path := dir . "\lag" . A_Index . ".png"
        if (!FileExist(path))
            return -1
        s := NativeEngine_GetNeedleSlot(GetNeedle(path))
        if (s < 0)
            return -1
        slots.Push(s)
    }

    yBias := MuMuBias()
    layouts := CardLoading_Layouts()
    reqSz := 24, resSz := 12, totalChecks := 42
    VarSetCapacity(reqs, reqSz * totalChecks, 0)
    VarSetCapacity(ress, resSz * totalChecks, 0)

    k := 0
    Loop, 6 {
        count := 7 - A_Index
        layout := layouts[count]
        for idx, pt in layout {
            nSlot := slots[idx]
            rx1 := pt[1], ry1 := pt[2] + yBias
            rx2 := pt[1] + 20, ry2 := pt[2] + 2 + yBias
            if (rx1 < 0)
                rx1 := 0
            if (ry1 < 0)
                ry1 := 0
            if (rx2 > fw - 1)
                rx2 := fw - 1
            if (ry2 > fh - 1)
                ry2 := fh - 1
            off := k * reqSz
            NumPut(nSlot, reqs, off + 0, "int"), NumPut(rx1, reqs, off + 4, "int"), NumPut(ry1, reqs, off + 8, "int")
            NumPut(rx2, reqs, off + 12, "int"), NumPut(ry2, reqs, off + 16, "int"), NumPut(40, reqs, off + 20, "int")
            k++

            sx1 := pt[1], sy1 := pt[2] + 3 + yBias
            sx2 := pt[1] + 20, sy2 := pt[2] + 5 + yBias
            if (sx1 < 0)
                sx1 := 0
            if (sy1 < 0)
                sy1 := 0
            if (sx2 > fw - 1)
                sx2 := fw - 1
            if (sy2 > fh - 1)
                sy2 := fh - 1
            off := k * reqSz
            NumPut(nSlot, reqs, off + 0, "int"), NumPut(sx1, reqs, off + 4, "int"), NumPut(sy1, reqs, off + 8, "int")
            NumPut(sx2, reqs, off + 12, "int"), NumPut(sy2, reqs, off + 16, "int"), NumPut(25, reqs, off + 20, "int")
            k++
        }
    }

    vcDll := NativeEngine_LoadVisionDll()
    DllCall(vcDll . "\VC_SearchBatch", "ptr", hayPtr, "int", fw, "int", fh, "int", fStride
        , "ptr", &reqs, "int", totalChecks, "int", 0, "ptr", &ress, "Cdecl Int")

    k := 0
    Loop, 6 {
        count := 7 - A_Index
        layout := layouts[count]
        score := 0
        for idx, pt in layout {
            edgeCnt := NumGet(ress, k * resSz, "int")
            k++
            shadCnt := NumGet(ress, k * resSz, "int")
            k++
            if (edgeCnt != 1 && shadCnt = 1)
                score++
        }
        if (score = layout.MaxIndex())
            return count
    }
    return 0
}

NativeEngine_OcrPipeName() {
    static pipeName := ""
    if (pipeName != "")
        return pipeName
    sid := 0
    DllCall("ProcessIdToSessionId", "uint", DllCall("GetCurrentProcessId", "uint"), "uint*", sid)
    pipeName := "\\.\pipe\PTCGPB_OcrBroker_v1_s" . sid
    return pipeName
}

NativeEngine_EnsureOcrBroker(ocrDir, ByRef outPipeName := "") {
    pipeName := NativeEngine_OcrPipeName()
    if (DllCall("WaitNamedPipeA", "astr", pipeName, "uint", 50)) {
        outPipeName := pipeName
        return true
    }
    legacyPipe := "\\.\pipe\PTCGPB_OcrBroker_v1"
    if (DllCall("WaitNamedPipeA", "astr", legacyPipe, "uint", 20)) {
        outPipeName := legacyPipe
        return true
    }

    binDir := NativeEngine_BinDir()
    exe := binDir . "\OcrBroker.exe"
    if (!FileExist(exe))
        return false

    cleanOcrDir := RTrim(ocrDir, "\/")
    if (cleanOcrDir = "")
        cleanOcrDir := ocrDir
    else if (RegExMatch(cleanOcrDir, "^[A-Za-z]:$"))
        cleanOcrDir .= "\"

    hMtx := DllCall("CreateMutexA", "ptr", 0, "int", 0, "astr", "Local\PTCGPB_OcrBroker_Launch", "ptr")
    if (hMtx)
        DllCall("WaitForSingleObject", "ptr", hMtx, "uint", 3000)

    ok := DllCall("WaitNamedPipeA", "astr", pipeName, "uint", 50)
    if (ok) {
        outPipeName := pipeName
    } else if (DllCall("WaitNamedPipeA", "astr", legacyPipe, "uint", 20)) {
        ok := true
        outPipeName := legacyPipe
    }
    if (!ok) {
        Run, "%exe%" --ocr-dir "%cleanOcrDir%", %binDir%, Hide UseErrorLevel
        if (!ErrorLevel) {
            tStart := A_TickCount
            while (A_TickCount - tStart < 3000) {
                Sleep, 50
                if (DllCall("WaitNamedPipeA", "astr", pipeName, "uint", 50)) {
                    ok := true
                    outPipeName := pipeName
                    break
                }
                if (DllCall("WaitNamedPipeA", "astr", legacyPipe, "uint", 20)) {
                    ok := true
                    outPipeName := legacyPipe
                    break
                }
            }
        }
    }

    if (hMtx) {
        DllCall("ReleaseMutex", "ptr", hMtx)
        DllCall("CloseHandle", "ptr", hMtx)
    }
    return (ok ? true : false)
}

NativeEngine_OcrRunJson(ocrFile, ocrTag := "") {
    prof := NativeEngine_ProfScope(A_ThisFunc)
    if (!NativeEngine_Enabled() || ocrFile = "")
        return ""
    ocrDir := ""
    exe := RapidOcr_FindExe(ocrDir)
    if (exe = "" || ocrDir = "")
        return ""
    pipeName := ""
    if (!NativeEngine_EnsureOcrBroker(ocrDir, pipeName))
        return ""

    escPath := StrReplace(ocrFile, "\", "\\")
    escPath := StrReplace(escPath, """", "\""")
    prefix := (ocrTag != "") ? "@" . ocrTag . ":" : ""
    payload := prefix . "{""image_path"":""" . escPath . """}"

    if (pipeName = "")
        pipeName := NativeEngine_OcrPipeName()
    hPipe := -1
    Loop, 5 {
        hPipe := DllCall("CreateFileA", "astr", pipeName, "uint", 0xC0000000, "uint", 0, "ptr", 0, "uint", 3, "uint", 0, "ptr", 0, "ptr")
        if (hPipe != -1 && hPipe != 0)
            break
        err := A_LastError
        if (err = 231) ; ERROR_PIPE_BUSY
            DllCall("WaitNamedPipeA", "astr", pipeName, "uint", 500)
        else
            Sleep, 25
    }
    if (hPipe = -1 || hPipe = 0)
        return ""

    mode := 0x00000002 ; PIPE_READMODE_MESSAGE
    DllCall("SetNamedPipeHandleState", "ptr", hPipe, "uint*", mode, "ptr", 0, "ptr", 0)

    byteCount := StrPut(payload, "UTF-8") - 1
    VarSetCapacity(sendBuf, byteCount + 1, 0)
    StrPut(payload, &sendBuf, "UTF-8")
    written := 0
    if (!DllCall("WriteFile", "ptr", hPipe, "ptr", &sendBuf, "uint", byteCount, "uint*", written, "ptr", 0) || written != byteCount) {
        DllCall("CloseHandle", "ptr", hPipe)
        return ""
    }

    cap := 65536
    VarSetCapacity(respBuf, cap, 0)
    total := 0
    Loop {
        avail := cap - total
        if (avail < 4096) {
            newCap := cap * 2
            if (newCap > 1048576) {
                DllCall("CloseHandle", "ptr", hPipe)
                return ""
            }
            VarSetCapacity(tmpBuf, newCap, 0)
            if (total > 0)
                DllCall("RtlMoveMemory", "ptr", &tmpBuf, "ptr", &respBuf, "uptr", total)
            VarSetCapacity(respBuf, newCap, 0)
            if (total > 0)
                DllCall("RtlMoveMemory", "ptr", &respBuf, "ptr", &tmpBuf, "uptr", total)
            cap := newCap
            avail := cap - total
        }
        nRead := 0
        ok := DllCall("ReadFile", "ptr", hPipe, "ptr", &respBuf + total, "uint", avail, "uint*", nRead, "ptr", 0)
        total += nRead
        if (ok)
            break
        if (A_LastError != 234) { ; ERROR_MORE_DATA
            total := 0
            break
        }
    }
    DllCall("CloseHandle", "ptr", hPipe)

    if (total <= 0)
        return ""
    outJson := Trim(StrGet(&respBuf, total, "UTF-8"), " `t`r`n")
    if (InStr(outJson, "OcrBroker error") || InStr(outJson, """code"":-1")
        || (!InStr(outJson, """code"":100") && !InStr(outJson, """code"":101")))
        return ""
    return outJson
}

;===============================================================================
; Rework #1: NativeBridge.dll (zero-conhost pipe shell + MuMu IPC input)
;===============================================================================

NativeEngine_LoadBridgeDll() {
    static path := "", tried := false
    if (tried)
        return path
    tried := true

    dir := NativeEngine_BinDir()
    if (dir != "") {
        cand := dir . "\NativeBridge.dll"
        if (FileExist(cand) && DllCall("LoadLibrary", "Str", cand, "Ptr")) {
            path := cand
            return path
        }
    }

    SplitPath, A_LineFile, , lineDir
    cand := lineDir . "\NativeBridge.dll"
    if (FileExist(cand) && DllCall("LoadLibrary", "Str", cand, "Ptr"))
        path := cand
    return path
}

NativeEngine_BridgeReady() {
    return (NativeEngine_Enabled() && NativeEngine_LoadBridgeDll() != "")
}

NativeEngine_PsStart(cmdLine) {
    dll := NativeEngine_LoadBridgeDll()
    if (dll = "" || cmdLine = "")
        return -1
    return DllCall(dll . "\PS_Start", "WStr", cmdLine, "Cdecl Int")
}

NativeEngine_PsIsAlive(slot) {
    dll := NativeEngine_LoadBridgeDll()
    if (dll = "" || slot < 0)
        return 0
    return DllCall(dll . "\PS_IsAlive", "Int", slot, "Cdecl Int")
}

NativeEngine_PsGetPid(slot) {
    dll := NativeEngine_LoadBridgeDll()
    if (dll = "" || slot < 0)
        return 0
    return DllCall(dll . "\PS_GetPid", "Int", slot, "Cdecl UInt")
}

NativeEngine_PsClearRx(slot) {
    dll := NativeEngine_LoadBridgeDll()
    if (dll = "" || slot < 0)
        return
    DllCall(dll . "\PS_ClearRx", "Int", slot, "Cdecl")
}

NativeEngine_PsWriteLine(slot, line) {
    prof := NativeEngine_ProfScope(A_ThisFunc)
    dll := NativeEngine_LoadBridgeDll()
    if (dll = "" || slot < 0)
        return -1
    byteLen := StrPut(line, "UTF-8")
    VarSetCapacity(buf, byteLen, 0)
    StrPut(line, &buf, "UTF-8")
    return DllCall(dll . "\PS_WriteLine", "Int", slot, "Ptr", &buf, "Cdecl Int")
}

NativeEngine_PsReadUntilMarker(slot, marker, timeoutMs, ByRef outText, ByRef status) {
    prof := NativeEngine_ProfScope(A_ThisFunc)
    outText := ""
    status := ""
    dll := NativeEngine_LoadBridgeDll()
    if (dll = "" || slot < 0) {
        status := "dead"
        return false
    }

    mLen := StrPut(marker, "UTF-8")
    VarSetCapacity(mBuf, mLen, 0)
    StrPut(marker, &mBuf, "UTF-8")

    cap := 524288
    VarSetCapacity(outBuf, cap, 0)
    startTick := A_TickCount

    Loop {
        rc := DllCall(dll . "\PS_ReadUntilMarker", "Int", slot, "Ptr", &mBuf, "UInt", 250, "Ptr", &outBuf, "Int", cap, "Cdecl Int")
        if (rc >= 0) {
            if (rc > 0)
                outText := StrGet(&outBuf, rc, "UTF-8")
            status := "done"
            return true
        }
        if (rc = -4) {
            if (!NativeEngine_PsIsAlive(slot)) {
                status := "dead"
                return false
            }
            if (timeoutMs > 0 && (A_TickCount - startTick) >= timeoutMs) {
                NativeEngine_PsClearRx(slot)
                status := "timeout"
                return false
            }
            Sleep, 1
            continue
        }
        status := "dead"
        return false
    }
}

NativeEngine_PsReadObj(slot, marker, timeoutMs) {
    outText := ""
    status := ""
    ok := NativeEngine_PsReadUntilMarker(slot, marker, timeoutMs, outText, status)
    return {ok: ok, text: outText, status: status}
}

NativeEngine_PsRunOnce(cmdLine, timeoutMs := 10000) {
    dll := NativeEngine_LoadBridgeDll()
    if (dll = "" || cmdLine = "")
        return ""
    cap := 131072
    VarSetCapacity(outBuf, cap, 0)
    rc := DllCall(dll . "\PS_RunOnce", "WStr", cmdLine, "UInt", timeoutMs, "Ptr", &outBuf, "Int", cap, "Cdecl Int")
    if (rc > 0)
        return StrGet(&outBuf, rc, "UTF-8")
    return ""
}

NativeEngine_PsClose(slot) {
    dll := NativeEngine_LoadBridgeDll()
    if (dll = "" || slot < 0)
        return
    DllCall(dll . "\PS_Close", "Int", slot, "Cdecl")
}

NativeEngine_FindMumuIpcDll(mumuFolder) {
    if (mumuFolder = "")
        return ""
    for _, rel in ["\nx_main\sdk\external_renderer_ipc.dll", "\shell\sdk\external_renderer_ipc.dll"] {
        cand := mumuFolder . rel
        if (FileExist(cand))
            return cand
    }
    Loop, Files, % mumuFolder . "\nx_device\*", D
    {
        cand := A_LoopFileFullPath . "\shell\sdk\external_renderer_ipc.dll"
        if (FileExist(cand))
            return cand
    }
    return ""
}

NativeEngine_IpcState() {
    static st := {handle: 0, vmIndex: "", dllLoaded: false, noDll: false, cooldownUntil: 0, loggedConnect: false}
    return st
}

NativeEngine_ResetIpc(cooldownMs := 0) {
    st := NativeEngine_IpcState()
    dll := NativeEngine_LoadBridgeDll()
    if (st.handle > 0 && dll != "")
        DllCall(dll . "\NI_Disconnect", "Int", st.handle, "Cdecl")
    st.handle := 0
    st.vmIndex := ""
    st.cooldownUntil := (cooldownMs > 0) ? (DllCall("GetTickCount64", "Int64") + cooldownMs) : 0
}

NativeEngine_EnsureIpc() {
    global session
    if (!NativeEngine_BridgeReady())
        return 0

    st := NativeEngine_IpcState()
    if (st.noDll)
        return 0

    vmIndex := IsObject(session) ? session.get("mumuVmIndex") : ""
    if (vmIndex = "" && IsObject(session) && IsFunc("MuMuGetInstanceIndex")) {
        sName := session.get("scriptName")
        if (sName != "") {
            vmIndex := Func("MuMuGetInstanceIndex").Call(sName)
            if (vmIndex != "")
                session.set("mumuVmIndex", vmIndex)
        }
    }
    if (vmIndex = "")
        return 0

    if (st.handle > 0 && st.vmIndex = "" . vmIndex)
        return st.handle

    if (st.handle > 0)
        NativeEngine_ResetIpc()

    if (st.cooldownUntil > 0 && DllCall("GetTickCount64", "Int64") < st.cooldownUntil)
        return 0

    mumuFolder := IsObject(session) ? session.get("mumuFolder") : ""
    if (mumuFolder = "" && IsFunc("getMuMuFolder")) {
        mumuFolder := Func("getMuMuFolder").Call()
        if (mumuFolder != "" && IsObject(session))
            session.set("mumuFolder", mumuFolder)
    }
    if (mumuFolder = "") {
        st.cooldownUntil := DllCall("GetTickCount64", "Int64") + 5000
        return 0
    }

    dll := NativeEngine_LoadBridgeDll()
    if (!st.dllLoaded) {
        ipcDll := NativeEngine_FindMumuIpcDll(mumuFolder)
        if (ipcDll = "") {
            st.noDll := true
            return 0
        }
        loadRc := DllCall(dll . "\NI_LoadDll", "WStr", ipcDll, "Cdecl Int")
        if (loadRc < 0) {
            st.noDll := true
            return 0
        }
        st.dllLoaded := true
    }

    handle := DllCall(dll . "\NI_Connect", "WStr", mumuFolder, "Int", vmIndex + 0, "Cdecl Int")
    if (handle <= 0) {
        st.cooldownUntil := DllCall("GetTickCount64", "Int64") + 5000
        return 0
    }

    w := 0, h := 0
    probeRc := DllCall(dll . "\NI_ProbeDisplaySize", "Int", handle, "Int", 0, "Int*", w, "Int*", h, "Cdecl Int")
    if (probeRc != 0 || w <= 0 || h <= 0) {
        DllCall(dll . "\NI_Disconnect", "Int", handle, "Cdecl")
        st.cooldownUntil := DllCall("GetTickCount64", "Int64") + 5000
        return 0
    }

    st.handle := handle
    st.vmIndex := "" . vmIndex
    st.cooldownUntil := 0
    if (!st.loggedConnect && IsFunc("LogInfo")) {
        st.loggedConnect := true
        Func("LogInfo").Call("[" . A_ScriptName . "] NativeBridge MuMu IPC connected (vmIndex=" . st.vmIndex . ", " . w . "x" . h . ")", "ADB.txt")
    }
    return handle
}

NativeEngine_IpcTap(x, y, holdMs := 15) {
    prof := NativeEngine_ProfScope(A_ThisFunc)
    h := NativeEngine_EnsureIpc()
    if (h <= 0)
        return false
    dll := NativeEngine_LoadBridgeDll()
    rc := DllCall(dll . "\NI_Tap", "Int", h, "Int", 0, "Int", x, "Int", y, "Int", holdMs, "Cdecl Int")
    if (rc != 0) {
        NativeEngine_ResetIpc(5000)
        return false
    }
    return true
}

NativeEngine_IpcSwipe(x1, y1, x2, y2, durMs := 300) {
    prof := NativeEngine_ProfScope(A_ThisFunc)
    h := NativeEngine_EnsureIpc()
    if (h <= 0)
        return false
    dll := NativeEngine_LoadBridgeDll()
    rc := DllCall(dll . "\NI_Swipe", "Int", h, "Int", 0, "Int", x1, "Int", y1, "Int", x2, "Int", y2, "Int", durMs, "Cdecl Int")
    if (rc != 0) {
        NativeEngine_ResetIpc(5000)
        return false
    }
    return true
}

NativeEngine_IpcText(utf8Text) {
    prof := NativeEngine_ProfScope(A_ThisFunc)
    h := NativeEngine_EnsureIpc()
    if (h <= 0)
        return false
    dll := NativeEngine_LoadBridgeDll()
    byteLen := StrPut(utf8Text, "UTF-8")
    VarSetCapacity(buf, byteLen, 0)
    StrPut(utf8Text, &buf, "UTF-8")
    rc := DllCall(dll . "\NI_Text", "Int", h, "Ptr", &buf, "Cdecl Int")
    if (rc != 0) {
        NativeEngine_ResetIpc(5000)
        return false
    }
    return true
}

NativeEngine_IpcKeyAndroid(androidKeyCode, holdMs := 15) {
    static keyMap := {4: 158, 3: 172, 67: 14, 111: 1, 123: 107, 66: 28}
    prof := NativeEngine_ProfScope(A_ThisFunc)
    trimmed := Trim(androidKeyCode)
    if (!RegExMatch(trimmed, "^\d+$"))
        return false
    code := trimmed + 0
    if (!keyMap.HasKey(code))
        return false

    h := NativeEngine_EnsureIpc()
    if (h <= 0)
        return false
    dll := NativeEngine_LoadBridgeDll()
    rc := DllCall(dll . "\NI_Key", "Int", h, "Int", 0, "Int", keyMap[code], "Int", holdMs, "Cdecl Int")
    if (rc != 0) {
        NativeEngine_ResetIpc(5000)
        return false
    }
    return true
}

NativeEngine_IpcCapturePng(outputFile) {
    prof := NativeEngine_ProfScope(A_ThisFunc)
    if (outputFile = "")
        return false
    h := NativeEngine_EnsureIpc()
    if (h <= 0)
        return false
    dll := NativeEngine_LoadBridgeDll()
    rc := DllCall(dll . "\NI_CapturePng", "Int", h, "Int", 0, "WStr", outputFile, "Cdecl Int")
    if (rc != 0) {
        if (rc = -2 || rc = -3)
            NativeEngine_ResetIpc(5000)
        return false
    }
    return true
}

NativeEngine_ShutdownBridge() {
    NativeEngine_ResetIpc()
}
