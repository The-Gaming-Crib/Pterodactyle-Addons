#!/bin/bash
# Steam on ARM via FEX-Emu (x86 emulation, no KVM). First run downloads the x86 rootfs and Steam (~1-2 GB).
export HOME=${HOME:-/home/container}
S="$HOME/.local/share/Steam"
mkdir -p "$HOME/.fex-emu" "$S"
if [ ! -d "$HOME/.fex-emu/RootFS" ] || [ -z "$(ls -A "$HOME/.fex-emu/RootFS" 2>/dev/null)" ]; then
  echo "First run: downloading the x86 root filesystem for FEX (one time)..."
  FEXRootFSFetcher -y -x || { echo "Rootfs download failed"; read -rp "Press Enter"; exit 1; }
fi
if [ ! -x "$S/steam.sh" ]; then
  echo "First run: downloading Steam..."
  T=$(mktemp -d); curl -fsSL https://repo.steampowered.com/steam/archive/stable/steam_latest.deb -o "$T/s.deb" \
    && dpkg -x "$T/s.deb" "$T/x" && tar -xf "$T/x/usr/lib/steam/bootstraplinux_ubuntu12_32.tar.xz" -C "$S" \
    || { echo "Steam download failed"; read -rp "Press Enter"; exit 1; }
  rm -rf "$T"
fi
export LIBGL_ALWAYS_SOFTWARE=1 STEAM_RUNTIME=0
# Window helper: Steam (CEF) can place its login/main window at absurd coordinates. Keep every window on screen,
# and record the window list in ~/steam-windows.log for 4 minutes so a missing window can be diagnosed.
FW="$HOME/.cache/deskforge-fix-windows.py"; mkdir -p "$HOME/.cache"
cat > "$FW" <<'PYEOF'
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
PYEOF
if command -v python3 >/dev/null 2>&1; then
  ( DISPLAY="${DISPLAY:-:1}" python3 "$FW" >/dev/null 2>&1 & 
    : > "$HOME/steam-windows.log"
    for i in $(seq 1 48); do { date +%T; DISPLAY="${DISPLAY:-:1}" python3 "$FW" --list; echo; } >> "$HOME/steam-windows.log" 2>&1; sleep 5; done ) &
fi
# The nss_wrapper preload (read-only /etc workaround) is for this container only; do not leak it into Steam's runtime.
unset LD_PRELOAD NSS_WRAPPER_PASSWD NSS_WRAPPER_GROUP
# New FEX releases renamed FEXInterpreter to FEX. FEXBash treats its argument as a script file name, so call FEX directly.
FEXBIN=$(command -v FEX || command -v FEXInterpreter)
# Steam's browser (steamwebhelper, Chromium) crashes in a loop in containers whose /dev/shm is small (Docker default 64 MB).
# We cannot resize it from inside, but with user namespaces we can mount a private 2 GB tmpfs over it for Steam only,
# keeping the same uid. Only used if a dry run works, so it can never stop Steam from starting.
WRAP=()
SHM_MB=$(df -m /dev/shm 2>/dev/null | awk 'NR==2{print $2}')
if [ "${SHM_MB:-0}" -lt 1024 ] && command -v unshare >/dev/null 2>&1; then
  MU="mount -t tmpfs -o size=2g tmpfs /dev/shm && exec unshare --user --map-user=$(id -u) --map-group=$(id -g)"
  if unshare --user --map-root-user --mount sh -c "$MU true" >/dev/null 2>&1; then
    WRAP=(unshare --user --map-root-user --mount sh -c "$MU \"\$@\"" sh)
    echo "Steam: using a private 2 GB /dev/shm (was ${SHM_MB} MB)"
  else echo "Steam: /dev/shm is ${SHM_MB} MB and a private one could not be mounted (user namespaces blocked on this node?)"; fi
fi
# Diagnostics: ~/Desktop/steam-diagnostics.txt is refreshed every 20s for 5 minutes. Open it and screenshot it if Steam misbehaves.
DIAG="$HOME/Desktop/steam-diagnostics.txt"
( sleep 40
  for i in $(seq 1 15); do
    { echo "== $(date) =="; echo "--- shm (outside Steam's private mount)"; df -h /dev/shm 2>&1
      echo "--- Steam processes"; ps -eo pid,etime,rss,args 2>/dev/null | grep -i -E 'steamwebhelper|/steam( |$)' | grep -v grep | cut -c1-150 | head -12
      echo "--- windows"; DISPLAY="${DISPLAY:-:1}" python3 "$FW" --list 2>&1 | head -12
      for f in webhelper.txt webhelper_gpu.txt cef_log.txt; do echo "--- $f"; tail -20 "$S/logs/$f" 2>&1 | cut -c1-200; done
      echo "--- dumps"; ls -la /tmp/dumps 2>&1 | tail -5
    } > "$DIAG.tmp" 2>&1; mv -f "$DIAG.tmp" "$DIAG"; sleep 20
  done ) &
exec "${WRAP[@]}" "$FEXBIN" /usr/bin/bash -c "'$S/steam.sh' -no-cef-sandbox -cef-disable-gpu -cef-disable-gpu-compositing"
