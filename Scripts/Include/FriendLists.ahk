;===============================================================================
; FriendLists.ahk - Unified Config\FriendLists.ini & Config\custom_usernames.txt
; manager + idempotent legacy .txt migration + paste-friendly GUI helpers.
;
; Pure functions only (zero auto-execute statements / labels) so this file is
; safe to #Include anywhere (PTCGPB.ahk, BotCommon.ahk, standalone tools).
;===============================================================================

FriendLists_BaseDir() {
    if (IsFunc("getScriptBaseFolder"))
        return Func("getScriptBaseFolder").Call()
    SplitPath, A_LineFile,, incDir
    SplitPath, incDir,, scriptsDir
    SplitPath, scriptsDir,, rootDir
    return rootDir
}

FriendLists_ConfigDir() {
    dir := FriendLists_BaseDir() . "\Config"
    if (!FileExist(dir))
        FileCreateDir, %dir%
    return dir
}

FriendLists_StateDir() {
    dir := FriendLists_ConfigDir() . "\State"
    if (!FileExist(dir))
        FileCreateDir, %dir%
    return dir
}

FriendLists_RuntimeDir() {
    dir := FriendLists_BaseDir() . "\Runtime"
    if (!FileExist(dir))
        FileCreateDir, %dir%
    return dir
}

FriendLists_Path() {
    return FriendLists_ConfigDir() . "\FriendLists.ini"
}

FriendLists_CustomUsernamesPath() {
    return FriendLists_ConfigDir() . "\custom_usernames.txt"
}

FriendLists_GPTestedPath(scriptName) {
    return FriendLists_StateDir() . "\FriendsGPTested_" . scriptName . ".txt"
}

FriendLists_AcquireLock(timeoutMs := 5000) {
    hMutex := DllCall("CreateMutex", "Ptr", 0, "Int", false, "Str", "Local\PTCGPB_FriendListsLock", "Ptr")
    if (!hMutex)
        return 0
    waitRes := DllCall("WaitForSingleObject", "Ptr", hMutex, "UInt", timeoutMs, "UInt")
    ; 0 = WAIT_OBJECT_0, 0x80 = WAIT_ABANDONED
    if (waitRes = 0 || waitRes = 0x80)
        return hMutex
    DllCall("CloseHandle", "Ptr", hMutex)
    return 0
}

FriendLists_ReleaseLock(hMutex) {
    if (!hMutex)
        return
    DllCall("ReleaseMutex", "Ptr", hMutex)
    DllCall("CloseHandle", "Ptr", hMutex)
}

FriendLists_LoadIniMap(iniPath) {
    map := {order: [], sections: {}}
    if (!FileExist(iniPath))
        return map
    FileRead, raw, *P65001 %iniPath%
    if (ErrorLevel) {
        map["_readFailed"] := true
        return map
    }
    if (SubStr(raw, 1, 1) = Chr(0xFEFF))
        raw := SubStr(raw, 2)

    curSec := ""
    Loop, Parse, raw, `n, `r
    {
        line := A_LoopField
        trimmed := Trim(line)
        if (trimmed = "" || SubStr(trimmed, 1, 1) = ";" || SubStr(trimmed, 1, 1) = "#")
            continue
        if (SubStr(trimmed, 1, 1) = "[" && SubStr(trimmed, 0) = "]") {
            curSec := Trim(SubStr(trimmed, 2, StrLen(trimmed) - 2))
            if (curSec != "" && !map.sections.HasKey(curSec)) {
                map.order.Push(curSec)
                map.sections[curSec] := {order: [], vals: {}}
            }
            continue
        }
        if (curSec = "")
            continue
        eqPos := InStr(line, "=")
        if (eqPos > 0) {
            k := Trim(SubStr(line, 1, eqPos - 1))
            v := Trim(SubStr(line, eqPos + 1))
        } else {
            k := trimmed
            v := ""
        }
        if (k = "")
            continue
        secObj := map.sections[curSec]
        if (!secObj.vals.HasKey(k))
            secObj.order.Push(k)
        secObj.vals[k] := v
    }
    return map
}

FriendLists_SaveIniMapAtomic(iniPath, map) {
    SplitPath, iniPath,, dir
    if (dir != "" && !FileExist(dir))
        FileCreateDir, %dir%

    content := ""
    for _, secName in map.order {
        if (!map.sections.HasKey(secName))
            continue
        secObj := map.sections[secName]
        content .= (content = "" ? "" : "`r`n") . "[" . secName . "]`r`n"
        for _, k in secObj.order {
            if (!secObj.vals.HasKey(k))
                continue
            v := StrReplace(StrReplace(secObj.vals[k], "`r", " "), "`n", " ")
            content .= k . "=" . v . "`r`n"
        }
    }

    tmpPath := iniPath . ".tmp." . DllCall("GetCurrentProcessId", "UInt") . "." . A_TickCount
    f := FileOpen(tmpPath, "w", "UTF-8-RAW")
    if (!IsObject(f))
        return false
    f.Write(content)
    DllCall("FlushFileBuffers", "Ptr", f.__Handle)
    f.Close()

    Loop, 10 {
        FileMove, %tmpPath%, %iniPath%, 1
        if (!ErrorLevel)
            return true
        Sleep, % (20 * A_Index)
    }
    try FileDelete, %tmpPath%
    return false
}

FriendLists_SetIniKey(map, section, key, value) {
    if (!map.sections.HasKey(section)) {
        map.order.Push(section)
        map.sections[section] := {order: [], vals: {}}
    }
    secObj := map.sections[section]
    if (!secObj.vals.HasKey(key))
        secObj.order.Push(key)
    secObj.vals[key] := value
}

FriendLists_GetIniKey(map, section, key, defaultVal := "") {
    if (map.sections.HasKey(section) && map.sections[section].vals.HasKey(key))
        return map.sections[section].vals[key]
    return defaultVal
}

FriendLists_ReadUsernamesArray() {
    base := FriendLists_BaseDir()
    customPath := FriendLists_CustomUsernamesPath()
    if (FileExist(customPath)) {
        FileRead, raw, *P65001 %customPath%
        names := FriendLists_ParsePlainLines(raw)
        if (names.Length() > 0)
            return names
    }
    legacyCustom := base . "\usernames.txt"
    if (FileExist(legacyCustom)) {
        FileRead, raw, *P65001 %legacyCustom%
        names := FriendLists_ParsePlainLines(raw)
        if (names.Length() > 0)
            return names
    }
    dataDefault := base . "\Data\usernames_default.txt"
    if (FileExist(dataDefault)) {
        FileRead, raw, *P65001 %dataDefault%
        names := FriendLists_ParsePlainLines(raw)
        if (names.Length() > 0)
            return names
    }
    rootDefault := base . "\usernames_default.txt"
    if (FileExist(rootDefault)) {
        FileRead, raw, *P65001 %rootDefault%
        names := FriendLists_ParsePlainLines(raw)
        if (names.Length() > 0)
            return names
    }
    return []
}

FriendLists_ParsePlainLines(raw) {
    if (SubStr(raw, 1, 1) = Chr(0xFEFF))
        raw := SubStr(raw, 2)
    out := []
    Loop, Parse, raw, `n, `r
    {
        line := Trim(A_LoopField)
        if (line = "" || SubStr(line, 1, 1) = "#" || SubStr(line, 1, 1) = ";")
            continue
        clean := RegExReplace(line, "[^a-zA-Z0-9_]")
        if (clean != "")
            out.Push(clean)
    }
    return out
}

FriendLists_ParseText(rawText, ByRef validEntries, ByRef invalidLines) {
    validEntries := []
    invalidLines := []
    seen := {}
    if (SubStr(rawText, 1, 1) = Chr(0xFEFF))
        rawText := SubStr(rawText, 2)

    lineNum := 0
    Loop, Parse, rawText, `n, `r
    {
        lineNum++
        raw := Trim(A_LoopField)
        if (raw = "" || SubStr(raw, 1, 1) = "#" || SubStr(raw, 1, 1) = ";")
            continue

        idPart := raw
        label := ""
        pipePos := InStr(raw, "|")
        semiPos := InStr(raw, ";")
        hashPos := InStr(raw, "#")

        sepPos := 0
        if (pipePos > 0 && (sepPos = 0 || pipePos < sepPos))
            sepPos := pipePos
        if (semiPos > 0 && (sepPos = 0 || semiPos < sepPos))
            sepPos := semiPos
        if (hashPos > 0 && (sepPos = 0 || hashPos < sepPos))
            sepPos := hashPos

        if (sepPos > 0) {
            idPart := Trim(SubStr(raw, 1, sepPos - 1))
            label := Trim(SubStr(raw, sepPos + 1))
        }

        digits := RegExReplace(idPart, "[\s\-]", "")
        if (!RegExMatch(digits, "^\d{16}$")) {
            invalidLines.Push({line: lineNum, text: raw})
            continue
        }
        if (seen.HasKey("_" . digits)) {
            ; If duplicate carries a label and earlier entry didn't, upgrade label.
            idx := seen["_" . digits]
            if (validEntries[idx].label = "" && label != "")
                validEntries[idx].label := label
            continue
        }
        seen["_" . digits] := validEntries.Length() + 1
        validEntries.Push({code: digits, label: label})
    }
    return (invalidLines.Length() = 0)
}

FriendLists_EntriesToText(entries) {
    out := ""
    for _, e in entries {
        line := e.code
        if (e.label != "")
            line .= (InStr(e.label, "|") ? " | " : " `; ") . e.label
        out .= (out = "" ? "" : "`r`n") . line
    }
    return out
}

FriendLists_BackupLegacyFile(srcPath) {
    if (!FileExist(srcPath))
        return
    bakDir := FriendLists_ConfigDir() . "\LegacyBackup"
    if (!FileExist(bakDir))
        FileCreateDir, %bakDir%
    SplitPath, srcPath, fname
    dstPath := bakDir . "\" . fname
    if (!FileExist(dstPath)) {
        try FileMove, %srcPath%, %dstPath%, 1
        if (FileExist(srcPath) && !FileExist(dstPath)) {
            try FileCopy, %srcPath%, %dstPath%, 0
        }
    } else {
        try FileDelete, %srcPath%
    }
}

FriendLists_MigrateLegacyIfNeeded() {
    global botConfig
    static checked := false
    if (checked)
        return

    iniPath := FriendLists_Path()
    hLock := FriendLists_AcquireLock(5000)
    if (!hLock)
        return

    try {
        map := FriendLists_LoadIniMap(iniPath)
        if ((FriendLists_GetIniKey(map, "Meta", "Migrated", "0") + 0) = 1) {
            checked := true
            return
        }

        base := FriendLists_BaseDir()
        dirtyIni := false
        deferredForConfig := false

        ; 1) showcase_ids.txt -> [ShowcaseIds]
        legacyShowcase := base . "\showcase_ids.txt"
        if (FileExist(legacyShowcase)) {
            FileRead, raw, *P65001 %legacyShowcase%
            FriendLists_ParseText(raw, entries, bad)
            if (entries.Length() > 0) {
                FriendLists_ReplaceSectionInMap(map, "ShowcaseIds", entries)
                dirtyIni := true
            }
            FriendLists_BackupLegacyFile(legacyShowcase)
        }

        ; 2) manual_vip_ids.txt -> [ManualVips]
        legacyManualVip := base . "\manual_vip_ids.txt"
        if (FileExist(legacyManualVip)) {
            FileRead, raw, *P65001 %legacyManualVip%
            FriendLists_ParseText(raw, entries, bad)
            if (entries.Length() > 0) {
                FriendLists_ReplaceSectionInMap(map, "ManualVips", entries)
                dirtyIni := true
            }
            FriendLists_BackupLegacyFile(legacyManualVip)
        }

        ; 3) ids.txt -> [SoloFriends] ONLY when in solo mode (never import stale group cache!)
        legacyIds := base . "\ids.txt"
        if (FileExist(legacyIds)) {
            if (!IsObject(botConfig)) {
                deferredForConfig := true
            } else {
                isSoloList := (botConfig.get("useSoloIdsFile") + 0) && !(botConfig.get("groupRerollEnabled") + 0)
                if (isSoloList) {
                    FileRead, raw, *P65001 %legacyIds%
                    FriendLists_ParseText(raw, entries, bad)
                    if (entries.Length() > 0) {
                        FriendLists_ReplaceSectionInMap(map, "SoloFriends", entries)
                        dirtyIni := true
                    }
                    FriendLists_BackupLegacyFile(legacyIds)
                }
            }
        }

        ; 4) discord.txt -> Settings.ini [General] extraPingUserIds
        legacyDiscord := base . "\discord.txt"
        if (FileExist(legacyDiscord)) {
            if (!IsObject(botConfig)) {
                deferredForConfig := true
            } else {
                if (Trim(botConfig.get("extraPingUserIds")) = "") {
                    FileRead, raw, *P65001 %legacyDiscord%
                    ids := FriendLists_ParseExtraPingIds(raw)
                    if (ids.Length() > 0) {
                        csv := ""
                        for i, id in ids
                            csv .= (i > 1 ? ", " : "") . id
                        botConfig.set("extraPingUserIds", csv, "General")
                        settingsIni := base . "\Settings.ini"
                        IniWrite, %csv%, %settingsIni%, General, extraPingUserIds
                    }
                }
                FriendLists_BackupLegacyFile(legacyDiscord)
            }
        }

        ; 5) usernames.txt -> Config\custom_usernames.txt
        legacyUsers := base . "\usernames.txt"
        newUsers := FriendLists_CustomUsernamesPath()
        if (FileExist(legacyUsers)) {
            if (!FileExist(newUsers)) {
                try FileCopy, %legacyUsers%, %newUsers%, 0
            }
            if (FileExist(newUsers))
                FriendLists_BackupLegacyFile(legacyUsers)
        }

        ; 6) FriendsGPTested_*.txt -> Config\State\FriendsGPTested_*.txt
        stateDir := FriendLists_StateDir()
        Loop, Files, %base%\FriendsGPTested_*.txt, F
        {
            dst := stateDir . "\" . A_LoopFileName
            if (!FileExist(dst)) {
                try FileCopy, %A_LoopFileFullPath%, %dst%, 0
            }
            if (FileExist(dst))
                FriendLists_BackupLegacyFile(A_LoopFileFullPath)
        }

        ; 7) Clean stale root runtime files moved to Runtime\
        staleHb := base . "\HeartBeat.ini"
        if (FileExist(staleHb))
            try FileDelete, %staleHb%
        staleVip := base . "\vip_ids.txt"
        if (FileExist(staleVip))
            try FileDelete, %staleVip%

        if (!deferredForConfig) {
            FriendLists_SetIniKey(map, "Meta", "Migrated", "1")
            dirtyIni := true
            checked := true
        }
        if (dirtyIni)
            FriendLists_SaveIniMapAtomic(iniPath, map)
    } finally {
        FriendLists_ReleaseLock(hLock)
    }
}

FriendLists_ReplaceSectionInMap(map, section, entries) {
    secObj := {order: [], vals: {}}
    for _, e in entries {
        code := RegExReplace(e.code, "\D", "")
        if (!RegExMatch(code, "^\d{16}$"))
            continue
        label := StrReplace(StrReplace(Trim(e.label), "`r", " "), "`n", " ")
        if (!secObj.vals.HasKey(code))
            secObj.order.Push(code)
        secObj.vals[code] := label
    }
    if (!map.sections.HasKey(section))
        map.order.Push(section)
    map.sections[section] := secObj
}

FriendLists_ReadSectionEntries(section) {
    FriendLists_MigrateLegacyIfNeeded()
    iniPath := FriendLists_Path()
    entries := []
    if (!FileExist(iniPath))
        return entries

    hLock := FriendLists_AcquireLock(5000)
    if (!hLock)
        return entries
    try {
        map := FriendLists_LoadIniMap(iniPath)
        if (!map.sections.HasKey(section))
            return entries
        secObj := map.sections[section]
        for _, rawCode in secObj.order {
            code := RegExReplace(rawCode, "\D", "")
            if (!RegExMatch(code, "^\d{16}$"))
                continue
            entries.Push({code: code, label: secObj.vals[rawCode]})
        }
    } finally {
        FriendLists_ReleaseLock(hLock)
    }
    return entries
}

FriendLists_ReadCodes(section) {
    entries := FriendLists_ReadSectionEntries(section)
    codes := []
    for _, e in entries
        codes.Push(e.code)
    return codes
}

FriendLists_ReadAsFriendAccounts(section) {
    entries := FriendLists_ReadSectionEntries(section)
    out := []
    for _, e in entries {
        name := e.label
        if (InStr(name, "|")) {
            parts := StrSplit(name, "|")
            name := Trim(parts[1])
        }
        out.Push({Code: e.code, Name: name})
    }
    return out
}

FriendLists_WriteSection(section, entries, skipMigrate := false) {
    if (!skipMigrate)
        FriendLists_MigrateLegacyIfNeeded()
    iniPath := FriendLists_Path()
    hLock := FriendLists_AcquireLock(5000)
    if (!hLock)
        return false
    try {
        map := FriendLists_LoadIniMap(iniPath)
        if (map.HasKey("_readFailed") && map["_readFailed"]) {
            if (IsFunc("LogWarn"))
                Func("LogWarn").Call("FriendLists_WriteSection: failed to read " . iniPath . ", refusing overwrite")
            return false
        }
        FriendLists_ReplaceSectionInMap(map, section, entries)
        if (!skipMigrate)
            FriendLists_SetIniKey(map, "Meta", "Migrated", "1")
        return FriendLists_SaveIniMapAtomic(iniPath, map)
    } finally {
        FriendLists_ReleaseLock(hLock)
    }
}

FriendLists_AppendManualVip(code, label := "") {
    FriendLists_MigrateLegacyIfNeeded()
    clean := RegExReplace(code, "\D", "")
    if (!RegExMatch(clean, "^\d{16}$"))
        return false
    iniPath := FriendLists_Path()
    hLock := FriendLists_AcquireLock(5000)
    if (!hLock)
        return false
    try {
        map := FriendLists_LoadIniMap(iniPath)
        if (map.HasKey("_readFailed") && map["_readFailed"]) {
            if (IsFunc("LogWarn"))
                Func("LogWarn").Call("FriendLists_AppendManualVip: failed to read " . iniPath . ", refusing overwrite")
            return false
        }
        if (map.sections.HasKey("ManualVips") && map.sections["ManualVips"].vals.HasKey(clean)) {
            existing := map.sections["ManualVips"].vals[clean]
            if (existing != "" || label = "")
                return false
        }
        label := StrReplace(StrReplace(Trim(label), "`r", " "), "`n", " ")
        FriendLists_SetIniKey(map, "ManualVips", clean, label)
        return FriendLists_SaveIniMapAtomic(iniPath, map)
    } finally {
        FriendLists_ReleaseLock(hLock)
    }
}

FriendLists_ParseExtraPingIds(raw) {
    out := []
    seen := {}
    Loop, Parse, raw, % "`n`r,; `t"
    {
        id := RegExReplace(Trim(A_LoopField), "\D", "")
        if (id != "" && !seen.HasKey("_" . id)) {
            seen["_" . id] := true
            out.Push(id)
        }
    }
    return out
}

FriendLists_UpdateValidationText(guiName, editVar, statusVar) {
    GuiControlGet, rawText, %guiName%:, %editVar%
    FriendLists_ParseText(rawText, valid, invalid)
    if (invalid.Length() = 0) {
        Gui, %guiName%:Font, s8 Norm c6CC644, Segoe UI
        GuiControl, %guiName%:Font, %statusVar%
        GuiControl, %guiName%:, %statusVar%, % valid.Length() . (valid.Length() = 1 ? " ID" : " IDs")
    } else {
        first := invalid[1]
        Gui, %guiName%:Font, s8 Norm cF5B942, Segoe UI
        GuiControl, %guiName%:Font, %statusVar%
        GuiControl, %guiName%:, %statusVar%, % valid.Length() . " valid  |  " . invalid.Length() . " invalid (line " . first.line . ")"
    }
    Gui, %guiName%:Font, s9 Norm cWhite, Segoe UI
}
