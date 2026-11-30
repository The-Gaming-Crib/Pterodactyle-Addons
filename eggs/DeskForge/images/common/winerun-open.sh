#!/bin/bash
# Ask for a Windows program (.exe/.msi) and run it with Wine.
F=$(zenity --file-selection --title="Run a Windows program (.exe / .msi)" --filename="$HOME/" --file-filter='Windows programs | *.exe *.EXE *.msi *.MSI *.bat *.lnk' 2>/dev/null) || exit 0
[ -n "$F" ] && exec xfce4-terminal --hold -T "Windows program" -e "winerun '$F'"
