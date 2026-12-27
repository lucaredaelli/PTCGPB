#Requires AutoHotkey v1.1
#SingleInstance, force
CoordMode, Mouse, Screen
SetTitleMatchMode, 3

#Include %A_ScriptDir%\Config.ahk
#Include %A_ScriptDir%\Profiler.ahk
#Include %A_ScriptDir%\MumuHelper.ahk
#Include %A_ScriptDir%\Utils.ahk

global botConfig := new BotConfig()
botConfig.loadSettingsToConfig("ALL")

waitAfterBulkLaunch := botConfig.get("waitAfterBulkLaunch")
instanceLaunchDelay := botConfig.get("instanceLaunchDelay")
Instances := botConfig.get("Instances")
runMain := botConfig.get("runMain")
Mains := botConfig.get("Mains")
mumuFolder := getMuMuFolder()

; Collect missing targets first so we skip sleeping when all are already running
; and never add a trailing delay after the final launch.
missing := []
if (runMain && Mains > 0) {
    Loop %Mains% {
        instanceNum := "Main" . (A_Index > 1 ? A_Index : "")
        if (!checkInstance(instanceNum))
            missing.Push(instanceNum)
    }
}

Loop %Instances% {
    instanceNum := Format("{:u}", A_Index)
    if (!checkInstance(instanceNum))
        missing.Push(instanceNum)
}

totalMissing := missing.Length()
sleepTime := Max(0, instanceLaunchDelay + 0) * 1000
for idx, instanceNum in missing {
    launchInstance(instanceNum)
    if (idx < totalMissing && sleepTime > 0)
        Sleep, % sleepTime
}

ExitApp
