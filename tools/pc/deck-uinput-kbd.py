#!/usr/bin/env python3
"""Minimal /dev/uinput keyboard bridge for Steam Deck (stdin commands -> kernel key events)."""
import fcntl
import os
import struct
import sys
import time

UI_SET_EVBIT = 0x40045564
UI_SET_KEYBIT = 0x40045565
UI_DEV_SETUP = 0x405C5503
UI_DEV_CREATE = 0x5501
UI_DEV_DESTROY = 0x5502
EV_SYN = 0x00
EV_KEY = 0x01
SYN_REPORT = 0x00

KEYS = {
    "ESC": 1, "1": 2, "2": 3, "3": 4, "4": 5, "5": 6, "6": 7, "7": 8, "8": 9, "9": 10, "0": 11,
    "MINUS": 12, "PLUS": 13, "BACKSPACE": 14, "TAB": 15,
    "Q": 16, "W": 17, "E": 18, "R": 19, "T": 20, "Y": 21, "U": 22, "I": 23, "O": 24, "P": 25,
    "ENTER": 28, "CTRL": 29,
    "A": 30, "S": 31, "D": 32, "F": 33, "G": 34, "H": 35, "J": 36, "K": 37, "L": 38,
    "SHIFT": 42, "Z": 44, "X": 45, "C": 46, "V": 47, "B": 48, "N": 49, "M": 50,
    "ALT": 56, "SPACE": 57,
    "F1": 59, "F2": 60, "F3": 61, "F4": 62, "F5": 63, "F6": 64,
    "F7": 65, "F8": 66, "F9": 67, "F10": 68, "F11": 87, "F12": 88,
    "HOME": 102, "UP": 103, "PGUP": 104, "LEFT": 105, "RIGHT": 106,
    "END": 107, "DOWN": 108, "PGDN": 109, "DEL": 111,
}

fd = os.open("/dev/uinput", os.O_WRONLY | os.O_NONBLOCK)
fcntl.ioctl(fd, UI_SET_EVBIT, EV_KEY)
for code in set(KEYS.values()):
    fcntl.ioctl(fd, UI_SET_KEYBIT, code)

setup = struct.pack("HHHHi80sI", 0x03, 0x1234, 0x5678, 1, 0, b"SixDeck-Virtual-Kbd", 0)
fcntl.ioctl(fd, UI_DEV_SETUP, setup)
fcntl.ioctl(fd, UI_DEV_CREATE)
time.sleep(0.25)

def emit(ev_type, code, val):
    t = time.time()
    sec = int(t)
    usec = int((t - sec) * 1_000_000)
    os.write(fd, struct.pack("llHHi", sec, usec, ev_type, code, val))

print("READY", flush=True)
try:
    for raw in sys.stdin:
        line = raw.strip().upper()
        if not line or line == "QUIT":
            break
        parts = line.split("+")
        mods = [KEYS[p] for p in parts[:-1] if p in KEYS]
        key = KEYS.get(parts[-1])
        if key is None:
            print("UNKNOWN", flush=True)
            continue
        for m in mods:
            emit(EV_KEY, m, 1)
        emit(EV_KEY, key, 1)
        emit(EV_SYN, SYN_REPORT, 0)
        time.sleep(0.03)
        emit(EV_KEY, key, 0)
        for m in reversed(mods):
            emit(EV_KEY, m, 0)
        emit(EV_SYN, SYN_REPORT, 0)
        print("OK", flush=True)
finally:
    fcntl.ioctl(fd, UI_DEV_DESTROY)
    os.close(fd)
