#Requires AutoHotkey v2.0
#SingleInstance Force

; Komorebi 0.1.41 clears the Windows foreground timeout before loading komorebi.json.
; Its hidden monitor window is created afterwards, including on a direct restart.
; Handle each new window once. Never activate windows or intercept input.
SetTimer(CheckKomorebi, 500)
CheckKomorebi()

CheckKomorebi() {
    static handled := -1
    hwnd := DllCall("User32\FindWindowW", "Str", "komorebi-hidden", "Ptr", 0, "Ptr")
    if hwnd = handled
        return
    if !hwnd {
        handled := 0
        A_IconTip := "Komorebi Focus - waiting for Komorebi"
        return
    }

    try {
        if WinGetProcessName(hwnd) != "komorebi.exe"
            return
        timeout := ReadForegroundTimeout()
        if timeout = 0 {
            saved := RegRead("HKCU\Control Panel\Desktop", "ForegroundLockTimeout", 200000)
            if !IsInteger(saved) || saved < 0 || saved > 0x7FFFFFFF
                throw Error("Check the saved foreground timeout")
            if saved {
                SetSessionTimeout(saved)
                timeout := ReadForegroundTimeout()
                if !timeout
                    throw Error("Timeout is still zero")
            }
        }
        handled := hwnd
        A_IconTip := "Komorebi Focus - " timeout " ms at startup"
    } catch {
        ; A restart or a busy desktop can interrupt a check. Retry without a dialog.
        if A_IconTip != "Komorebi Focus - retrying"
            A_IconTip := "Komorebi Focus - retrying"
    }
}

ReadForegroundTimeout() {
    value := 0
    if !DllCall("User32\SystemParametersInfoW", "UInt", 0x2000,
        "UInt", 0, "UInt*", &value, "UInt", 0)
        throw OSError()
    return value
}

SetSessionTimeout(value) {
    ; SPI_SETFOREGROUNDLOCKTIMEOUT takes the value directly. Flags 0 keep it session-only.
    if !DllCall("User32\SystemParametersInfoW", "UInt", 0x2001,
        "UInt", 0, "Ptr", value, "UInt", 0)
        throw OSError()
}
