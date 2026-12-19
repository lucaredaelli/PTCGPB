;===============================================================================
; Profiler.ahk - Lightweight function timing for AutoHotkey v1
;===============================================================================
; Enable with Settings.ini [ToolsAndSystem] profileMode=1.
; Results are written to Logs\profile_<script>_<timestamp>.csv on exit/reload.
;===============================================================================

global PROF_DATA := {}
global PROF_ENABLED := Prof_IsEnabled()
global PROF_ONEXIT_REGISTERED := false

Prof_Init() {
    global PROF_ENABLED, PROF_ONEXIT_REGISTERED

    PROF_ENABLED := Prof_IsEnabled()
    if (PROF_ENABLED && !PROF_ONEXIT_REGISTERED) {
        OnExit("Prof_OnExit")
        PROF_ONEXIT_REGISTERED := true
    }
}

Prof_IsEnabled() {
    settingsPath := Prof_SettingsPath()
    IniRead, enabled, %settingsPath%, ToolsAndSystem, profileMode, 0
    if (enabled = "ERROR" || enabled = "")
        enabled := 0
    return enabled + 0
}

Prof_SettingsPath() {
    if (FileExist(A_ScriptDir . "\..\Settings.ini"))
        return A_ScriptDir . "\..\Settings.ini"
    if (FileExist(A_ScriptDir . "\..\..\Settings.ini"))
        return A_ScriptDir . "\..\..\Settings.ini"
    if (FileExist(A_ScriptDir . "\..\..\..\Settings.ini"))
        return A_ScriptDir . "\..\..\..\Settings.ini"
    return A_ScriptDir . "\Settings.ini"
}

Prof_LogsDir() {
    if (FileExist(A_ScriptDir . "\..\Logs"))
        return A_ScriptDir . "\..\Logs"
    if (FileExist(A_ScriptDir . "\..\..\Logs"))
        return A_ScriptDir . "\..\..\Logs"
    if (FileExist(A_ScriptDir . "\..\..\..\Logs"))
        return A_ScriptDir . "\..\..\..\Logs"
    return A_ScriptDir . "\Logs"
}

Prof_NowMs() {
    static freq := 0
    if (freq = 0) {
        f := 0
        if (DllCall("QueryPerformanceFrequency", "Int64*", f) && f > 0)
            freq := f + 0.0
        else
            freq := -1
    }
    if (freq > 0) {
        c := 0
        if (DllCall("QueryPerformanceCounter", "Int64*", c))
            return (c * 1000.0) / freq
    }
    return A_TickCount + 0.0
}

Prof_Scope(name) {
    global PROF_ENABLED

    if (!PROF_ENABLED)
        return ""
    return new ProfScope(name)
}

; Prof_ScopeWithCaller - Like Prof_Scope, but also times the call under
; "<name>:<calling function>@<file>:<line>", so time spent in generic helpers
; (Delay, DelayH, ...) can be attributed to the code that called them.
; Must be called directly from the helper being profiled.
Prof_ScopeWithCaller(name) {
    global PROF_ENABLED

    if (!PROF_ENABLED)
        return ""
    ; Frames: -1 = this function, -2 = the helper (Line/File = where the helper
    ; was called), -3 = the function that called the helper.
    site := Exception("", -2)
    callerFunc := Exception("", -3).What
    if callerFunc is integer
        callerFunc := "(top level)"
    SplitPath, % site.File, siteFile
    return [new ProfScope(name), new ProfScope(name . ":" . callerFunc . "@" . siteFile . ":" . site.Line)]
}

Prof_Record(name, elapsedMs) {
    global PROF_DATA, PROF_ENABLED

    if (!PROF_ENABLED || name = "")
        return

    if (!PROF_DATA.HasKey(name))
        PROF_DATA[name] := {calls: 0, total: 0, max: 0, min: ""}

    row := PROF_DATA[name]
    row.calls += 1
    row.total += elapsedMs
    if (elapsedMs > row.max)
        row.max := elapsedMs
    if (row.min = "" || elapsedMs < row.min)
        row.min := elapsedMs
}

Prof_Report(path := "") {
    global PROF_DATA, PROF_ENABLED

    if (!PROF_ENABLED || !IsObject(PROF_DATA) || PROF_DATA.Count() = 0)
        return ""

    if (path = "") {
        logsDir := Prof_LogsDir()
        if (!FileExist(logsDir))
            FileCreateDir, %logsDir%

        scriptName := StrReplace(A_ScriptName, ".ahk")
        path := logsDir . "\profile_" . scriptName . "_" . A_Now . ".csv"
    }

    csv := "Function,Calls,TotalMs,AvgMs,MinMs,MaxMs`n"
    for name, row in PROF_DATA {
        avg := row.calls ? Round(row.total / row.calls, 3) : 0
        totStr := Round(row.total, 2)
        minStr := (row.min = "") ? 0 : Round(row.min, 3)
        maxStr := Round(row.max, 3)
        csv .= Prof_Csv(name) . "," . row.calls . "," . totStr . "," . avg . "," . minStr . "," . maxStr . "`n"
    }

    tmpPath := path . ".tmp"
    FileDelete, %tmpPath%
    FileAppend, %csv%, %tmpPath%, UTF-8
    FileMove, %tmpPath%, %path%, 1

    return path
}

Prof_SnapshotLive() {
    global PROF_ENABLED
    if (!PROF_ENABLED)
        return ""
    logsDir := Prof_LogsDir()
    if (!FileExist(logsDir))
        FileCreateDir, %logsDir%
    scriptName := StrReplace(A_ScriptName, ".ahk")
    return Prof_Report(logsDir . "\profile_" . scriptName . "_live.csv")
}

Prof_OnExit(exitReason, exitCode) {
    Prof_Report()
}

Prof_Csv(value) {
    value := StrReplace(value, """", """""")
    if (InStr(value, ",") || InStr(value, """") || InStr(value, "`n") || InStr(value, "`r"))
        return """" . value . """"
    return value
}

class ProfScope {
    __New(name) {
        this.name := name
        this.start := Prof_NowMs()
    }

    __Delete() {
        Prof_Record(this.name, Prof_NowMs() - this.start)
    }
}

Prof_Init()
