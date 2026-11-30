#!/bin/bash
# DeskForge: run Windows programs with Wine. On ARM servers Wine (x86) runs through FEX-Emu automatically; on x86 it runs natively.
# First run downloads Wine (~100 MB) and, on ARM, the x86 root filesystem (~1-2 GB). Usage: winerun [program.exe|wine args...]
export HOME=${HOME:-/home/container}
D="$HOME/.local/share/deskforge-wine"; mkdir -p "$D"
unset LD_PRELOAD NSS_WRAPPER_PASSWD NSS_WRAPPER_GROUP
pause() { [ -t 0 ] && read -rp "Press Enter to close" _; }
if [ ! -x "$D/wine/bin/wine64" ] && [ ! -x "$D/wine/bin/wine" ]; then
  echo "First run: downloading Wine (one time)..."
  VER=$(curl -fsSL https://api.github.com/repos/Kron4ek/Wine-Builds/releases/latest 2>/dev/null | python3 -c 'import sys,json;print(json.load(sys.stdin)["tag_name"])' 2>/dev/null)
  for V in "$VER" 11.14; do
    [ -n "$V" ] || continue
    U="https://github.com/Kron4ek/Wine-Builds/releases/download/$V/wine-$V-amd64-wow64.tar.xz"
    T=$(mktemp -d); if curl -fL "$U" -o "$T/w.tar.xz" && tar -xf "$T/w.tar.xz" -C "$T"; then
      rm -rf "$D/wine"; mv "$T"/wine-* "$D/wine"; rm -rf "$T"; echo "Wine $V installed"; break
    fi; rm -rf "$T"
  done
  [ -x "$D/wine/bin/wine64" ] || [ -x "$D/wine/bin/wine" ] || { echo "Wine download failed"; pause; exit 1; }
fi
W="$D/wine/bin/wine64"; [ -x "$W" ] || W="$D/wine/bin/wine"
RUN=()
if [ "$(uname -m)" != x86_64 ]; then
  if [ ! -d "$HOME/.fex-emu/RootFS" ] || [ -z "$(ls -A "$HOME/.fex-emu/RootFS" 2>/dev/null)" ]; then
    echo "First run on ARM: downloading the x86 root filesystem for FEX (one time)..."
    mkdir -p "$HOME/.fex-emu"; FEXRootFSFetcher -y -x || { echo "Rootfs download failed"; pause; exit 1; }
  fi
  FEXBIN=$(command -v FEX || command -v FEXInterpreter) || { echo "FEX is not installed in this image"; pause; exit 1; }
  RUN=("$FEXBIN")
fi
export WINEPREFIX="${WINEPREFIX:-$HOME/.wine}" WINEARCH=win64 WINEDEBUG=-all
export WINEDLLOVERRIDES="${WINEDLLOVERRIDES:-mscoree,mshtml=}" LIBGL_ALWAYS_SOFTWARE=1 DISPLAY="${DISPLAY:-:1}"
if [ ! -d "$WINEPREFIX/drive_c" ]; then echo "Setting up your Windows environment (first time, can take a few minutes)..."; "${RUN[@]}" "$W" wineboot -u >/dev/null 2>&1; fi
case "${1:-}" in
  "") exec "${RUN[@]}" "$W" explorer ;;
  *.exe|*.EXE|*.msi|*.MSI|*.bat|*.BAT|*.lnk|*.LNK) F="$1"; shift
     case "$F" in *.msi|*.MSI) exec "${RUN[@]}" "$W" msiexec /i "$F" "$@" ;; *) exec "${RUN[@]}" "$W" start /unix "$F" "$@" ;; esac ;;
  *) exec "${RUN[@]}" "$W" "$@" ;;
esac
