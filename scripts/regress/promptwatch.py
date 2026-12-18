#!/usr/bin/env python3
"""Logs permission / system prompts that appear on screen during a QC run (TCC: Local Network, Screen Recording,
Camera, Microphone, Accessibility, Automation, keychain). Only looks — never clicks or answers a prompt.
Usage: promptwatch.py <winlist binary> <log file>   (runs until killed; one line per new prompt window)"""
import json, subprocess, sys, time
WL, LOG = sys.argv[1], sys.argv[2]
OWNERS = ("UserNotificationCenter", "CoreServicesUIAgent", "SecurityAgent", "universalAccessAuthWarn", "tccd",
          "Shortcuts Events", "System Events", "coreautha", "LocalAuthenticationRemoteService", "screencapture",
          "ScreenSharingAgent", "Control Center", "제어 센터", "NetAuthAgent", "loginwindow")
seen = set()
while True:
    try:
        ws = json.loads(subprocess.run([WL, "all"], capture_output=True, text=True, timeout=10).stdout or "[]")
    except Exception:
        ws = []
    for w in ws:
        o = w.get("owner", "")
        if not w.get("onscreen") or w.get("alpha", 1) == 0: continue
        if any(o == k for k in OWNERS) and w.get("layer", 0) not in (24, 25) and w.get("h", 0) > 60:
            key = (o, w.get("name", ""), w.get("id"))
            if key in seen: continue
            seen.add(key)
            with open(LOG, "a") as f:
                f.write(f"{time.strftime('%H:%M:%S')}\t{o}\t{w.get('name', '')}\t{w.get('w')}x{w.get('h')}\n")
    time.sleep(5)
