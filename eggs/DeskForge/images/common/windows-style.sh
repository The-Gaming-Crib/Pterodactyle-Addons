#!/bin/sh
# Make the XFCE desktop look like Windows: light Arc theme, Papirus icons, bottom taskbar with a Start menu, blue wallpaper.
# (No Microsoft artwork is used. It is Linux underneath; Windows programs run through Wine, see winerun.)
X=/etc/xdg/xfce4/xfconf/xfce-perchannel-xml; mkdir -p "$X" /etc/xdg/xfce4/panel /usr/share/backgrounds
cat > "$X/xsettings.xml" <<XML
<?xml version="1.0" encoding="UTF-8"?>
<channel name="xsettings" version="1.0">
  <property name="Net" type="empty"><property name="ThemeName" type="string" value="Arc"/><property name="IconThemeName" type="string" value="Papirus"/></property>
  <property name="Gtk" type="empty"><property name="FontName" type="string" value="Noto Sans 10"/></property>
</channel>
XML
cat > "$X/xfwm4.xml" <<XML
<?xml version="1.0" encoding="UTF-8"?>
<channel name="xfwm4" version="1.0"><property name="general" type="empty"><property name="theme" type="string" value="Arc"/><property name="button_layout" type="string" value="|HMC"/><property name="title_alignment" type="string" value="left"/></property></channel>
XML
W=/usr/share/backgrounds/deskforge-windows.png
P=""; for m in monitorVNC-0 monitor0 monitorscreen; do
  P="$P<property name=\"$m\" type=\"empty\"><property name=\"workspace0\" type=\"empty\"><property name=\"last-image\" type=\"string\" value=\"$W\"/><property name=\"image-style\" type=\"int\" value=\"5\"/></property></property>"
done
cat > "$X/xfce4-desktop.xml" <<XML
<?xml version="1.0" encoding="UTF-8"?>
<channel name="xfce4-desktop" version="1.0"><property name="backdrop" type="empty"><property name="screen0" type="empty">$P</property></property></channel>
XML
# Taskbar: Start menu | open windows | (spacer) | tray | clock, 40 px, bottom edge.
cat > /etc/xdg/xfce4/panel/default.xml <<XML
<?xml version="1.0" encoding="UTF-8"?>
<channel name="xfce4-panel" version="1.0">
  <property name="configver" type="int" value="2"/>
  <property name="panels" type="array">
    <value type="int" value="1"/>
    <property name="panel-1" type="empty">
      <property name="position" type="string" value="p=8;x=0;y=0"/>
      <property name="length" type="uint" value="100"/>
      <property name="position-locked" type="bool" value="true"/>
      <property name="size" type="uint" value="40"/>
      <property name="plugin-ids" type="array">
        <value type="int" value="1"/><value type="int" value="2"/><value type="int" value="3"/><value type="int" value="4"/><value type="int" value="5"/>
      </property>
    </property>
  </property>
  <property name="plugins" type="empty">
    <property name="plugin-1" type="string" value="whiskermenu"/>
    <property name="plugin-2" type="string" value="tasklist"><property name="grouping" type="uint" value="1"/><property name="show-labels" type="bool" value="true"/></property>
    <property name="plugin-3" type="string" value="separator"><property name="expand" type="bool" value="true"/><property name="style" type="uint" value="0"/></property>
    <property name="plugin-4" type="string" value="systray"><property name="icon-size" type="int" value="20"/></property>
    <property name="plugin-5" type="string" value="clock"><property name="mode" type="uint" value="2"/><property name="digital-layout" type="uint" value="3"/><property name="digital-time-format" type="string" value="%I:%M %p%n%d/%m/%Y"/></property>
  </property>
</channel>
XML
# .exe / .msi open with Wine
cat > /etc/xdg/mimeapps.list <<EOM
[Default Applications]
application/x-ms-dos-executable=winerun-exe.desktop
application/x-msdownload=winerun-exe.desktop
application/vnd.microsoft.portable-executable=winerun-exe.desktop
application/x-msi=winerun-exe.desktop
application/x-ms-shortcut=winerun-exe.desktop
EOM
update-desktop-database /usr/share/applications 2>/dev/null || true
