;===============================================================================
; HistoryImport.ahk - Game pull history export and My Collection import
;===============================================================================

CollectionProfilesDir() {
    return getScriptBaseFolder() . "\Accounts\Cards\collections"
}

Collection_MakeFileKey(displayName) {
    key := Trim(displayName)
    if (key = "")
        return ""
    key := RegExReplace(key, "[\\/:*?""<>|]", "_")
    key := RegExReplace(key, "\s+", " ")
    return key
}

Collection_ReadProfileSnapshot(jsonPath) {
    snap := { exists: false, displayName: "", deviceAccount: "", cardSet: {}, cardCount: 0, pendingShareSet: {}, pendingShareCount: 0 }
    if (jsonPath = "" || !FileExist(jsonPath))
        return snap

    FileRead, jsonText, *P65001 %jsonPath%
    snap.exists := true
    if (RegExMatch(jsonText, "i)""displayName""\s*:\s*""([^""]+)""", matchName))
        snap.displayName := matchName1
    if (RegExMatch(jsonText, "i)""deviceAccount""\s*:\s*""([^""]+)""", matchDev))
        snap.deviceAccount := Trim(matchDev1)

    regCount := 0
    if (RegExMatch(jsonText, "i)""registryCardCount""\s*:\s*(\d+)", matchCnt))
        regCount := matchCnt1 + 0

    if (RegExMatch(jsonText, "s)""registeredCards""\s*:\s*\[([^\]]*)\]", matchArr)) {
        pos := 1
        while (p := RegExMatch(matchArr1, """([^""]+)""", mCard, pos)) {
            cid := Trim(mCard1)
            if (cid != "")
                snap.cardSet[cid] := true
            pos := p + StrLen(mCard)
        }
    }
    snap.cardCount := snap.cardSet.Count()
    if (snap.cardCount = 0 && regCount > 0)
        snap.cardCount := regCount

    if (RegExMatch(jsonText, "s)""pendingShareCards""\s*:\s*\[([^\]]*)\]", matchPending)) {
        pos := 1
        while (p := RegExMatch(matchPending1, """([^""]+)""", mPend, pos)) {
            pid := Trim(mPend1)
            if (pid != "")
                snap.pendingShareSet[pid] := true
            pos := p + StrLen(mPend)
        }
    }
    snap.pendingShareCount := snap.pendingShareSet.Count()
    return snap
}

Collection_BuildImportDiffSummary(beforeSnap, afterSnap, isNew := false) {
    if (!IsObject(afterSnap))
        return ""
    if (isNew || !IsObject(beforeSnap) || !beforeSnap.exists)
        return afterSnap.cardCount . " cards"

    newCards := 0
    for cid, _ in afterSnap.cardSet {
        if (!beforeSnap.cardSet.HasKey(cid))
            newCards++
    }
    confirmedShares := 0
    for pid, _ in beforeSnap.pendingShareSet {
        if (!afterSnap.pendingShareSet.HasKey(pid) && afterSnap.cardSet.HasKey(pid))
            confirmedShares++
    }

    parts := []
    if (newCards > 0)
        parts.Push("+" . newCards . " new card" . (newCards = 1 ? "" : "s"))
    if (confirmedShares > 0)
        parts.Push(confirmedShares . " shared confirmed")

    if (parts.Length() = 0)
        return "up to date (" . afterSnap.cardCount . " total)"

    joined := ""
    for i, part in parts
        joined .= (i > 1 ? ", " : "") . part
    return joined . " (" . afterSnap.cardCount . " total)"
}

Collection_ListProfiles() {
    profiles := []
    dir := CollectionProfilesDir()
    if (!FileExist(dir))
        return profiles

    Loop, Files, % dir . "\*.json", F
    {
        fileKey := RegExReplace(A_LoopFileName, "\.json$", "")
        displayName := fileKey
        deviceAccount := ""
        FileRead, jsonText, % "*P65001 " . A_LoopFileFullPath
        if (RegExMatch(jsonText, "i)""displayName""\s*:\s*""([^""]+)""", match))
            displayName := match1
        if (RegExMatch(jsonText, "i)""deviceAccount""\s*:\s*""([^""]+)""", matchDev))
            deviceAccount := Trim(matchDev1)
        profiles.Push({ key: fileKey, displayName: displayName, deviceAccount: deviceAccount, path: A_LoopFileFullPath })
    }
    return profiles
}

Collection_DefaultDisplayName(instanceName, deviceAccount) {
    if (instanceName != "")
        return instanceName
    if (deviceAccount != "")
        return deviceAccount
    return "My Collection"
}

Collection_PromptNewName(defaultName) {
    InputBox, newName, Sync My Collection, Name for the new collection file:`n(saved in Accounts\Cards\collections), , 440, 160,,, %defaultName%
    if ErrorLevel
        return { ok: false }
    displayName := Trim(newName)
    key := Collection_MakeFileKey(displayName)
    if (displayName = "" || key = "") {
        MsgBox, 48, Sync My Collection, Enter a valid collection name.
        return { ok: false }
    }
    targetPath := CollectionProfilesDir() . "\" . key . ".json"
    if FileExist(targetPath) {
        MsgBox, 48, Sync My Collection, A collection file with this name already exists.`nPick another name or update the existing collection.
        return { ok: false }
    }
    return { ok: true, mode: "new", displayName: displayName, key: key }
}

Collection_PromptPickExisting(profiles, deviceAccount := "") {
    global collectionImportChoice, CollectionImportExisting

    profileList := ""
    Loop, % profiles.Length() {
        profileList .= (A_Index > 1 ? "|" : "") . profiles[A_Index].displayName
    }

    choiceIndex := 1
    Loop, % profiles.Length() {
        if (deviceAccount != "" && (profiles[A_Index].deviceAccount = deviceAccount || profiles[A_Index].key = deviceAccount))
            choiceIndex := A_Index
    }

    collectionImportChoice := ""
    Gui, CollectionPick:New, +AlwaysOnTop +ToolWindow
    Gui, CollectionPick:Color, 0B0C0E, 15171B
    Gui, CollectionPick:Font, s9 Norm cWhite, Segoe UI
    Gui, CollectionPick:Margin, 16, 14
    Gui, CollectionPick:Add, Text, w360 cD8DEE9, Select the collection to update:
    Gui, CollectionPick:Add, DropDownList, w360 AltSubmit vCollectionImportExisting Choose%choiceIndex% Background15171B cWhite, %profileList%
    Gui, CollectionPick:Font, s9 Bold cWhite, Segoe UI
    Gui, CollectionPick:Add, Button, w90 h28 Default gCollectionPickOk BackgroundTrans, OK
    Gui, CollectionPick:Font, s9 Norm cWhite, Segoe UI
    Gui, CollectionPick:Add, Button, x+10 w90 h28 gCollectionPickCancel BackgroundTrans, Cancel
    if (IsFunc("Ui_ApplyDarkTheme"))
        Ui_ApplyDarkTheme("CollectionPick")
    Gui, CollectionPick:Show, AutoSize Center, Select collection
    WinWaitClose, Select collection
    return collectionImportChoice
}

Collection_PromptImportMode(profiles, deviceAccount, defaultName) {
    global collectionModeChoice
    collectionModeChoice := ""
    Gui, CollectionMode:New, +AlwaysOnTop +ToolWindow
    Gui, CollectionMode:Color, 0B0C0E, 15171B
    Gui, CollectionMode:Font, s9 Norm cWhite, Segoe UI
    Gui, CollectionMode:Margin, 12, 12
    Gui, CollectionMode:Add, Button, w148 h30 gCollectionModeExisting BackgroundTrans, Update existing
    Gui, CollectionMode:Add, Button, x+10 w148 h30 gCollectionModeNew BackgroundTrans, Create new
    if (IsFunc("Ui_ApplyDarkTheme"))
        Ui_ApplyDarkTheme("CollectionMode")
    Gui, CollectionMode:Show, AutoSize Center, Sync My Collection
    WinWaitClose, Sync My Collection
    if (collectionModeChoice = "existing")
        return Collection_PromptPickExisting(profiles, deviceAccount)
    if (collectionModeChoice = "new")
        return Collection_PromptNewName(defaultName)
    return { ok: false }
}

Collection_PromptImportTarget(instanceName, deviceAccount) {
    profiles := Collection_ListProfiles()
    defaultName := Collection_DefaultDisplayName(instanceName, deviceAccount)

    if (profiles.Length() = 0)
        return Collection_PromptNewName(defaultName)

    if (deviceAccount != "" && !GetKeyState("Shift", "P")) {
        matches := []
        Loop, % profiles.Length() {
            if (profiles[A_Index].deviceAccount != "" && profiles[A_Index].deviceAccount = deviceAccount)
                matches.Push(profiles[A_Index])
        }
        if (matches.Length() = 1)
            return { ok: true, mode: "existing", key: matches[1].key, displayName: matches[1].displayName, path: matches[1].path, autoMatched: true }
    }

    return Collection_PromptImportMode(profiles, deviceAccount, defaultName)
}

; Labels below are gosub targets only (include must be after Main auto-exec Return).
CollectionModeExisting:
    global collectionModeChoice
    collectionModeChoice := "existing"
    Gui, CollectionMode:Destroy
return

CollectionModeNew:
    global collectionModeChoice
    collectionModeChoice := "new"
    Gui, CollectionMode:Destroy
return

CollectionPickOk:
    global collectionImportChoice, CollectionImportExisting
    Gui, CollectionPick:Submit
    selectedIdx := CollectionImportExisting + 0
    profiles := Collection_ListProfiles()
    if (selectedIdx < 1 || selectedIdx > profiles.Length()) {
        MsgBox, 48, Sync My Collection, Could not resolve the selected collection.
        return
    }
    collectionImportChoice := { ok: true, mode: "existing", key: profiles[selectedIdx].key, displayName: profiles[selectedIdx].displayName }
    Gui, CollectionPick:Destroy
return

CollectionPickCancel:
    global collectionImportChoice
    collectionImportChoice := { ok: false }
    Gui, CollectionPick:Destroy
return

CollectionImportToastClose:
    SetTimer, CollectionImportToastClose, Off
    Gui, CollectionImportToast:Destroy
return

ExportGameHistoryToFile(ByRef localPath) {
    global session

    deviceAccount := GetDeviceAccountFromXML()
    if (deviceAccount = "") {
        LogWarn("ExportGameHistoryToFile skipped because device account could not be resolved")
        return { ok: false, deviceAccount: "", localPath: "" }
    }

    safeName := RegExReplace(deviceAccount, "[^A-Za-z0-9_.-]", "_")
    filename := "history_" . safeName . ".txt"
    remotePath := "/data/ptcgp/" . filename
    sdcardPath := "/sdcard/" . filename
    localDir := A_ScriptDir . "\temp"
    if (!FileExist(localDir))
        FileCreateDir, %localDir%
    localPath := localDir . "\" . filename
    if (FileExist(localPath))
        FileDelete, %localPath%

    LogTrace("Ensuring ptcgpb helper exists before history export", "ADB.txt")
    if (!EnsurePTCGPBHelperInstalled())
        return { ok: false, deviceAccount: deviceAccount, localPath: localPath }
    LogTrace("Clearing stale remote history files: " . remotePath . " and " . sdcardPath, "ADB.txt")
    adbWriteRaw("rm -f " . remotePath . " " . sdcardPath)
    LogTrace("Running ptcgpb history export to " . remotePath, "ADB.txt")
    adbWriteRaw("/data/ptcgp/ptcgpb history --out " . remotePath)
    LogTrace("Copying history export to sdcard path " . sdcardPath, "ADB.txt")
    adbWriteRaw("cp -f " . remotePath . " " . sdcardPath)

    LogTrace("Pulling history file to " . localPath, "ADB.txt")
    RunWait, % """" . session.get("adbPath") . """ -s " . AdbAddress() . " pull """ . sdcardPath . """ """ . localPath . """",, Hide
    adbWriteRaw("rm -f " . remotePath . " " . sdcardPath)

    exportedSize := 0
    if (FileExist(localPath))
        FileGetSize, exportedSize, %localPath%
    if (!FileExist(localPath) || exportedSize = 0) {
        LogWarn("ExportGameHistoryToFile failed because pulled history file is missing or empty: " . localPath)
        return { ok: false, deviceAccount: deviceAccount, localPath: localPath }
    }

    return { ok: true, deviceAccount: deviceAccount, localPath: localPath }
}

InvalidateDashboardAccountsCache() {
    cacheDir := getScriptBaseFolder() . "\Accounts\Cards\database_cache"
    archiveMeta := cacheDir . "\archive\accounts-repair.archive.meta.json"
    legacyCacheJson := cacheDir . "\accounts-data.cache.json"
    legacyCacheMeta := cacheDir . "\accounts-data.cache.meta.json"
    if (FileExist(archiveMeta))
        FileDelete, %archiveMeta%
    if (FileExist(legacyCacheJson))
        FileDelete, %legacyCacheJson%
    if (FileExist(legacyCacheMeta))
        FileDelete, %legacyCacheMeta%
}

Collection_ShowImportToast(titleText, detailText, isError := false, durationMs := 4000) {
    global session

    SetTimer, CollectionImportToastClose, Off
    Gui, CollectionImportToast:Destroy
    Gui, CollectionImportToast:New, +AlwaysOnTop +ToolWindow -Caption +Border
    Gui, CollectionImportToast:Color, 15171B
    Gui, CollectionImportToast:Margin, 14, 10

    titleColor := isError ? "F85149" : "3FB950"
    prefix := isError ? "x " : Chr(0x2713) . " "
    fullTitle := prefix . titleText

    Gui, CollectionImportToast:Font, s9 Bold c%titleColor%, Segoe UI
    Gui, CollectionImportToast:Add, Text, , %fullTitle%
    if (detailText != "") {
        Gui, CollectionImportToast:Font, s8 Norm cD8DEE9, Segoe UI
        Gui, CollectionImportToast:Add, Text, y+3, %detailText%
    }

    Gui, CollectionImportToast:Show, Hide AutoSize
    Gui, CollectionImportToast:+LastFound
    WinGetPos, , , tw, th

    placed := false
    if (IsObject(session)) {
        winTitle := session.get("winTitle")
        if (winTitle != "" && WinExist(winTitle)) {
            WinGetPos, wx, wy, ww, wh, %winTitle%
            if (ww > 0 && wh > 0) {
                cx := wx + Floor(ww / 2)
                cy := wy + Floor(wh / 2)
                SysGet, wa, MonitorWorkArea
                SysGet, monCount, MonitorCount
                Loop, %monCount% {
                    SysGet, mwa, MonitorWorkArea, %A_Index%
                    if (cx >= mwaLeft && cx < mwaRight && cy >= mwaTop && cy < mwaBottom) {
                        waLeft := mwaLeft
                        waTop := mwaTop
                        waRight := mwaRight
                        waBottom := mwaBottom
                        break
                    }
                }
                tx := wx + Floor((ww - tw) / 2)
                ty := wy + Floor((wh - th) / 2)
                maxX := waRight - tw
                maxY := waBottom - th
                if (tx < waLeft)
                    tx := waLeft
                else if (tx > maxX)
                    tx := maxX
                if (ty < waTop)
                    ty := waTop
                else if (ty > maxY)
                    ty := maxY
                Gui, CollectionImportToast:Show, x%tx% y%ty% NoActivate AutoSize
                placed := true
            }
        }
    }
    if (!placed)
        Gui, CollectionImportToast:Show, Center NoActivate AutoSize

    negMs := -Abs(durationMs)
    SetTimer, CollectionImportToastClose, %negMs%
}

ImportMainCollection(instanceName := "") {
    global session, collectionImportChoice

    if (instanceName = "" && IsObject(session))
        instanceName := session.get("scriptName")
    if (instanceName = "")
        instanceName := "Main"

    helperPath := AccountMetadata_HelperPath()
    if (!FileExist(helperPath)) {
        CreateStatusMessage("Sync failed: carddb helper is missing.")
        Collection_ShowImportToast("Collection sync failed", "carddb helper is missing.", true, 4500)
        LogWarn("ImportMainCollection skipped because carddb helper is missing at " . helperPath)
        return false
    }

    CreateStatusMessage("Syncing My Collection... Please wait.")
    LogInfo("ImportMainCollection started for instance " . instanceName)

    localPath := ""
    exportResult := ExportGameHistoryToFile(localPath)
    if (!exportResult.ok) {
        CreateStatusMessage("Sync failed: could not export game history.")
        Collection_ShowImportToast("Collection sync failed", "Could not export game history.", true, 4500)
        return false
    }

    deviceAccount := exportResult.deviceAccount
    localPath := exportResult.localPath

    target := Collection_PromptImportTarget(instanceName, deviceAccount)
    if (!IsObject(target) || !target.ok)
        return false

    root := getScriptBaseFolder()
    collectionsDir := CollectionProfilesDir()
    if (!FileExist(collectionsDir))
        FileCreateDir, %collectionsDir%

    targetPath := collectionsDir . "\" . target.key . ".json"
    beforeSnap := (target.mode = "existing" && FileExist(targetPath)) ? Collection_ReadProfileSnapshot(targetPath) : ""

    importArgs := """" . helperPath . """ --root """ . root . """ import-collection --device-account """ . deviceAccount . """ --input """ . localPath . """ --instance """ . instanceName . """"
    if (target.mode = "new") {
        safeDisplayName := StrReplace(target.displayName, """", "")
        importArgs .= " --name """ . safeDisplayName . """"
    } else {
        importArgs .= " --into """ . target.key . """"
    }

    LogDebug("Importing collection with carddb: " . target.displayName)
    RunWait, %importArgs%,, Hide
    if (ErrorLevel) {
        CreateStatusMessage("Sync failed: carddb import-collection error.")
        Collection_ShowImportToast("Collection sync failed", "carddb import-collection error.", true, 4500)
        LogWarn("ImportMainCollection carddb import-collection failed ErrorLevel=" . ErrorLevel)
        return false
    }

    FileDelete, %localPath%
    InvalidateDashboardAccountsCache()

    afterSnap := Collection_ReadProfileSnapshot(targetPath)
    diffSummary := Collection_BuildImportDiffSummary(beforeSnap, afterSnap, target.mode = "new")
    label := target.displayName
    CreateStatusMessage("My Collection synced (" . label . "): " . diffSummary)
    Collection_ShowImportToast("Collection synced (" . label . ")", diffSummary, false, 4000)
    LogInfo("ImportMainCollection completed for collection " . label . " | " . diffSummary . (target.autoMatched ? " | quick-matched" : ""))
    return true
}
