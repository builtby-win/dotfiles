; windows/macos-keys.ahk — macOS & Linux keyboard, snapping & workspace parity for Windows (AutoHotkey v2)
;
; Matches this repo's macOS (Karabiner + Hammerspoon) and Linux (keyd + Hyprland) setup:
;   Physical PC / Sculpt keyboard (toggle Mac / Keychron layout from the tray menu):
;     Left Alt / Right Alt (next to Space) -> Cmd
;     Left Win (outer key)                 -> Option (Alt)
;     Caps Lock                            -> Escape on tap, Left Control on hold
;     Menu (AppsKey)                       -> Hold = Hyper, Tap = oneshot Hyper (1.5s)
;     j + k simultaneous chord             -> Window leader (snapping & workspaces), or Ctrl+B in psmux/tmux
;
;   macOS shortcuts (Cmd != Ctrl, terminal-safe):
;     GUI apps:  Cmd+C/V/X/Z/Shift+Z/A/S/F/T/W/R/L/N/P/O/B/I/U/K/G/D/E/1-9 -> Ctrl+...
;                Cmd+Left/Right -> Home/End, Cmd+Up/Down -> Ctrl+Home/End (+ Shift)
;                Cmd+Backspace -> delete to start of line
;                Opt+Left/Right/Backspace/Delete -> word navigation & deletion
;                Ctrl+N/P -> Down/Up arrows (matches linux/hypr/arrows.lua)
;                Ctrl+A/E/K -> Home / End / kill to end of line
;     Terminals: Ctrl stays 100% real Unix Ctrl (Ctrl+C = SIGINT, Ctrl+B = psmux, Ctrl+R = fzf)
;                Cmd+C/V/T/W/N/F -> Ctrl+Shift+..., Cmd+K -> clear, Cmd+D -> split pane
;     Global:    Cmd+Space -> Vicinae, Cmd+Tab -> Alt+Tab switcher, Cmd+` -> cycle same-app windows
;                Cmd+Q -> Alt+F4, Cmd+H/M -> minimize, Cmd+Click -> Ctrl+Click
;                Cmd+Shift+3/4 -> Snipping Tool, Cmd+Ctrl+Q -> Lock, Cmd+Opt+Esc -> Task Manager
;                Cmd+Ctrl+F -> maximize/restore toggle
;
;   Window Leader (j + k):
;     h/l/k/j (or arrows) -> snap left / right / top / bottom half
;     c                   -> center 85% card (matches linux/hypr/carousel.lua)
;     z                   -> maximize / restore toggle
;     d                   -> side-by-side split: snap current left + open terminal right
;     Shift+h / Shift+l   -> move window to previous / next monitor
;     Shift+r             -> sticky resize mode (hjkl, Esc/Enter to exit)
;     t / Enter           -> open terminal
;     x / w               -> close window
;     Space               -> Vicinae launcher
;     1..9 / Shift+1..9   -> Hammerspoon-style workspaces (switch / move window)
;     q/[ and e/] / Tab   -> prev / next / recent workspace
;
;   Safety:
;     Panic exit:   Left Ctrl + Space + Escape (automatically unhides all workspace windows)
;     Pause/Resume: Hyper+P (or Ctrl+Alt+Shift+P, or tray menu)
;     Reload:       Hyper+R (or tray menu)

#Requires AutoHotkey v2.0
#SingleInstance Force
#UseHook True
SendMode("Input")
A_MenuMaskKey := "vkE8"
SetCapsLockState("AlwaysOff")

; ============================================================================
; Configuration
; ============================================================================

global TERMINAL_EXES := Map(
    "windowsterminal.exe", true,
    "warp.exe", true,
    "wezterm-gui.exe", true,
    "alacritty.exe", true,
    "foot.exe", true,
    "mintty.exe", true,
    "conhost.exe", true,
    "openconsole.exe", true,
)

global BROWSER_EXES := Map(
    "helium.exe", true,
    "chrome.exe", true,
    "msedge.exe", true,
    "firefox.exe", true,
    "brave.exe", true,
    "arc.exe", true,
    "zen.exe", true,
)

global WIN32_REDO_EXES := Map(
    "explorer.exe", true,
    "notepad.exe", true,
    "winword.exe", true,
    "excel.exe", true,
    "powerpnt.exe", true,
)

; Apps where macOS remapping is automatically bypassed
global PASSTHROUGH_EXES := Map(
    "moonlight.exe", true,
    "mstsc.exe", true,
    "parsec.exe", true,
)

; System/overlay processes never hidden by workspaces
global WS_EXEMPT_EXES := Map(
    "vicinae.exe", true,
    "vicinae-server.exe", true,
    "quicklook.exe", true,
    "searchhost.exe", true,
    "shellexperiencehost.exe", true,
    "startmenuexperiencehost.exe", true,
    "textinputhost.exe", true,
    "screenclippinghost.exe", true,
    "autohotkey64.exe", true,
    "autohotkey64_uia.exe", true,
)

global WS_EXEMPT_CLASSES := Map(
    "Shell_TrayWnd", true,
    "Shell_SecondaryTrayWnd", true,
    "Progman", true,
    "WorkerW", true,
    "DV2ControlHost", true,
    "Windows.UI.Core.CoreWindow", true,
    "NotifyIconOverflowWindow", true,
)

global CHORD_TIMEOUT_SEC := 0.065
global CAPS_TAP_MS := 220
global HYPER_TAP_MS := 200
global HYPER_ONESHOT_MS := 1500
global LEADER_TIMEOUT_MS := 2500
global MUX_WAIT_MS := 1000
global SNAP_GAP := 8

; ============================================================================
; State
; ============================================================================

global gPaused := false
global gMacKeyboardMode := false ; false = PC/Sculpt (Alt=Cmd, Win=Opt), true = Mac/Keychron (Win=Cmd, Alt=Opt)
global gCmdL := false
global gCmdR := false
global gOptHeld := false
global gCmdTabActive := false
global gCapsDownTick := 0
global gHyperHeld := false
global gHyperDownTick := 0
global gHyperOneshot := false
global gLeaderMode := "" ; "", "leader", "resize"
global gMuxWait := false
global gMuxWaitSeq := 0
global gChordLock := false
global gJRepeat := false
global gKRepeat := false
global gToastGui := ""

; Hammerspoon-style workspace state (1..9)
global gWsCurrent := 1
global gWsPrev := 1
global gWsAssign := Map() ; hwnd -> workspace number
global gWsHidden := Map() ; hwnd -> true (windows hidden by us; always restored OnExit)

OnExit((*) => RestoreAllWorkspaces())

; ============================================================================
; Paths & External Tools
; ============================================================================

FindExecutable(candidates) {
    for path in candidates {
        if FileExist(path)
            return path
    }
    return ""
}

global VICINAE_EXE := FindExecutable([
    EnvGet("LOCALAPPDATA") "\Programs\Vicinae\bin\vicinae.exe",
    EnvGet("ProgramFiles") "\Vicinae\bin\vicinae.exe",
])

global VICINAE_SERVER_EXE := FindExecutable([
    EnvGet("LOCALAPPDATA") "\Programs\Vicinae\bin\vicinae-server.exe",
    EnvGet("ProgramFiles") "\Vicinae\bin\vicinae-server.exe",
])

global HELIUM_EXE := FindExecutable([
    EnvGet("LOCALAPPDATA") "\imput\Helium\Application\helium.exe",
    EnvGet("LOCALAPPDATA") "\Programs\Helium\helium.exe",
    EnvGet("ProgramFiles") "\Helium\Application\helium.exe",
])

; ============================================================================
; Tray Menu
; ============================================================================

SetupTray() {
    A_TrayMenu.Delete()
    A_TrayMenu.Add("macOS Keys: Active", TogglePause)
    A_TrayMenu.Add("Layout: PC / Sculpt (Alt = Cmd)", ToggleKeyboardLayout)
    A_TrayMenu.Add()
    A_TrayMenu.Add("Toggle Vicinae (Cmd+Space)", (*) => ToggleVicinae())
    A_TrayMenu.Add("Show All Workspace Windows", (*) => (RestoreAllWorkspaces(), ShowToast("All windows shown", 1000)))
    A_TrayMenu.Add("Reload Config (Hyper+R)", (*) => Reload())
    A_TrayMenu.Add()
    A_TrayMenu.Add("Exit (LCtrl+Space+Esc)", (*) => ExitApp())
    A_TrayMenu.Default := "macOS Keys: Active"
    A_IconTip := "BuiltBy macOS Keys (Active)"
}

TogglePause(*) {
    global gPaused, gCmdL, gCmdR, gOptHeld, gCmdTabActive, gHyperHeld, gHyperOneshot
    gPaused := !gPaused
    gCmdL := false
    gCmdR := false
    gOptHeld := false
    gHyperHeld := false
    gHyperOneshot := false
    if gCmdTabActive {
        gCmdTabActive := false
        Send("{LAlt up}")
    }
    ExitLeader()

    if gPaused {
        A_TrayMenu.Rename("macOS Keys: Active", "macOS Keys: PAUSED (click to resume)")
        A_IconTip := "BuiltBy macOS Keys (PAUSED)"
        ShowToast("macOS Keys PAUSED", 1200)
    } else {
        A_TrayMenu.Rename("macOS Keys: PAUSED (click to resume)", "macOS Keys: Active")
        A_IconTip := "BuiltBy macOS Keys (Active)"
        ShowToast("macOS Keys ACTIVE", 1200)
    }
}

ToggleKeyboardLayout(*) {
    global gMacKeyboardMode, gCmdL, gCmdR, gOptHeld, gCmdTabActive
    gMacKeyboardMode := !gMacKeyboardMode
    gCmdL := false
    gCmdR := false
    gOptHeld := false
    if gCmdTabActive {
        gCmdTabActive := false
        Send("{LAlt up}")
    }
    if gMacKeyboardMode {
        A_TrayMenu.Rename("Layout: PC / Sculpt (Alt = Cmd)", "Layout: Mac / Keychron (Win = Cmd)")
        ShowToast("Layout: Mac / Keychron (Win = Cmd)", 1400)
    } else {
        A_TrayMenu.Rename("Layout: Mac / Keychron (Win = Cmd)", "Layout: PC / Sculpt (Alt = Cmd)")
        ShowToast("Layout: PC / Sculpt (Alt = Cmd)", 1400)
    }
}

SetupTray()

; ============================================================================
; Floating Toast / Mode Indicator
; ============================================================================

ShowToast(text, durationMs := 0) {
    global gToastGui
    SetTimer(HideToast, 0)
    if IsObject(gToastGui) {
        try gToastGui.Destroy()
    }
    g := Gui("+AlwaysOnTop -Caption +ToolWindow +E0x20")
    g.BackColor := "18181B"
    g.MarginX := 16
    g.MarginY := 8
    g.SetFont("s10 w600 cF4F4F5", "Segoe UI")
    g.Add("Text", "Center", text)
    g.Show("NoActivate AutoSize x0 y-1000")
    g.GetPos(, , &w, &h)
    MonitorGetWorkArea(MonitorGetPrimary(), &mLeft, &mTop, &mRight, &mBottom)
    x := mLeft + ((mRight - mLeft) - w) // 2
    y := mTop + 14
    g.Show("NoActivate x" x " y" y)
    WinSetTransparent(230, g.Hwnd)
    gToastGui := g

    if durationMs > 0 {
        SetTimer(HideToast, -durationMs)
    }
}

HideToast() {
    global gToastGui
    if IsObject(gToastGui) {
        try gToastGui.Destroy()
        gToastGui := ""
    }
}

; ============================================================================
; App & Modifier Helpers
; ============================================================================

ActiveExe() {
    try {
        return StrLower(WinGetProcessName("A"))
    } catch {
        return ""
    }
}

IsPassThrough() {
    exe := ActiveExe()
    return exe != "" && PASSTHROUGH_EXES.Has(exe)
}

ActiveEnabled() {
    return !gPaused && !IsPassThrough()
}

IsTerminal() {
    exe := ActiveExe()
    return exe != "" && TERMINAL_EXES.Has(exe)
}

IsBrowser() {
    exe := ActiveExe()
    return exe != "" && BROWSER_EXES.Has(exe)
}

IsExplorer() {
    return ActiveExe() == "explorer.exe"
}

IsWin32Redo() {
    exe := ActiveExe()
    return exe != "" && WIN32_REDO_EXES.Has(exe)
}

CmdHeld() {
    return gCmdL || gCmdR
}

OptHeld() {
    return gOptHeld
}

HyperActive() {
    return gHyperHeld || gHyperOneshot
}

ConsumeHyperOneshot() {
    global gHyperOneshot
    if gHyperOneshot {
        gHyperOneshot := false
        SetTimer(ClearHyperOneshot, 0)
    }
}

ClearHyperOneshot() {
    global gHyperOneshot
    gHyperOneshot := false
}

LeaderActive() {
    return gLeaderMode != ""
}

ToggleVicinae() {
    if VICINAE_EXE == "" {
        ShowToast("Vicinae not found", 1500)
        return
    }
    if !ProcessExist("vicinae-server.exe") && VICINAE_SERVER_EXE != "" {
        Run('"' VICINAE_SERVER_EXE '"', , "Hide")
        Sleep(350)
    }
    Run('"' VICINAE_EXE '" toggle', , "Hide")
}

LaunchTerminal() {
    try {
        Run("wt.exe")
    } catch {
        Run("pwsh.exe")
    }
}

FocusOrLaunch(exeName, launchTarget) {
    if WinExist("ahk_exe " exeName) {
        if WinActive("ahk_exe " exeName) {
            CycleSameAppWindows(false)
        } else {
            WinActivate("ahk_exe " exeName)
        }
    } else if launchTarget != "" {
        try Run(launchTarget)
    }
}

CycleSameAppWindows(reverse := false) {
    exe := ActiveExe()
    if exe == ""
        return
    activeId := WinExist("A")
    wins := []
    for hwnd in WinGetList("ahk_exe " exe) {
        style := WinGetStyle(hwnd)
        title := WinGetTitle(hwnd)
        if !(style & 0x10000000) || title == ""
            continue
        wins.Push(hwnd)
    }
    if wins.Length <= 1
        return
    idx := 1
    for i, hwnd in wins {
        if hwnd == activeId {
            idx := i
            break
        }
    }
    nextIdx := reverse ? (idx == 1 ? wins.Length : idx - 1) : (idx == wins.Length ? 1 : idx + 1)
    WinActivate(wins[nextIdx])
}

; ============================================================================
; Native Window Snapping (DWM border-compensated, multi-monitor aware)
; ============================================================================

GetWindowMonitorIndex(hwnd) {
    WinGetPos(&wx, &wy, &ww, &wh, hwnd)
    cx := wx + ww // 2
    cy := wy + wh // 2
    count := MonitorGetCount()
    loop count {
        MonitorGet(A_Index, &l, &t, &r, &b)
        if cx >= l && cx < r && cy >= t && cy < b
            return A_Index
    }
    return MonitorGetPrimary()
}

GetDwmFrameOffset(hwnd) {
    winRect := Buffer(16, 0)
    extRect := Buffer(16, 0)
    if !DllCall("GetWindowRect", "Ptr", hwnd, "Ptr", winRect)
        return { l: 0, t: 0, r: 0, b: 0 }
    ; DWMWA_EXTENDED_FRAME_BOUNDS = 9
    hr := DllCall("dwmapi\DwmGetWindowAttribute", "Ptr", hwnd, "UInt", 9, "Ptr", extRect, "UInt", 16)
    if hr != 0
        return { l: 0, t: 0, r: 0, b: 0 }
    return {
        l: NumGet(extRect, 0, "Int") - NumGet(winRect, 0, "Int"),
        t: NumGet(extRect, 4, "Int") - NumGet(winRect, 4, "Int"),
        r: NumGet(winRect, 8, "Int") - NumGet(extRect, 8, "Int"),
        b: NumGet(winRect, 12, "Int") - NumGet(extRect, 12, "Int"),
    }
}

MoveWindowFlush(hwnd, x, y, w, h) {
    try {
        if WinGetMinMax(hwnd) != 0
            WinRestore(hwnd)
        off := GetDwmFrameOffset(hwnd)
        WinMove(x - off.l, y - off.t, w + off.l + off.r, h + off.t + off.b, hwnd)
    }
}

SnapActive(mode) {
    hwnd := WinExist("A")
    if !hwnd
        return
    mon := GetWindowMonitorIndex(hwnd)
    MonitorGetWorkArea(mon, &ml, &mt, &mr, &mb)
    mw := mr - ml
    mh := mb - mt
    g := SNAP_GAP

    switch mode {
        case "left":
            MoveWindowFlush(hwnd, ml + g, mt + g, (mw - g * 3) // 2, mh - g * 2)
        case "right":
            halfW := (mw - g * 3) // 2
            MoveWindowFlush(hwnd, ml + g * 2 + halfW, mt + g, mw - g * 3 - halfW, mh - g * 2)
        case "top":
            MoveWindowFlush(hwnd, ml + g, mt + g, mw - g * 2, (mh - g * 3) // 2)
        case "bottom":
            halfH := (mh - g * 3) // 2
            MoveWindowFlush(hwnd, ml + g, mt + g * 2 + halfH, mw - g * 2, mh - g * 3 - halfH)
        case "center":
            ; 85% centered card (mirrors linux/hypr/carousel.lua)
            cw := Round(mw * 0.85)
            ch := Round(mh * 0.88)
            MoveWindowFlush(hwnd, ml + (mw - cw) // 2, mt + (mh - ch) // 2, cw, ch)
        case "maximize":
            if WinGetMinMax(hwnd) == 1
                WinRestore(hwnd)
            else
                WinMaximize(hwnd)
    }
}

MoveActiveToMonitor(delta) {
    hwnd := WinExist("A")
    if !hwnd
        return
    count := MonitorGetCount()
    if count <= 1
        return
    cur := GetWindowMonitorIndex(hwnd)
    nextMon := Mod(cur - 1 + delta + count, count) + 1
    wasMax := (WinGetMinMax(hwnd) == 1)
    if wasMax
        WinRestore(hwnd)
    MonitorGetWorkArea(cur, &cl, &ct, &cr, &cb)
    MonitorGetWorkArea(nextMon, &nl, &nt, &nr, &nb)
    WinGetPos(&wx, &wy, &ww, &wh, hwnd)
    relX := (wx - cl) / Max(1, cr - cl)
    relY := (wy - ct) / Max(1, cb - ct)
    newW := Min(ww, nr - nl)
    newH := Min(wh, nb - nt)
    WinMove(nl + Round(relX * (nr - nl)), nt + Round(relY * (nb - nt)), newW, newH, hwnd)
    if wasMax
        WinMaximize(hwnd)
}

ResizeActive(dw, dh) {
    hwnd := WinExist("A")
    if !hwnd
        return
    if WinGetMinMax(hwnd) == 1
        WinRestore(hwnd)
    WinGetPos(&wx, &wy, &ww, &wh, hwnd)
    newW := Max(320, ww + dw)
    newH := Max(240, wh + dh)
    WinMove(wx - (newW - ww) // 2, wy - (newH - wh) // 2, newW, newH, hwnd)
}

SplitTerminalRight() {
    prevHwnd := WinExist("A")
    SnapActive("left")
    LaunchTerminal()
    ; Snap the newly opened terminal window to the right half
    deadline := A_TickCount + 2000
    while A_TickCount < deadline {
        Sleep(80)
        cur := WinExist("A")
        if cur && cur != prevHwnd && StrLower(WinGetProcessName(cur)) == "windowsterminal.exe" {
            SnapActive("right")
            return
        }
    }
}

; ============================================================================
; Hammerspoon-Style Workspaces (1..9, instant hide/show, auto-restored OnExit)
; ============================================================================

IsManageableWindow(hwnd) {
    try {
        if !WinExist(hwnd)
            return false
        style := WinGetStyle(hwnd)
        exStyle := WinGetExStyle(hwnd)
        if !(style & 0x10000000) ; not visible
            return false
        if (exStyle & 0x80) ; WS_EX_TOOLWINDOW
            return false
        if WinGetTitle(hwnd) == ""
            return false
        cls := WinGetClass(hwnd)
        if WS_EXEMPT_CLASSES.Has(cls)
            return false
        exe := StrLower(WinGetProcessName(hwnd))
        if WS_EXEMPT_EXES.Has(exe)
            return false
        return true
    } catch {
        return false
    }
}

PruneDeadWindows() {
    global gWsAssign, gWsHidden
    dead := []
    for hwnd in gWsAssign {
        if !DllCall("IsWindow", "Ptr", hwnd)
            dead.Push(hwnd)
    }
    for hwnd in dead {
        gWsAssign.Delete(hwnd)
        if gWsHidden.Has(hwnd)
            gWsHidden.Delete(hwnd)
    }
}

ClaimUnassignedToCurrent() {
    global gWsCurrent, gWsAssign
    for hwnd in WinGetList() {
        if !gWsAssign.Has(hwnd) && IsManageableWindow(hwnd) {
            gWsAssign[hwnd] := gWsCurrent
        }
    }
}

SwitchWorkspace(target) {
    global gWsCurrent, gWsPrev, gWsAssign, gWsHidden
    if target < 1 || target > 9
        return
    PruneDeadWindows()
    if target == gWsCurrent {
        ShowToast("Workspace " target, 700)
        return
    }

    ClaimUnassignedToCurrent()
    gWsPrev := gWsCurrent
    gWsCurrent := target

    topTarget := 0
    for hwnd, ws in gWsAssign {
        if !DllCall("IsWindow", "Ptr", hwnd)
            continue
        if ws == target {
            if gWsHidden.Has(hwnd) {
                try WinShow(hwnd)
                gWsHidden.Delete(hwnd)
            }
            if topTarget == 0
                topTarget := hwnd
        } else {
            if !gWsHidden.Has(hwnd) {
                try {
                    if WinGetStyle(hwnd) & 0x10000000 {
                        WinHide(hwnd)
                        gWsHidden[hwnd] := true
                    }
                }
            }
        }
    }

    if topTarget != 0 {
        try WinActivate(topTarget)
    }
    ShowToast("Workspace " target, 800)
}

MoveActiveToWorkspace(target) {
    global gWsCurrent, gWsAssign, gWsHidden
    if target < 1 || target > 9
        return
    hwnd := WinExist("A")
    if !hwnd || !IsManageableWindow(hwnd)
        return
    gWsAssign[hwnd] := target
    if target != gWsCurrent {
        try {
            WinHide(hwnd)
            gWsHidden[hwnd] := true
        }
    }
    ShowToast("Moved to Workspace " target, 900)
}

RestoreAllWorkspaces() {
    global gWsHidden
    prevDetect := A_DetectHiddenWindows
    DetectHiddenWindows(true)
    for hwnd in gWsHidden {
        if DllCall("IsWindow", "Ptr", hwnd) {
            try WinShow(hwnd)
        }
    }
    gWsHidden.Clear()
    DetectHiddenWindows(prevDetect)
}

; ============================================================================
; Fast Win32 Process-Tree Check for psmux / tmux inside active terminal
; ============================================================================

InMultiplexer() {
    if !IsTerminal()
        return false
    try {
        rootPid := WinGetPID("A")
    } catch {
        return false
    }
    if !rootPid
        return false

    snap := DllCall("CreateToolhelp32Snapshot", "UInt", 0x2, "UInt", 0, "Ptr")
    if snap == -1
        return false

    buf := Buffer(568, 0)
    NumPut("UInt", 568, buf, 0)

    children := Map()
    names := Map()

    if DllCall("Process32FirstW", "Ptr", snap, "Ptr", buf) {
        loop {
            pid := NumGet(buf, 8, "UInt")
            ppid := NumGet(buf, 24, "UInt")
            exe := StrLower(StrGet(buf.Ptr + 44, 260, "UTF-16"))
            names[pid] := exe
            if !children.Has(ppid)
                children[ppid] := []
            children[ppid].Push(pid)
            if !DllCall("Process32NextW", "Ptr", snap, "Ptr", buf)
                break
        }
    }
    DllCall("CloseHandle", "Ptr", snap)

    stack := [rootPid]
    visited := Map()
    while stack.Length > 0 {
        pid := stack.Pop()
        if visited.Has(pid)
            continue
        visited[pid] := true
        exe := names.Has(pid) ? names[pid] : ""
        if exe == "psmux.exe" || exe == "tmux.exe" || exe == "herdr.exe"
            return true
        if children.Has(pid) {
            for child in children[pid]
                stack.Push(child)
        }
    }
    return false
}

; ============================================================================
; Emergency Exit & Global Pause
; ============================================================================

; Emergency exit: Left Ctrl + Space + Escape (works even when paused)
#HotIf GetKeyState("LCtrl", "P") && GetKeyState("Space", "P")
*Escape::ExitApp()
#HotIf

^!+p::TogglePause()

; ============================================================================
; Physical Modifier Layer
; ============================================================================

#HotIf ActiveEnabled() && !gMacKeyboardMode

; PC / Sculpt layout: Left Alt & Right Alt (next to Space) -> Cmd; Left Win -> Option (Alt)
*LAlt:: {
    global gCmdL
    gCmdL := true
}
*LAlt up:: {
    global gCmdL, gCmdTabActive
    gCmdL := false
    if !CmdHeld() && gCmdTabActive {
        gCmdTabActive := false
        Send("{LAlt up}")
    }
}

*RAlt:: {
    global gCmdR
    gCmdR := true
}
*RAlt up:: {
    global gCmdR, gCmdTabActive
    gCmdR := false
    if !CmdHeld() && gCmdTabActive {
        gCmdTabActive := false
        Send("{LAlt up}")
    }
}

*LWin:: {
    global gOptHeld
    gOptHeld := true
    Send("{Blind}{LAlt down}")
}
*LWin up:: {
    global gOptHeld
    gOptHeld := false
    if A_PriorKey == "LWin" {
        Send("{Blind}{vkE8}{LAlt up}")
    } else {
        Send("{Blind}{LAlt up}")
    }
}

#HotIf ActiveEnabled() && gMacKeyboardMode

; Mac / Keychron Mac-mode layout: Left Win & Right Win (next to Space) -> Cmd; Left Alt -> Option
*LWin:: {
    global gCmdL
    gCmdL := true
}
*LWin up:: {
    global gCmdL, gCmdTabActive
    gCmdL := false
    if !CmdHeld() && gCmdTabActive {
        gCmdTabActive := false
        Send("{LAlt up}")
    }
}

*RWin:: {
    global gCmdR
    gCmdR := true
}
*RWin up:: {
    global gCmdR, gCmdTabActive
    gCmdR := false
    if !CmdHeld() && gCmdTabActive {
        gCmdTabActive := false
        Send("{LAlt up}")
    }
}

*LAlt:: {
    global gOptHeld
    gOptHeld := true
    Send("{Blind}{LAlt down}")
}
*LAlt up:: {
    global gOptHeld
    gOptHeld := false
    if A_PriorKey == "LAlt" {
        Send("{Blind}{vkE8}{LAlt up}")
    } else {
        Send("{Blind}{LAlt up}")
    }
}

#HotIf ActiveEnabled()

; Caps Lock -> Escape on tap, Left Control on hold
*CapsLock:: {
    global gCapsDownTick
    if gCapsDownTick == 0
        gCapsDownTick := A_TickCount
    Send("{Blind}{LCtrl down}")
}
*CapsLock up:: {
    global gCapsDownTick
    elapsed := A_TickCount - gCapsDownTick
    gCapsDownTick := 0
    Send("{Blind}{LCtrl up}")
    if A_PriorKey == "CapsLock" && elapsed < CAPS_TAP_MS {
        Send("{Escape}")
    }
}

; Menu (AppsKey) -> Hold = Hyper, Tap = oneshot Hyper (1.5s)
*AppsKey:: {
    global gHyperHeld, gHyperDownTick
    if !gHyperHeld {
        gHyperHeld := true
        gHyperDownTick := A_TickCount
    }
}
*AppsKey up:: {
    global gHyperHeld, gHyperDownTick, gHyperOneshot
    elapsed := A_TickCount - gHyperDownTick
    gHyperHeld := false
    gHyperDownTick := 0
    if A_PriorKey == "AppsKey" && elapsed < HYPER_TAP_MS {
        gHyperOneshot := true
        SetTimer(ClearHyperOneshot, -HYPER_ONESHOT_MS)
    }
}

#HotIf

; ============================================================================
; Hyper Shortcuts (Hold AppsKey or Tap AppsKey then press key)
; ============================================================================

#HotIf ActiveEnabled() && HyperActive() && !LeaderActive()
r:: {
    ConsumeHyperOneshot()
    ShowToast("Reloading macOS Keys...", 800)
    Sleep(200)
    Reload()
}
p:: {
    ConsumeHyperOneshot()
    TogglePause()
}
h:: {
    ConsumeHyperOneshot()
    FocusOrLaunch("helium.exe", HELIUM_EXE != "" ? HELIUM_EXE : "msedge.exe")
}
\:: {
    ConsumeHyperOneshot()
    FocusOrLaunch("windowsterminal.exe", "wt.exe")
}
v:: {
    ConsumeHyperOneshot()
    Send("#v")
}
Space:: {
    ConsumeHyperOneshot()
    ToggleVicinae()
}
1:: (ConsumeHyperOneshot(), SwitchWorkspace(1))
2:: (ConsumeHyperOneshot(), SwitchWorkspace(2))
3:: (ConsumeHyperOneshot(), SwitchWorkspace(3))
4:: (ConsumeHyperOneshot(), SwitchWorkspace(4))
5:: (ConsumeHyperOneshot(), SwitchWorkspace(5))
6:: (ConsumeHyperOneshot(), SwitchWorkspace(6))
7:: (ConsumeHyperOneshot(), SwitchWorkspace(7))
8:: (ConsumeHyperOneshot(), SwitchWorkspace(8))
9:: (ConsumeHyperOneshot(), SwitchWorkspace(9))
#HotIf

; ============================================================================
; Global Cmd Shortcuts (Both GUI & Terminals)
; ============================================================================

#HotIf ActiveEnabled() && CmdHeld() && !LeaderActive()

Space::ToggleVicinae()
q::Send("!{F4}")
h::WinMinimize("A")
m::WinMinimize("A")

; Cmd+Tab / Cmd+Shift+Tab -> macOS-style Alt+Tab switcher
Tab:: {
    global gCmdTabActive
    if !gCmdTabActive {
        gCmdTabActive := true
        Send("{LAlt down}{Tab}")
    } else {
        Send("{Tab}")
    }
}
+Tab:: {
    global gCmdTabActive
    if !gCmdTabActive {
        gCmdTabActive := true
        Send("{LAlt down}+{Tab}")
    } else {
        Send("+{Tab}")
    }
}
Escape:: {
    global gCmdTabActive
    if gCmdTabActive {
        gCmdTabActive := false
        Send("{Escape}{LAlt up}")
    } else {
        Send("{Escape}")
    }
}

; Cmd+` / Cmd+Shift+` -> Cycle windows of the same app
`::CycleSameAppWindows(false)
+`::CycleSameAppWindows(true)

; Cmd+Ctrl+Q -> Lock screen
^q::DllCall("LockWorkStation")

; Cmd+Ctrl+F -> Maximize / Restore toggle
^f::SnapActive("maximize")

; Cmd+Shift+3 / 4 / 5 -> Snipping Tool
+3::Send("#+s")
+4::Send("#+s")
+5::Send("#+s")

; Cmd+Opt+Esc -> Force Quit (Task Manager)
!Escape::Send("^+{Escape}")

; Cmd+Click -> Ctrl+Click
*LButton:: {
    Send("{LCtrl down}{LButton down}")
    KeyWait("LButton")
    Send("{LButton up}{LCtrl up}")
}

#HotIf

; ============================================================================
; Terminal Cmd Shortcuts (Ctrl stays 100% real Unix Ctrl!)
; ============================================================================

#HotIf ActiveEnabled() && CmdHeld() && !LeaderActive() && IsTerminal()

c::Send("^+c")
v::Send("^+v")
t::Send("^+t")
w::Send("^+w")
n::Send("^+n")
f::Send("^+f")
k::Send("^l")
,::Send("^,")
=::Send("^{=}")
-::Send("^{-}")
0::Send("^0")
+v::Send("^+v")
+c::Send("^+c")
+p::Send("^+p")
+[::Send("^+{Tab}")
+]::Send("^{Tab}")
d::Send(ActiveExe() == "windowsterminal.exe" ? "!+{+}" : "^+d")
+d::Send(ActiveExe() == "windowsterminal.exe" ? "!+{-}" : "^+e")
1::Send(ActiveExe() == "windowsterminal.exe" ? "^!1" : "^1")
2::Send(ActiveExe() == "windowsterminal.exe" ? "^!2" : "^2")
3::Send(ActiveExe() == "windowsterminal.exe" ? "^!3" : "^3")
4::Send(ActiveExe() == "windowsterminal.exe" ? "^!4" : "^4")
5::Send(ActiveExe() == "windowsterminal.exe" ? "^!5" : "^5")
6::Send(ActiveExe() == "windowsterminal.exe" ? "^!6" : "^6")
7::Send(ActiveExe() == "windowsterminal.exe" ? "^!7" : "^7")
8::Send(ActiveExe() == "windowsterminal.exe" ? "^!8" : "^8")
9::Send(ActiveExe() == "windowsterminal.exe" ? "^!9" : "^9")

#HotIf

; ============================================================================
; GUI App Cmd Shortcuts (Cmd -> Ctrl + macOS text editing)
; ============================================================================

#HotIf ActiveEnabled() && CmdHeld() && !LeaderActive() && !IsTerminal()

a::Send("^a")
b::Send("^b")
c::Send("^c")
d::Send("^d")
e::Send("^e")
f::Send("^f")
g::Send("^g")
i::Send("^i")
j::Send("^j")
k::Send("^k")
l::Send("^l")
n::Send("^n")
o::Send("^o")
p::Send("^p")
r::Send("^r")
s::Send("^s")
t::Send("^t")
u::Send("^u")
v::Send("^v")
w::Send("^w")
x::Send("^x")
y::Send("^y")
z::Send("^z")

+a::Send("^+a")
+b::Send("^+b")
+c::Send("^+c")
+d::Send("^+d")
+e::Send("^+e")
+f::Send("^+f")
+g::Send("^+g")
+i::Send("^+i")
+j::Send("^+j")
+k::Send("^+k")
+l::Send("^+l")
+n::Send("^+n")
+o::Send("^+o")
+p::Send("^+p")
+r::Send("^+r")
+s::Send("^+s")
+t::Send("^+t")
+u::Send("^+u")
+v::Send("^+v")
+w::Send("^+w")
+x::Send("^+x")
+z::Send(IsWin32Redo() ? "^y" : "^+z")

!i::Send("^+i")
!j::Send("^+j")
!c::Send("^+c")
!Left::Send("^+{Tab}")
!Right::Send("^{Tab}")

[::Send(IsBrowser() ? "!{Left}" : "^[")
]::Send(IsBrowser() ? "!{Right}" : "^]")
+[::Send("^+{Tab}")
+]::Send("^{Tab}")

1::Send("^1")
2::Send("^2")
3::Send("^3")
4::Send("^4")
5::Send("^5")
6::Send("^6")
7::Send("^7")
8::Send("^8")
9::Send("^9")
0::Send("^0")
=::Send("^{=}")
-::Send("^{-}")
+=::Send("^+{=}")
+-::Send("^+{-}")
,::Send("^,")
.::Send("^.")
/::Send("^/")
\::Send("^\")
Enter::Send("^{Enter}")
+Enter::Send("^+{Enter}")

Left::Send("{Home}")
+Left::Send("+{Home}")
Right::Send("{End}")
+Right::Send("+{End}")
Up::Send(IsExplorer() ? "!{Up}" : "^{Home}")
+Up::Send("^+{Home}")
Down::Send(IsExplorer() ? "{Enter}" : "^{End}")
+Down::Send("^+{End}")
Backspace::Send(IsExplorer() ? "{Delete}" : "+{Home}{Backspace}")
Delete::Send("+{End}{Delete}")

#HotIf

; ============================================================================
; macOS Option Text Navigation
; ============================================================================

#HotIf ActiveEnabled() && !CmdHeld() && OptHeld() && !LeaderActive() && !IsTerminal()

!Left::Send("^{Left}")
!+Left::Send("^+{Left}")
!Right::Send("^{Right}")
!+Right::Send("^+{Right}")
!Backspace::Send("^{Backspace}")
!Delete::Send("^{Delete}")

#HotIf

; ============================================================================
; macOS / Linux Emacs Ctrl Keys in GUI Apps (mirrors linux/hypr/arrows.lua)
; ============================================================================

#HotIf ActiveEnabled() && !CmdHeld() && !OptHeld() && !LeaderActive() && !IsTerminal()

^n::Send("{Down}")
^p::Send("{Up}")
^+n::Send("+{Down}")
^+p::Send("+{Up}")
^a::Send("{Home}")
^e::Send("{End}")
^+a::Send("+{Home}")
^+e::Send("+{End}")
^k::Send("+{End}{Backspace}")

#HotIf

; ============================================================================
; j + k Simultaneous Chord -> Window Leader
; ============================================================================

HandleChordKey(firstKey, partnerKey) {
    global gChordLock, gJRepeat, gKRepeat

    if (firstKey == "j" && gJRepeat) || (firstKey == "k" && gKRepeat) {
        Send("{Blind}{" firstKey "}")
        return
    }
    if gChordLock {
        Send("{Blind}{" firstKey "}")
        return
    }

    gChordLock := true
    ih := InputHook("L1 T" CHORD_TIMEOUT_SEC)
    ih.VisibleText := false
    ih.VisibleNonText := false
    ih.KeyOpt("{All}", "E")
    ih.KeyOpt("{LShift}{RShift}{LCtrl}{RCtrl}{LAlt}{RAlt}{LWin}{RWin}{CapsLock}{AppsKey}", "-E")
    ih.Start()
    ih.Wait()
    gChordLock := false

    if ih.EndReason == "EndKey" {
        endKey := ih.EndKey
        if StrLower(endKey) == partnerKey && GetKeyState(firstKey, "P") {
            TriggerJkChord()
            return
        }
        Send(firstKey)
        if StrLen(endKey) == 1
            Send("{Blind}" endKey)
        else
            Send("{Blind}{" endKey "}")
        return
    }

    Send(firstKey)
    if GetKeyState(firstKey, "P") {
        if firstKey == "j"
            gJRepeat := true
        else
            gKRepeat := true
    }
}

#HotIf ActiveEnabled() && !CmdHeld() && !OptHeld() && !HyperActive() && !LeaderActive()
$j::HandleChordKey("j", "k")
$j up:: {
    global gJRepeat
    gJRepeat := false
}
$k::HandleChordKey("k", "j")
$k up:: {
    global gKRepeat
    gKRepeat := false
}
#HotIf

; ============================================================================
; Window Leader & Resize Modal (Native Snapping + Hammerspoon Workspaces)
; ============================================================================

TriggerJkChord() {
    global gMuxWait, gMuxWaitSeq
    if gMuxWait {
        gMuxWait := false
        Send("{Escape}")
        EnterLeader()
        return
    }

    if InMultiplexer() {
        Send("^b")
        gMuxWait := true
        gMuxWaitSeq += 1
        mySeq := gMuxWaitSeq
        SetTimer(() => ExpireMuxWait(mySeq), -MUX_WAIT_MS)
        return
    }

    EnterLeader()
}

ExpireMuxWait(seq) {
    global gMuxWait, gMuxWaitSeq
    if seq == gMuxWaitSeq
        gMuxWait := false
}

EnterLeader() {
    global gLeaderMode
    gLeaderMode := "leader"
    ShowToast("LEADER   hjkl snap  |  c 85%  |  z max  |  d split  |  1-9 ws  |  t term  |  x close  |  R resize")
    SetTimer(ExitLeader, -LEADER_TIMEOUT_MS)
}

EnterResizeMode() {
    global gLeaderMode
    SetTimer(ExitLeader, 0)
    gLeaderMode := "resize"
    ShowToast("RESIZE   h/l width  |  j/k height  |  Esc / Enter to exit")
}

ExitLeader() {
    global gLeaderMode
    SetTimer(ExitLeader, 0)
    if gLeaderMode != "" {
        gLeaderMode := ""
        HideToast()
    }
}

LeaderRun(fn) {
    ExitLeader()
    fn()
}

#HotIf gLeaderMode == "leader"

; Snap window halves
h::LeaderRun(() => SnapActive("left"))
l::LeaderRun(() => SnapActive("right"))
k::LeaderRun(() => SnapActive("top"))
j::LeaderRun(() => SnapActive("bottom"))
Left::LeaderRun(() => SnapActive("left"))
Right::LeaderRun(() => SnapActive("right"))
Up::LeaderRun(() => SnapActive("top"))
Down::LeaderRun(() => SnapActive("bottom"))

; Move window across monitors
+h::LeaderRun(() => MoveActiveToMonitor(-1))
+l::LeaderRun(() => MoveActiveToMonitor(1))
+Left::LeaderRun(() => MoveActiveToMonitor(-1))
+Right::LeaderRun(() => MoveActiveToMonitor(1))

; Center 85% card, maximize, side-by-side terminal split
c::LeaderRun(() => SnapActive("center"))
z::LeaderRun(() => SnapActive("maximize"))
d::LeaderRun(() => SplitTerminalRight())
t::LeaderRun(() => LaunchTerminal())
Enter::LeaderRun(() => LaunchTerminal())

; Close & Launcher
x::LeaderRun(() => Send("!{F4}"))
w::LeaderRun(() => Send("!{F4}"))
Space::LeaderRun(() => ToggleVicinae())

; Hammerspoon-style Workspaces 1..9
1::LeaderRun(() => SwitchWorkspace(1))
2::LeaderRun(() => SwitchWorkspace(2))
3::LeaderRun(() => SwitchWorkspace(3))
4::LeaderRun(() => SwitchWorkspace(4))
5::LeaderRun(() => SwitchWorkspace(5))
6::LeaderRun(() => SwitchWorkspace(6))
7::LeaderRun(() => SwitchWorkspace(7))
8::LeaderRun(() => SwitchWorkspace(8))
9::LeaderRun(() => SwitchWorkspace(9))

+1::LeaderRun(() => MoveActiveToWorkspace(1))
+2::LeaderRun(() => MoveActiveToWorkspace(2))
+3::LeaderRun(() => MoveActiveToWorkspace(3))
+4::LeaderRun(() => MoveActiveToWorkspace(4))
+5::LeaderRun(() => MoveActiveToWorkspace(5))
+6::LeaderRun(() => MoveActiveToWorkspace(6))
+7::LeaderRun(() => MoveActiveToWorkspace(7))
+8::LeaderRun(() => MoveActiveToWorkspace(8))
+9::LeaderRun(() => MoveActiveToWorkspace(9))

; Workspace cycling
q::LeaderRun(() => SwitchWorkspace(gWsCurrent == 1 ? 9 : gWsCurrent - 1))
[::LeaderRun(() => SwitchWorkspace(gWsCurrent == 1 ? 9 : gWsCurrent - 1))
e::LeaderRun(() => SwitchWorkspace(gWsCurrent == 9 ? 1 : gWsCurrent + 1))
]::LeaderRun(() => SwitchWorkspace(gWsCurrent == 9 ? 1 : gWsCurrent + 1))
Tab::LeaderRun(() => SwitchWorkspace(gWsPrev))

; Resize mode & literal Ctrl+B
+r::EnterResizeMode()
b::LeaderRun(() => Send("^b"))

Escape::ExitLeader()
^c::ExitLeader()

#HotIf

#HotIf gLeaderMode == "resize"
h::ResizeActive(-80, 0)
l::ResizeActive(80, 0)
j::ResizeActive(0, -60)
k::ResizeActive(0, 60)
Left::ResizeActive(-80, 0)
Right::ResizeActive(80, 0)
Down::ResizeActive(0, -60)
Up::ResizeActive(0, 60)
Escape::ExitLeader()
Enter::ExitLeader()
^c::ExitLeader()
#HotIf
