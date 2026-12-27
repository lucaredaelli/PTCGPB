;===============================================================================
; CardNames.ahk - Card name + rarity emoji resolution for Discord webhooks
;===============================================================================
; Resolves cardId -> English name using Helper\cardmaster.json + Helper\en_US.json
; (same data the dashboard uses). The full cardId -> name map is parsed once on
; first lookup and cached in session under "cardNameMap" for the rest of the run.
; Also resolves cardId -> bot rarity from cardmaster.json (cached under
; "cardRarityMap") and owns the bot-rarity emoji table used in Discord messages.
;===============================================================================

CardName_CardmasterUrl() {
    return "https://leanny.github.io/pocket_tcg_resources/data/cardmaster.json"
}

CardName_LocalisationUrl() {
    return "https://leanny.github.io/pocket_tcg_resources/data/en_US.json"
}

CardName_CardmasterPath() {
    return getScriptBaseFolder() . "\Helper\cardmaster.json"
}

CardName_LocalisationPath() {
    return getScriptBaseFolder() . "\Helper\en_US.json"
}

; Download JSON into Helper\ when missing (same sources as the card dashboard).
CardName_DownloadIfMissing(localPath, url) {
    if (FileExist(localPath))
        return true

    return CardName_DownloadJson(localPath, url, false)
}

CardName_DownloadJson(localPath, url, force := false) {
    if (!force && FileExist(localPath))
        return true

    SplitPath, localPath, , destDir
    if (destDir != "" && !FileExist(destDir))
        FileCreateDir, %destDir%

    lockDir := localPath . ".download.lock"
    gotLock := false
    Loop, 241 {
        FileCreateDir, %lockDir%
        if (!ErrorLevel) {
            gotLock := true
            break
        }
        if (A_Index = 240) {
            FileRemoveDir, %lockDir%, 1
            Sleep, 250
            continue
        }
        Sleep, 250
    }
    if (!gotLock)
        return false

    if (!force && FileExist(localPath)) {
        FileRemoveDir, %lockDir%, 1
        return true
    }

    ok := false
    tmpPath := localPath . ".tmp." . DllCall("GetCurrentProcessId", "UInt")
    try {
        whr := ComObjCreate("WinHttp.WinHttpRequest.5.1")
        RegRead, proxyEnabled, HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Internet Settings, ProxyEnable
        RegRead, proxyServer, HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Internet Settings, ProxyServer
        if (proxyEnabled)
            whr.SetProxy(2, proxyServer)
        whr.Open("GET", url, true)
        whr.Send()
        whr.WaitForResponse()
        if (whr.Status = 200) {
            text := whr.ResponseText
            if (text != "" && SubStr(LTrim(text, " `t`r`n"), 1, 1) = "{") {
                f := FileOpen(tmpPath, "w", "UTF-8")
                if (IsObject(f)) {
                    f.Write(text)
                    f.Close()
                    FileMove, %tmpPath%, %localPath%, 1
                    ok := (!ErrorLevel && FileExist(localPath))
                }
            }
        }
    } catch {
        ok := false
    } finally {
        if (FileExist(tmpPath))
            try FileDelete, %tmpPath%
        FileRemoveDir, %lockDir%, 1
    }
    return ok
}

CardName_FileIsFresh(localPath) {
    if (!FileExist(localPath))
        return false
    FileGetTime, modified, %localPath%, M
    if (modified = "")
        return false
    now := A_Now
    EnvSub, now, %modified%, Seconds
    return (now < 3600)
}

CardName_RefreshIfStale(localPath, url) {
    if (CardName_FileIsFresh(localPath))
        return false
    return CardName_DownloadJson(localPath, url, true)
}

CardName_EnsureLoaded(forceReload := false) {
    global session
    hasNames := IsObject(session.get("cardNameMap")) && session.get("cardNameMap").Count() > 0
    hasPacks := IsObject(session.get("packDisplayNameMap")) && session.get("packDisplayNameMap").Count() > 0
    if (!forceReload && hasNames && hasPacks)
        return

    cardmasterPath := CardName_CardmasterPath()
    localePath     := CardName_LocalisationPath()

    CardName_DownloadIfMissing(cardmasterPath, CardName_CardmasterUrl())
    CardName_DownloadIfMissing(localePath, CardName_LocalisationUrl())

    locale := ""
    if (FileExist(localePath)) {
        FileRead, localeJson, %localePath%
        if (!ErrorLevel && localeJson != "") {
            locale := CardName_ParseLocale(localeJson)
            packNameMap := {}
            CardName_ParsePackNames(locale, packNameMap)
            if (packNameMap.Count() > 0)
                session.set("packDisplayNameMap", packNameMap)
        }
    }

    if (IsObject(locale) && FileExist(cardmasterPath)) {
        FileRead, cardmasterJson, %cardmasterPath%
        if (!ErrorLevel && cardmasterJson != "") {
            nameMap := {}
            CardName_ParseCardmaster(cardmasterJson, locale, nameMap)
            if (nameMap.Count() > 0)
                session.set("cardNameMap", nameMap)
        }
    }
}

CardName_ParsePackNames(locale, ByRef out) {
    out["PROMO-A"] := "Promo-A"
    out["PROMO-B"] := "Promo-B"
    out["PROMO-C"] := "Promo-C"
    for k, v in locale {
        if (!RegExMatch(k, "^PACK_DESC_([A-Za-z0-9]+)_1$", m))
            continue
        code := m1
        if (RegExMatch(v, "i)^An?\s+"))
            continue
        name := Trim(RegExReplace(v, "[\r\n]+", " "))
        name := RegExReplace(name, "i)\s+(?:special\s+)?(?:booster\s+)?pack$", "")
        if (locale.HasKey("PACK_DESC_" . code . "_2"))
            name := RegExReplace(name, "\s*:.*$", "")
        name := Trim(name)
        if (name != "") {
            StringUpper, uCode, code
            out[uCode] := name
        }
    }
}

CardName_ResolvePackDisplayName(rawPackCsv) {
    global session
    CardName_EnsureLoaded()
    packMap := session.get("packDisplayNameMap")

    tokens := []
    seenTok := {}
    hasCodeMiss := false
    Loop, Parse, rawPackCsv, `,
    {
        tok := Trim(A_LoopField)
        if (tok = "")
            continue
        StringUpper, uTok, tok
        if (seenTok.HasKey("_" . uTok))
            continue
        seenTok["_" . uTok] := true
        tokens.Push({raw: tok, upper: uTok})
        if ((!IsObject(packMap) || !packMap.HasKey(uTok)) && RegExMatch(uTok, "^(?:[A-Z]\d+[A-Z]?|SP\d+)$"))
            hasCodeMiss := true
    }
    if (tokens.Length() = 0)
        return ""

    if (hasCodeMiss && CardName_RefreshIfStale(CardName_LocalisationPath(), CardName_LocalisationUrl())) {
        CardName_EnsureLoaded(true)
        packMap := session.get("packDisplayNameMap")
    }

    out := ""
    seenOut := {}
    for _, item in tokens {
        resolved := (IsObject(packMap) && packMap.HasKey(item.upper)) ? packMap[item.upper] : item.raw
        if (seenOut.HasKey("_" . resolved))
            continue
        seenOut["_" . resolved] := true
        out .= (out != "" ? ", " : "") . resolved
    }
    return out
}

CardName_Get(cardId) {
    CardName_EnsureLoaded()
    global session
    nameMap := session.get("cardNameMap")
    cached := ""
    if (IsObject(nameMap) && nameMap.HasKey(cardId)) {
        cached := nameMap[cardId]
        if (cached != "" && !CardName_IsPlaceholder(cached))
            return cached
    }
    ; A miss can mean stale cardmaster (new card) OR stale en_US (card known
    ; but only the CARD_NAME_NNNN placeholder is cached). Refresh both before
    ; giving up.
    refreshed := CardName_RefreshIfStale(CardName_CardmasterPath(), CardName_CardmasterUrl())
    if (CardName_RefreshIfStale(CardName_LocalisationPath(), CardName_LocalisationUrl()))
        refreshed := true
    if (refreshed) {
        CardName_EnsureLoaded(true)
        CardRarity_EnsureLoaded(true)
        nameMap := session.get("cardNameMap")
        if (IsObject(nameMap) && nameMap.HasKey(cardId)) {
            n := nameMap[cardId]
            if (n != "" && !CardName_IsPlaceholder(n))
                return n
        }
    }
    if (cached != "")
        return cached
    return cardId
}

CardName_IsPlaceholder(name) {
    return RegExMatch(name, "^CARD_NAME_\d+$") > 0
}

CardName_ParseLocale(ByRef jsonText) {
    result := {}
    pos := 1
    pattern := "O)""([^""]+)""\s*:\s*""((?:[^""\\]|\\.)*)"""
    while (foundPos := RegExMatch(jsonText, pattern, m, pos)) {
        result[m.Value(1)] := CardName_Unescape(m.Value(2))
        pos := foundPos + m.Len(0)
    }
    return result
}

; Each card entry in cardmaster has flat fields (no nested objects), so the
; lazy `[^}]*?` body match never crosses an object boundary.
CardName_ParseCardmaster(ByRef jsonText, locale, ByRef out) {
    pos := 1
    pattern := "sO)""([A-Za-z0-9_]+)""\s*:\s*\{[^}]*?""Name""\s*:\s*""([^""]+)"""
    while (foundPos := RegExMatch(jsonText, pattern, m, pos)) {
        cardId  := m.Value(1)
        nameKey := m.Value(2)
        out[cardId] := locale.HasKey(nameKey) ? locale[nameKey] : nameKey
        pos := foundPos + m.Len(0)
    }
}

;--- cardId -> bot rarity ---

; Maps cardmaster.json Rarity values to the bot's rarity ids.
CardRarity_FromCardmaster(value) {
    static map := {100: 1, 200: 2, 300: 3, 400: 4, 500: 7, 600: 8, 700: 5, 800: 9, 830: 11, 860: 12, 900: 10, 1000: 13}
    value := value + 0
    return map.HasKey(value) ? map[value] : 0
}

CardRarity_EnsureLoaded(forceReload := false) {
    global session
    if (!forceReload && IsObject(session.get("cardRarityMap")) && session.get("cardRarityMap").Count() > 0)
        return
    cardmasterPath := CardName_CardmasterPath()

    CardName_DownloadIfMissing(cardmasterPath, CardName_CardmasterUrl())
    if (FileExist(cardmasterPath)) {
        FileRead, cardmasterJson, %cardmasterPath%
        if (!ErrorLevel && cardmasterJson != "") {
            rarityMap := {}
            CardRarity_ParseCardmaster(cardmasterJson, rarityMap)
            if (rarityMap.Count() > 0)
                session.set("cardRarityMap", rarityMap)
        }
    }
}

; Same flat-entry assumption as CardName_ParseCardmaster.
CardRarity_ParseCardmaster(ByRef jsonText, ByRef out) {
    pos := 1
    pattern := "sO)""([A-Za-z0-9_]+)""\s*:\s*\{[^}]*?""Rarity""\s*:\s*(\d+)"
    while (foundPos := RegExMatch(jsonText, pattern, m, pos)) {
        out[m.Value(1)] := CardRarity_FromCardmaster(m.Value(2))
        pos := foundPos + m.Len(0)
    }
}

; Returns the bot rarity for cardId, or 0 when it cannot be resolved.
CardRarity_Get(cardId) {
    global session
    CardRarity_EnsureLoaded()
    rarityMap := session.get("cardRarityMap")
    if (rarityMap.HasKey(cardId))
        return rarityMap[cardId]

    ; Unknown card: cardmaster may be outdated, refresh once per hour at most.
    if (CardName_RefreshIfStale(CardName_CardmasterPath(), CardName_CardmasterUrl())) {
        CardName_EnsureLoaded(true)
        CardRarity_EnsureLoaded(true)
        rarityMap := session.get("cardRarityMap")
        if (IsObject(rarityMap) && rarityMap.HasKey(cardId))
            return rarityMap[cardId]
    }
    return 0
}

; Fills every missing (0) rarity entry from cardmaster.json, in place.
; Returns the number of entries that are still unresolved.
CardRarity_RestoreMissing(cards, rarity) {
    unresolved := 0
    for idx, cardId in cards {
        if (rarity[idx])
            continue
        rarity[idx] := CardRarity_Get(cardId)
        if (rarity[idx] = 0)
            unresolved++
    }
    return unresolved
}

CardName_Unescape(s) {
    s := StrReplace(s, "\""", """")
    s := StrReplace(s, "\\", "\")
    s := StrReplace(s, "\/", "/")
    s := StrReplace(s, "\n", "`n")
    s := StrReplace(s, "\r", "`r")
    s := StrReplace(s, "\t", "`t")
    s := CardName_DecodeUnicodeEscapes(s)
    return s
}

CardName_DecodeUnicodeEscapes(s) {
    out := ""
    pos := 1
    len := StrLen(s)
    while (pos <= len) {
        if (SubStr(s, pos, 2) = "\u" && pos + 5 <= len) {
            hex := SubStr(s, pos + 2, 4)
            if (RegExMatch(hex, "^[0-9A-Fa-f]{4}$")) {
                out .= Chr("0x" hex)
                pos += 6
                continue
            }
        }
        out .= SubStr(s, pos, 1)
        pos++
    }
    return out
}

;--- Rarity -> emoji + labels ---

CardName_TypeKeyFor(r, cardId) {
    if (r = 1)
        return "1Diamond"
    if (r = 2)
        return "2Diamond"
    if (r = 3)
        return "3Diamond"
    if (r = 4)
        return "4Diamond"
    if (r = 5) {
        prefix := SubStr(cardId, 1, 3)
        if (prefix = "TR_")
            return "Trainer"
        if (prefix = "PK_")
            return "FullArt"
        return ""
    }
    if (r = 7)
        return "1Star"
    if (r = 8)
        return "Rainbow"
    if (r = 9)
        return "Immersive"
    if (r = 10)
        return "Crown"
    if (r = 11)
        return "Shiny1Star"
    if (r = 12)
        return "Shiny2Star"
    if (r = 13)
        return "RGB"
    return ""
}

CardName_TypeLabel(typeKey) {
    if (typeKey = "1Diamond")
        return "1 Diamond"
    if (typeKey = "2Diamond")
        return "2 Diamond"
    if (typeKey = "3Diamond")
        return "3 Diamond"
    if (typeKey = "4Diamond")
        return "4 Diamond EX"
    if (typeKey = "1Star")
        return "1 Star"
    if (typeKey = "Trainer")
        return "Trainer"
    if (typeKey = "FullArt")
        return "Full Art"
    if (typeKey = "Rainbow")
        return "Rainbow"
    if (typeKey = "Immersive")
        return "Immersive"
    if (typeKey = "Crown")
        return "Crown"
    if (typeKey = "Shiny1Star")
        return "Shiny 1-Star"
    if (typeKey = "Shiny2Star")
        return "Shiny 2-Star"
    if (typeKey = "RGB")
        return "RGB"
    return typeKey
}

CardName_RepeatToken(token, count) {
    out := ""
    Loop, %count% {
        if (out != "")
            out .= " "
        out .= token
    }
    return out
}

CardName_TypeEmoji(typeKey) {
    blueDiamond := Chr(0x1F539)
    star        := Chr(0x2B50)
    trainer     := Chr(0x1F393)
    palette     := Chr(0x1F3A8)
    rainbow     := Chr(0x1F308)
    immersive   := Chr(0x1F3AC)
    crown       := Chr(0x1F451)
    sparkle     := Chr(0x2728)
    if (typeKey = "1Diamond")
        return blueDiamond
    if (typeKey = "2Diamond")
        return CardName_RepeatToken(blueDiamond, 2)
    if (typeKey = "3Diamond")
        return CardName_RepeatToken(blueDiamond, 3)
    if (typeKey = "4Diamond")
        return CardName_RepeatToken(blueDiamond, 4)
    if (typeKey = "1Star")
        return star
    if (typeKey = "Trainer")
        return trainer
    if (typeKey = "FullArt")
        return palette
    if (typeKey = "Rainbow")
        return rainbow
    if (typeKey = "Immersive")
        return immersive
    if (typeKey = "Crown")
        return crown
    if (typeKey = "Shiny1Star")
        return sparkle
    if (typeKey = "Shiny2Star")
        return CardName_RepeatToken(sparkle, 2)
    if (typeKey = "RGB")
        return Chr(0x1F534) . Chr(0x1F7E2) . Chr(0x1F535)
    return ""
}

; Builds the rarity/card-name section for a Discord webhook as grouped Markdown.
; Returns "" if nothing to show. When
; cards/rarity aren't available (legacy callers) falls back to a count-only line
; such as `emoji Â· **3 Diamond**` followed by `(x2)`.
CardName_BuildFoundBlock(cards, rarity, foundCards) {
    static typeOrder := ["1Diamond","2Diamond","3Diamond","4Diamond","1Star","Trainer","FullArt","Rainbow","Immersive","Crown","Shiny1Star","Shiny2Star","RGB"]

    if (!IsObject(foundCards))
        return ""

    hasCards := IsObject(cards) && IsObject(rarity) && cards.MaxIndex() > 0

    buckets := {}
    if (hasCards) {
        total := cards.MaxIndex()
        Loop, % total {
            i := A_Index
            r := rarity[i] + 0
            c := cards[i]
            key := CardName_TypeKeyFor(r, c)
            if (key = "" || !foundCards.HasKey(key) || foundCards[key] <= 0)
                continue
            if (!buckets.HasKey(key))
                buckets[key] := []
            buckets[key].Push(c)
        }
    }

    activeTypes := []
    For _, t in typeOrder {
        if (foundCards.HasKey(t) && foundCards[t] > 0)
            activeTypes.Push(t)
    }
    if (activeTypes.MaxIndex() = "")
        return ""

    if (hasCards)
        CardName_EnsureLoaded()

    lines := ""
    separator := " " . Chr(0x203A) . "  "
    For _, t in activeTypes {
        emoji := CardName_TypeEmoji(t)
        label := CardName_TypeLabel(t) . " (x" . foundCards[t] . ")"

        rightSide := ""
        if (hasCards && buckets.HasKey(t)) {
            counts := {}
            orderedIds := []
            For _, id in buckets[t] {
                if (!counts.HasKey(id)) {
                    counts[id] := 0
                    orderedIds.Push(id)
                }
                counts[id] += 1
            }
            For _, id in orderedIds {
                if (rightSide != "")
                    rightSide .= ", "
                cardText := CardName_Get(id)
                if (counts[id] > 1)
                    cardText .= " (x" . counts[id] . ")"
                rightSide .= cardText
            }
        }

        if (lines != "")
            lines .= "\n\n"
        lines .= emoji . separator . "**" . label . "**"
        if (rightSide != "")
            lines .= "\n" . rightSide
    }

    return lines
}
