# DeskForge

Linux desktops for Pterodactyl, reachable only through real remote-desktop protocols. There is no web page or browser access. Pick a distro and desktop environment (XFCE, KDE Plasma, MATE, LXQt) from the Docker image dropdown. Container based (no KVM, no emulation), ARM and x86.

## Connecting (Access variable)
| Access | Connect with | Notes |
|---|---|---|
| `rdp` | Windows Remote Desktop, Remmina, any RDP client | user = RDP username, password = Desktop password (FreeRDP shadow server) |
| `vnc` | TigerVNC, RealVNC, Remmina | password only (8 chars max), unencrypted: prefer the SSH tunnel |
| `ssh` | any SSH client | key login only; X11 forwarding, SFTP, and tunnel to the desktop |
| `rdp+ssh`, `rdp+vnc`, `vnc+ssh`, `rdp+vnc+ssh`, `all` | combinations | first protocol uses the primary port, then +1, +2 (order rdp, vnc, ssh): create those extra allocations |

Safest setup: `Access = ssh`, then `ssh -p PORT -L 5901:localhost:5901 container@HOST` and connect your VNC client to `localhost:5901`. Only the SSH port is exposed, and only your key gets in. Restrict the port to your own IP in the node firewall / Oracle security list.

## Layout
- `egg-deskforge.json` import into a nest
- `images/<distro>/Dockerfile` one folder per distro; `images/common/` shared startup scripts
- `.github/workflows/build-deskforge.yml` builds every image to `ghcr.io/the-gaming-crib/deskforge:<tag>`

## Setup
1. Actions > build-deskforge > Run workflow (failed builds don't stop the rest).
2. Packages > deskforge > make Public so Wings can pull.
3. Import the egg, remove dropdown entries whose build failed.
4. Server: 1+ ports, 2 GB+ RAM (KDE 3 GB+).

Status: untested. RDP depends on the distro shipping a FreeRDP shadow server; images without it print a warning and still serve VNC/SSH.

## One-command node setup

Run once on every Wings node that hosts DeskForge (as root / with sudo). It sets up everything in the section below and survives reboots and Docker restarts:

```
curl -fsSL https://raw.githubusercontent.com/The-Gaming-Crib/Pterodactyle-Addons/main/eggs/DeskForge/node-setup.sh | sudo bash
```

Docker is restarted only if its config changed (running servers stop for a few seconds; start them again from the panel). Add `-s -- --no-restart` after `bash` to skip the restart,
or `-s -- --revert` to undo everything.

## Node requirements (Steam and Minecraft multiplayer)

(`node-setup.sh` does all of this for you.)

- **Steam** needs user namespaces inside the container: `user.max_user_namespaces` > 0, `kernel.apparmor_restrict_unprivileged_userns=0`,
  a Docker seccomp profile that allows `unshare/clone/mount/...` (daemon `seccomp-profile`), and an AppArmor `docker-default` that allows mounts.
  Without them Steam stops with "requires user namespaces". Steam also drops a `~/Desktop/steam-diagnostics.txt` for 5 minutes after start.
- **Minecraft multiplayer**: a node-wide `nat PREROUTING ... --dport 25565 -j REDIRECT` rule (port forwarders / proxies) has no interface match, so it also
  catches connections *from containers to the internet* on that port (Hypixel etc. time out). Exempt the Pterodactyl bridge with
  `iptables -t nat -I PREROUTING 1 -i pterodactyl0 -j RETURN` (or add `-i <public iface>` to the REDIRECT rules).

## Root inside the desktop

Open a terminal in the desktop and run `sudo -i` (or `sudo <command>`, or just `root`). You get a root shell in a private copy of the OS built with `proot`, so `apt`/`pacman`/`dnf`/`apk` installs work. The first use copies the OS into `~/.rootfs` (one time, takes a minute). Installed packages survive restarts. It is root only inside that sandbox and has no access to the host or other servers.

## Games (built into every image)

Every image includes Prism Launcher (Minecraft, imports CurseForge modpacks) with Java 17/21 and software-GL libraries, with a desktop shortcut. On Ubuntu ARM nodes, Steam runs through FEX-Emu (first launch downloads ~1-2 GB). Alpine is the exception (its musl libc cannot run the Prism AppImage). The official CurseForge app has no Linux build, so Prism is used for CurseForge packs. There is no GPU: graphics are software rendered, so light games only.

## Desktops

Ubuntu images use an Ubuntu-style XFCE (Yaru theme, Ubuntu wallpaper, dock on the left). `Ubuntu 24.04 - GNOME` is the real Ubuntu desktop (experimental, heavy without a GPU; GNOME 26.04 is Wayland-only so there is no 26.04 GNOME). Other distros use XFCE only.

## Windows-style desktop (Wine)
Pick **Windows-style desktop (XFCE + Wine for .exe programs)** as the image. It is Ubuntu 24.04 with XFCE themed like Windows
(bottom taskbar, Start menu, light theme, blue wallpaper), not real Windows. Real Windows needs KVM, which Oracle ARM VMs do not have.

- Double-click an `.exe`/`.msi` in the file manager, or use the **Run Windows Program** icon on the desktop.
- Wine is downloaded on first use. On ARM nodes it runs through FEX-Emu automatically (x86 emulation, also downloads the x86 rootfs on first run, ~1-2 GB); on x86 nodes it runs natively.
- Steam and Prism are included as in the other images. Anti-cheat games and programs needing real Windows drivers will not work.
