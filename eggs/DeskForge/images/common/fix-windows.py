#!/usr/bin/env python3
"""DeskForge: keep windows on screen.
Steam (CEF) creates its login/main window at absurd coordinates (e.g. 805240832,805240832), so it is invisible.
This loops over top-level windows and moves any that sit outside the screen back to a visible position."""
import ctypes, ctypes.util, sys, time, os

x = ctypes.CDLL(ctypes.util.find_library("X11") or "libX11.so.6")
x.XOpenDisplay.restype = ctypes.c_void_p
x.XOpenDisplay.argtypes = [ctypes.c_char_p]
x.XDefaultRootWindow.restype = ctypes.c_ulong
x.XDefaultRootWindow.argtypes = [ctypes.c_void_p]
x.XQueryTree.argtypes = [ctypes.c_void_p, ctypes.c_ulong, ctypes.POINTER(ctypes.c_ulong), ctypes.POINTER(ctypes.c_ulong),
                         ctypes.POINTER(ctypes.POINTER(ctypes.c_ulong)), ctypes.POINTER(ctypes.c_uint)]
x.XFree.argtypes = [ctypes.c_void_p]
x.XGetGeometry.argtypes = [ctypes.c_void_p, ctypes.c_ulong, ctypes.POINTER(ctypes.c_ulong), ctypes.POINTER(ctypes.c_int),
                           ctypes.POINTER(ctypes.c_int), ctypes.POINTER(ctypes.c_uint), ctypes.POINTER(ctypes.c_uint),
                           ctypes.POINTER(ctypes.c_uint), ctypes.POINTER(ctypes.c_uint)]
x.XMoveWindow.argtypes = [ctypes.c_void_p, ctypes.c_ulong, ctypes.c_int, ctypes.c_int]
x.XFlush.argtypes = [ctypes.c_void_p]
x.XSetErrorHandler.argtypes = [ctypes.c_void_p]
HANDLER = ctypes.CFUNCTYPE(ctypes.c_int, ctypes.c_void_p, ctypes.c_void_p)
_h = HANDLER(lambda d, e: 0)  # ignore errors from windows that vanish
x.XSetErrorHandler(_h)

def geom(d, w):
    root = ctypes.c_ulong(); gx = ctypes.c_int(); gy = ctypes.c_int()
    gw = ctypes.c_uint(); gh = ctypes.c_uint(); bw = ctypes.c_uint(); dp = ctypes.c_uint()
    if not x.XGetGeometry(d, w, ctypes.byref(root), ctypes.byref(gx), ctypes.byref(gy), ctypes.byref(gw), ctypes.byref(gh), ctypes.byref(bw), ctypes.byref(dp)):
        return None
    return gx.value, gy.value, gw.value, gh.value

def fix_once(d, root, sw, sh):
    r = ctypes.c_ulong(); p = ctypes.c_ulong(); kids = ctypes.POINTER(ctypes.c_ulong)(); n = ctypes.c_uint()
    if not x.XQueryTree(d, root, ctypes.byref(r), ctypes.byref(p), ctypes.byref(kids), ctypes.byref(n)):
        return 0
    moved = 0
    for i in range(n.value):
        w = kids[i]; g = geom(d, w)
        if not g: continue
        gx, gy, gw, gh = g
        if gw < 50 or gh < 50: continue
        # completely outside the screen (any side)
        if gx >= sw or gy >= sh or gx + gw <= 0 or gy + gh <= 0:
            nx = max(0, (sw - gw) // 2); ny = max(0, (sh - gh) // 2)
            x.XMoveWindow(d, w, nx, ny); moved += 1
    if n.value: x.XFree(kids)
    x.XFlush(d)
    return moved

def list_windows(d, root):
    x.XFetchName.argtypes = [ctypes.c_void_p, ctypes.c_ulong, ctypes.POINTER(ctypes.c_char_p)]
    x.XGetWindowAttributes.argtypes = [ctypes.c_void_p, ctypes.c_ulong, ctypes.c_void_p]
    def walk(w, depth):
        r = ctypes.c_ulong(); p = ctypes.c_ulong(); kids = ctypes.POINTER(ctypes.c_ulong)(); n = ctypes.c_uint()
        if not x.XQueryTree(d, w, ctypes.byref(r), ctypes.byref(p), ctypes.byref(kids), ctypes.byref(n)): return
        for i in range(n.value):
            k = kids[i]; g = geom(d, k)
            nm = ctypes.c_char_p()
            name = ""
            if x.XFetchName(d, k, ctypes.byref(nm)) and nm.value: name = nm.value.decode("utf-8", "replace")
            buf = ctypes.create_string_buffer(136); x.XGetWindowAttributes(d, k, buf)
            mapstate = ctypes.c_int.from_buffer_copy(buf, 92).value  # 0 unmapped, 1 unviewable, 2 viewable
            if g and (depth == 0 or name): print("  " * depth + "0x%x geom=%s map=%s name=%r" % (k, g, mapstate, name))
            if depth < 2: walk(k, depth + 1)
        if n.value: x.XFree(kids)
    walk(root, 0)

def main():
    once = "--once" in sys.argv
    lst = "--list" in sys.argv
    d = None
    for _ in range(60):
        d = x.XOpenDisplay(os.environ.get("DISPLAY", ":1").encode())
        if d: break
        time.sleep(1)
    if not d: sys.exit(1)
    root = x.XDefaultRootWindow(d)
    g = geom(d, root); sw, sh = (g[2], g[3]) if g else (1600, 900)
    if lst:
        list_windows(d, root); return
    while True:
        fix_once(d, root, sw, sh)
        if once: break
        time.sleep(2)

if __name__ == "__main__":
    main()
