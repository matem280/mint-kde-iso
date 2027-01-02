#!/usr/bin/env bash
#
# mint-kde-iso.sh - KDE Plasma-s Linux Mint telepítő készítése a hivatalos Mint ISO-ból
#
#   sudo bash mint-kde-iso.sh                      letölti a Mint 27-et, és elkészíti a KDE-s ISO-t
#   sudo bash mint-kde-iso.sh mint.iso [ki.iso]    egy már letöltött ISO-ból dolgozik
#   sudo bash mint-kde-iso.sh --installed          a már telepített, éppen futó Mintet alakítja át
#
# Marad:   Szoftverkezelő, Frissítéskezelő, Szoftverforrások, Illesztőprogram-kezelő,
#          Timeshift és a többi Mint-eszköz, valamint a Mint saját csomagtárolói.
# Kikerül: Cinnamon, Nemo, LightDM, a Mint GTK-témái és ikoncsomagjai, a naptár, és azok
#          a GNOME/XApp programok, amelyeknek van KDE-s megfelelőjük.
#
# Kell hozzá: x86-64-es Linux vagy WSL2, internet, kb. 25 GB szabad hely.
# A munkakönyvtár helye:  WORKDIR=/nagy/lemez sudo -E bash mint-kde-iso.sh

set -Eeuo pipefail

MIRROR="${MIRROR:-https://mirrors.edge.kernel.org/linuxmint/stable/27}"
ISO_NAME="linuxmint-27-cinnamon-64bit.iso"

# 1: a panelen a klasszikus, füles Kickoff Tabs menü legyen az alapértelmezett.
# 0: a Plasma saját menüje marad; a klasszikus akkor is ott lesz a menü "Alternatívák" listájában.
KICKOFF_TABS=1

# Ez a név jelenik meg a "Linux Mint 27" után a rendszerbetöltőben, az üdvözlőben és a rendszerinfóban.
EDITION="KDE Plasma Edition"

# ------------------------------------------------------------------ szerkeszthető listák

# E nélkül nincs működő asztal: ha valamelyik hiányzik a tárolóból, a szkript leáll.
KDE_REQUIRED="plasma-desktop plasma-workspace plasma-session-wayland kwin-wayland xwayland plasma-session-x11 kwin-x11
  sddm sddm-theme-breeze systemsettings plasma-nm plasma-pa powerdevil kscreen
  polkit-kde-agent-1 xdg-desktop-portal-kde xdg-desktop-portal-gtk
  kde-config-gtk-style breeze-gtk-theme breeze-cursor-theme dolphin konsole
  dbus-user-session fonts-noto-core fonts-hack gir1.2-dbusmenu-gtk3-0.4"

# Ezek közül csak az kerül be, ami elérhető.
KDE_OPTIONAL="kde-config-sddm kde-config-screenlocker kinfocenter bluedevil plasma-systemmonitor
  plasma-thunderbolt plasma-disks print-manager plasma-browser-integration kwalletmanager
  libpam-kwallet5 kio-extras kdeconnect ksshaskpass plasma-keyboard iio-sensor-proxy
  power-profiles-daemon breeze-wallpaper kf6-breeze-icon-theme qt6-wayland qt6-svg-plugins
  qt6-image-formats-plugins kimageformat6-plugins sonnet6-plugins xsettingsd kdialog
  dolphin-plugins ffmpegthumbs kdegraphics-thumbnailers kde-spectacle kate ark okular gwenview
  kcalc kcharselect partitionmanager filelight skanpage haruna elisa
  mint-backgrounds-wallpapers plasma-workspace-wallpapers"

# Amit eltávolítunk (csak azt, ami tényleg fel van telepítve).
PURGE="cinnamon cinnamon-* gir1.2-cinnamondesktop-* muffin muffin-* nemo nemo-* folder-color-switcher
  lightdm lightdm-* slick-greeter mint-meta-cinnamon mint-meta-mate mint-meta-xfce
  mint-themes mint-themes-* mint-x-icons mint-y-icons mint-l-icons mint-l-theme mint-cursor-themes
  bibata-cursor-theme dmz-cursor-theme papirus-icon-theme greybird-gtk-theme arc-theme materia-gtk-theme
  gnome-themes-extra gtk2-engines-* adwaita-qt adwaita-qt6 qt5ct qt6ct qt5-gtk-platformtheme qt5-gtk2-platformtheme
  clockenstein* gnome-calendar gnome-clocks
  velocitty* gnome-terminal gnome-terminal-data superlight* gnome-system-monitor baobab unfold* file-roller
  gnome-screenshot gnome-calculator gnome-font-viewer gucharmap gnome-power-manager
  xed xed-* xviewer xviewer-* xreader xreader-* xepub* pix pix-* celluloid rhythmbox rhythmbox-*
  simple-scan seahorse onboard onboard-* redshift redshift-gtk blueman network-manager-gnome
  gnome-online-accounts-gtk gnome-keyring policykit-1-gnome mate-polkit mate-polkit-* xdg-desktop-portal-xapp
  libreoffice-gtk3 libreoffice-gnome"

# Ezekhez semmi esetre sem nyúlunk: ha egy eltávolítás magával rántaná valamelyiket, az elmarad.
KEEP="mintupdate mintinstall mintsources mintdrivers mintreport mintbackup mintstick mintlocale
  mintwelcome mintsystem mintsysadm mint-common mint-mirrors mint-info mint-info-cinnamon mint-translations
  mint-upgrade-info mint-meta-codecs captain aptkit app-install-data timeshift webapp-manager warpinator
  hypnotix bulky sticky fingwit firefox thunderbird libreoffice-core flatpak ubuntu-system-adjustments
  linuxmint-keyring live-installer casper network-manager cups bluez pipewire wireplumber plymouth
  grub-pc grub2-common gparted gnome-disk-utility gufw transmission-gtk"

# ------------------------------------------------------------------ segédek

say()  { printf '\n\033[1;32m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[!]\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m[HIBA]\033[0m %s\n' "$*" >&2; exit 1; }

# ================================================================== 1. rész: átalakítás
# Ez fut a kicsomagolt rendszerben (chroot), illetve --installed esetén a gépen.

installed() { dpkg-query -W -f='${db:Status-Abbrev}\n' "$1" 2>/dev/null | grep -q '^[ih]i'; }
available() { [ -n "$(apt-cache madison "$1" 2>/dev/null)" ]; }
would_remove() { LC_ALL=C apt-get -s "$@" | awk '$1=="Remv"||$1=="Purg"{sub(/:.*/,"",$2); print $2}' | sort -u; }
in_keep() { grep -Fxf <(printf '%s\n' "${keep[@]}") || true; }

# A Mint hátterei a Plasma háttérválasztójában. A Plasma 6 csak a metadata.json-nal ellátott
# mappákat ismeri fel, a Mint csomagjaiban viszont a régi, metadata.desktop fájl van.
add_wallpapers() {
    python3 - "$1" <<'EOF'
import configparser, glob, json, os, shutil, sys
import xml.etree.ElementTree as ET
import gi
gi.require_version("GdkPixbuf", "2.0")
from gi.repository import GdkPixbuf

out, count = sys.argv[1], 0

def metadata(folder, ident, name, author, license):
    os.makedirs(folder, exist_ok=True)
    with open(os.path.join(folder, "metadata.json"), "w") as f:
        json.dump({"KPlugin": {"Authors": [{"Name": author}], "Id": ident, "License": license, "Name": name}}, f, indent=4)

# 1. mint-backgrounds-wallpapers: a képek a helyükön vannak, csak a leíró hiányzik.
for path in sorted(glob.glob("/usr/share/wallpapers/*/metadata.desktop")):
    folder = os.path.dirname(path)
    if os.path.exists(os.path.join(folder, "metadata.json")) or not os.path.isdir(folder + "/contents/images"):
        continue
    entry = configparser.RawConfigParser(strict=False)
    entry.optionxform = str
    entry.read(path)
    entry = dict(entry["Desktop Entry"]) if entry.has_section("Desktop Entry") else {}
    base = os.path.basename(folder)
    name = entry.get("Name", base)
    metadata(os.path.join(out, base), base, name[:-11] if name.endswith(" Wallpapers") else name,
             entry.get("X-KDE-PluginInfo-Author", "Linux Mint"), entry.get("X-KDE-PluginInfo-License", ""))
    count += 1

# 2. mint-artwork: az emblémás hátterek. A csomag a témákkal együtt törlődik, ezért másolat kell.
artists = {}
for xml in glob.glob("/usr/share/cinnamon-background-properties/linuxmint.xml"):
    for w in ET.parse(xml).getroot():
        artists[os.path.basename(w.findtext("filename", ""))] = w.findtext("artist", "Linux Mint")
for path in sorted(glob.glob("/usr/share/backgrounds/linuxmint/*")):
    name, ext = os.path.splitext(os.path.basename(path))
    if os.path.islink(path) or ext not in (".jpg", ".png"):
        continue
    _, width, height = GdkPixbuf.Pixbuf.get_file_info(path)
    folder = os.path.join(out, "mint-" + name)
    os.makedirs(folder + "/contents/images", exist_ok=True)
    shutil.copyfile(path, "%s/contents/images/%dx%d%s" % (folder, width, height, ext))
    words = [w for w in name.split("_") if w not in ("sele", "bookwood", "edesigner", "ktee")]
    title = " ".join(w.capitalize() for w in words).replace("Linuxmint", "Leaf")
    artist = artists.get(name + ext, "Linux Mint")
    metadata(folder, "mint-" + name, "Mint %s (%s)" % (title, artist), artist, "")
    count += 1
print("Hátterek a Plasma választójában: %d" % count)
EOF
}

build_metapackage() {
    # Egyetlen kis csomag fogja össze a KDE-t és a beállításokat. Emiatt az apt később sem
    # tekinti fölöslegesnek a Plasmát (a Mint telepítője a végén autoremove-ot futtat).
    local dir=$1 depends=$2
    mkdir -p "$dir/DEBIAN" "$dir/usr/lib/mint-kde" "$dir/usr/lib/sddm/sddm.conf.d" \
        "$dir/usr/share/glib-2.0/schemas" "$dir/usr/lib/systemd/system/sddm.service.d" \
        "$dir/usr/share/plasma/shells/org.kde.plasma.desktop/contents/updates"

    cat > "$dir/DEBIAN/control" <<EOF
Package: mint-kde-desktop
Version: 1.1
Architecture: all
Maintainer: local <root@localhost>
Section: metapackages
Priority: optional
Depends: $depends
Conflicts: desktop-base
Description: KDE Plasma desktop for Linux Mint (local build)
 Pulls in KDE Plasma and the glue that makes the Mint tools work in it.
EOF

    printf '[Theme]\nCurrent=breeze\nCursorTheme=breeze_cursors\n' > "$dir/usr/lib/sddm/sddm.conf.d/10-mint-kde.conf"

    cat > "$dir/usr/share/glib-2.0/schemas/zz_mint-kde.gschema.override" <<'EOF'
[org.gnome.desktop.interface]
gtk-theme='Breeze'
icon-theme='breeze'
cursor-theme='breeze_cursors'
EOF

    # A Frissítéskezelő és a Rendszerjelentések X11-es (XWayland) programként fut: így tud a tálcáról
    # előtérbe jönni, és ha a lenti modul nem töltődne be, az eredeti ikonja is csak így látszik.
    local app
    for app in mintupdate mintreport; do
        mkdir -p "$dir/usr/lib/systemd/user/app-$app@autostart.service.d"
        printf '[Service]\nEnvironment=GDK_BACKEND=x11\n' \
            > "$dir/usr/lib/systemd/user/app-$app@autostart.service.d/mint-kde.conf"
    done

    # A két program tálcaikonját a Plasma rajzolja ki, a panelhez illő színnel és menüvel.
    mkdir -p "$dir/usr/lib/python3/dist-packages"
    cat > "$dir/usr/lib/python3/dist-packages/mint-kde-tray.pth" <<'EOF'
import sys; any(a.endswith(("/mintUpdate.py", "/mintreport/tray.py", "/mintreport/app.py")) for a in getattr(sys, "orig_argv", [])[:3]) and __import__("mint_kde_tray")
EOF
    cat > "$dir/usr/lib/python3/dist-packages/mint_kde_tray.py" <<'EOF'
"""Plasma-stílusú tálcaikon a Mint Frissítéskezelőjének és Rendszerjelentéseinek.

Ezek a programok az XApp tálcaikonját használják. Plasma alatt ez csak egy X11-es, kész képként
átadott ikon lenne, amely nem követi a panel színét. Ez a modul ugyanazt a felületet adja nekik, de az
ikont a szabványos StatusNotifierItem protokollon, név szerint adja át, így a Plasma rajzolja ki a
saját (Breeze) ikonját, a panelhez illő színnel, saját menüvel.

A mint-kde-tray.pth tölti be, csak a két program folyamataiban. Ha bármi hiányzik, a program az
eredeti ikonjával működik tovább. A Mint fájljait nem módosítja.
"""
import os
import sys


def _install():
    import gi
    for name, version in (("Gtk", "3.0"), ("Gdk", "3.0"), ("XApp", "1.0"),
                          ("Dbusmenu", "0.4"), ("DbusmenuGtk3", "0.4")):
        gi.require_version(name, version)
    from gi.repository import Dbusmenu, DbusmenuGtk3, Gdk, Gio, GLib, GObject, Gtk, XApp

    icons = {
        "mintupdate-up-to-date-symbolic": "update-none-symbolic",
        "mintupdate-updates-available-symbolic": "update-low-symbolic",
        "mintupdate-checking-symbolic": "update-busy-symbolic",
        "mintupdate-installing-symbolic": "update-busy-symbolic",
        "mintupdate-error-symbolic": "update-high-symbolic",
        "mintupdate-warning-symbolic": "system-reboot-symbolic",
        "mintreport-symbolic": "help-about-symbolic",
        "xsi-run-symbolic": "process-working-symbolic",
        "xsi-view-refresh-symbolic": "view-refresh",
        "xsi-dialog-information-symbolic": "help-about",
        "xsi-toolbox-symbolic": "configure",
        "xsi-exit-symbolic": "application-exit",
    }

    interface = Gio.DBusNodeInfo.new_for_xml("""
    <node><interface name="org.kde.StatusNotifierItem">
      <property name="Category" type="s" access="read"/>
      <property name="Id" type="s" access="read"/>
      <property name="Title" type="s" access="read"/>
      <property name="Status" type="s" access="read"/>
      <property name="WindowId" type="i" access="read"/>
      <property name="IconName" type="s" access="read"/>
      <property name="IconThemePath" type="s" access="read"/>
      <property name="ToolTip" type="(sa(iiay)ss)" access="read"/>
      <property name="ItemIsMenu" type="b" access="read"/>
      <property name="Menu" type="o" access="read"/>
      <method name="ProvideXdgActivationToken"><arg type="s" direction="in"/></method>
      <method name="ContextMenu"><arg type="i" direction="in"/><arg type="i" direction="in"/></method>
      <method name="Activate"><arg type="i" direction="in"/><arg type="i" direction="in"/></method>
      <method name="SecondaryActivate"><arg type="i" direction="in"/><arg type="i" direction="in"/></method>
      <method name="Scroll"><arg type="i" direction="in"/><arg type="s" direction="in"/></method>
      <signal name="NewTitle"/>
      <signal name="NewIcon"/>
      <signal name="NewToolTip"/>
      <signal name="NewStatus"><arg type="s"/></signal>
    </interface></node>""").interfaces[0]

    clock = []

    def event_time():
        # Friss X11-időbélyeg nélkül a KWin nem hozná előtérbe a megnyitott ablakot.
        try:
            gi.require_version("GdkX11", "3.0")
            from gi.repository import GdkX11
            if not isinstance(Gdk.Display.get_default(), GdkX11.X11Display):
                return 0
            if not clock:
                # A lekérdezés csak olyan ablakkal tér vissza, amely figyeli a tulajdonságait.
                window = Gtk.Window(type=Gtk.WindowType.POPUP)
                window.add_events(Gdk.EventMask.PROPERTY_CHANGE_MASK)
                window.realize()
                clock.append(window)
            return GdkX11.x11_get_server_time(clock[0].get_window())
        except Exception:
            return 0

    class StatusIcon(GObject.Object):
        __gsignals__ = {
            "activate": (GObject.SignalFlags.RUN_LAST, None, (GObject.TYPE_UINT, GObject.TYPE_UINT)),
            "button-press-event": (GObject.SignalFlags.RUN_LAST, None, (int, int, GObject.TYPE_UINT, GObject.TYPE_UINT, int)),
            "button-release-event": (GObject.SignalFlags.RUN_LAST, None, (int, int, GObject.TYPE_UINT, GObject.TYPE_UINT, int)),
            "scroll-event": (GObject.SignalFlags.RUN_LAST, None, (int, int, GObject.TYPE_UINT)),
        }
        count = 0

        def __init__(self, name=None):
            super().__init__()
            StatusIcon.count += 1
            self._number = StatusIcon.count
            self._name = name or os.path.basename(sys.argv[0])
            self._icon = ""
            self._tooltip = ("", "")
            self._visible = True
            self._menu = self._server = None
            self._bus = self._owner = None
            self._watcher = False
            self._registered = False
            # Az objektum útvonala kötött, ezért ikononként külön kapcsolat kell. A menüt viszont a
            # Dbusmenu csak a közös kapcsolaton tudja közzétenni: az első ikon ezt kapja. (Egyedül a
            # Rendszerjelentéseknek van második ikonja, annak nincs menüje.)
            if self._number == 1:
                self._bus = Gio.bus_get_sync(Gio.BusType.SESSION, None)
            else:
                address = Gio.dbus_address_get_for_bus_sync(Gio.BusType.SESSION, None)
                self._bus = Gio.DBusConnection.new_for_address_sync(
                    address, Gio.DBusConnectionFlags.AUTHENTICATION_CLIENT
                    | Gio.DBusConnectionFlags.MESSAGE_BUS_CONNECTION, None, None)
                self._bus.set_exit_on_close(False)
            self._bus.register_object("/StatusNotifierItem", interface, self._call, self._get, None)
            Gio.bus_watch_name_on_connection(
                self._bus, "org.kde.StatusNotifierWatcher", Gio.BusNameWatcherFlags.NONE,
                lambda *_: self._set_watcher(True), lambda *_: self._set_watcher(False))

        # --- a XApp.StatusIcon felülete

        @staticmethod
        def any_monitors():
            return True

        def set_name(self, name):
            self._name = name

        def set_icon_name(self, icon):
            self._icon = icons.get(icon, icon) or ""
            self._emit("NewIcon")
            self._update()

        def set_tooltip_text(self, text):
            title, _, rest = (text or "").replace("<b>", "").replace("</b>", "").partition("\n")
            self._tooltip = (title, rest.strip())
            self._emit("NewToolTip")
            self._emit("NewTitle")

        def set_label(self, _label):
            pass

        def set_metadata(self, _metadata):
            pass

        def get_visible(self):
            return self._visible

        def set_visible(self, visible):
            self._visible = bool(visible)
            self._update()

        def get_icon_size(self):
            return 22

        def set_primary_menu(self, _menu):
            pass

        def get_secondary_menu(self):
            return self._menu

        def set_secondary_menu(self, menu):
            self._menu = menu
            if self._number != 1:
                return
            root = DbusmenuGtk3.gtk_parse_menu_structure(menu)
            self._breeze_icons(root)
            if self._server is None:
                self._server = Dbusmenu.Server.new("/MenuBar")
            self._server.set_root(root)

        # --- D-Bus

        def _breeze_icons(self, item):
            for child in item.get_children():
                name = child.property_get("icon-name")
                if name in icons:
                    child.property_set("icon-name", icons[name])
                self._breeze_icons(child)

        def _set_watcher(self, present):
            self._watcher = present
            self._registered = False
            self._update()

        def _update(self):
            # Rejtett ikonnál a kapcsolat neve szűnik meg: a "Passive" állapot csak a lenyitható
            # részbe tenné az ikont, az eredeti viselkedés viszont az, hogy nem látszik.
            show = self._visible and bool(self._icon)
            if show and self._watcher and not self._registered:
                self._registered = True
                self._bus.call(
                    "org.kde.StatusNotifierWatcher", "/StatusNotifierWatcher",
                    "org.kde.StatusNotifierWatcher", "RegisterStatusNotifierItem",
                    GLib.Variant("(s)", (self._bus_name(),)), None, Gio.DBusCallFlags.NONE, -1, None,
                    self._on_registered)
            elif not show and self._registered:
                self._registered = False
                self._release()

        def _on_registered(self, bus, result):
            # A figyelő neve egy pillanattal előbb jelenik meg, mint maga a szolgáltatás.
            try:
                bus.call_finish(result)
            except GLib.Error:
                self._registered = False
                GLib.timeout_add_seconds(2, lambda: self._update() or GLib.SOURCE_REMOVE)

        def _bus_name(self):
            name = "org.kde.StatusNotifierItem-%d-%d" % (os.getpid(), self._number)
            if self._owner is None:
                self._bus.call_sync("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus",
                                    "RequestName", GLib.Variant("(su)", (name, 4)), None,
                                    Gio.DBusCallFlags.NONE, 2000, None)
                self._owner = name
            return name

        def _release(self):
            if self._owner:
                self._bus.call_sync("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus",
                                    "ReleaseName", GLib.Variant("(s)", (self._owner,)), None,
                                    Gio.DBusCallFlags.NONE, 2000, None)
                self._owner = None

        def _emit(self, signal, *values):
            if self._registered:
                self._bus.emit_signal(None, "/StatusNotifierItem", "org.kde.StatusNotifierItem", signal,
                                      GLib.Variant("(%s)" % ("s" * len(values)), values) if values else None)

        def _get(self, _bus, _sender, _path, _interface, prop):
            title = self._tooltip[0] or self._name
            return {
                "Category": lambda: GLib.Variant("s", "SystemServices"),
                "Id": lambda: GLib.Variant("s", self._name),
                "Title": lambda: GLib.Variant("s", title),
                "Status": lambda: GLib.Variant("s", "Active"),
                "WindowId": lambda: GLib.Variant("i", 0),
                "IconName": lambda: GLib.Variant("s", self._icon),
                "IconThemePath": lambda: GLib.Variant("s", ""),
                "ToolTip": lambda: GLib.Variant("(sa(iiay)ss)", ("", [], title, self._tooltip[1])),
                "ItemIsMenu": lambda: GLib.Variant("b", False),
                "Menu": lambda: GLib.Variant("o", "/MenuBar" if self._server else "/NO_DBUSMENU"),
            }[prop]()

        def _call(self, _bus, _sender, _path, _interface, method, args, invocation):
            invocation.return_value(None)
            button = {"Activate": 1, "SecondaryActivate": 2}.get(method)
            if button:
                x, y = args.unpack()
                time = event_time()
                self.emit("button-press-event", x, y, button, time, 0)
                self.emit("button-release-event", x, y, button, time, 0)
                self.emit("activate", button, time)

    XApp.StatusIcon = StatusIcon


if "KDE" in os.environ.get("XDG_CURRENT_DESKTOP", "").split(":"):
    try:
        _install()
    except Exception as error:
        print("mint-kde: marad az eredeti tálcaikon: %s" % error, file=sys.stderr)
EOF

    # A kiadás neve. A Mint saját igazítóprogramja (mintsystem) futtatja minden indításkor és a
    # rendszernév fájljainak frissülésekor, ezért csomagfrissítés után is megmarad.
    mkdir -p "$dir/usr/share/linuxmint/adjustments"
    cat > "$dir/usr/share/linuxmint/adjustments/90-mint-kde-edition.execute" <<EOF
#!/bin/sh
edition="$EDITION"
EOF
    cat >> "$dir/usr/share/linuxmint/adjustments/90-mint-kde-edition.execute" <<'EOF'
src=/etc/linuxmint/info.cinnamon
[ -s "$src" ] || exit 0
# Csak akkor ír, ha tényleg változik valami.
update() { if ! cmp -s "$1" "$2"; then cat "$1" > "$2"; chmod 644 "$2"; fi; }
tmp=$(mktemp) || exit 0
trap 'rm -f "$tmp"' EXIT
sed -e "s/^EDITION=.*/EDITION=\"$edition\"/" -e "s/^\(GRUB_TITLE=.*\) Cinnamon\(.*\)/\1 $edition\2/" "$src" > "$tmp"
update "$tmp" /etc/linuxmint/info
os=/usr/lib/os-release
sed -e "s/^PRETTY_NAME=\"\(Linux Mint [0-9.]*\)\"/PRETTY_NAME=\"\1 $edition\"/" \
    -e 's/^LOGO=.*/LOGO=linuxmint-logo-ring/' -e '/^VARIANT=/d' "$os" > "$tmp"
echo "VARIANT=\"$edition\"" >> "$tmp"
update "$tmp" "$os"
sed "s/^DISTRIB_DESCRIPTION=\"\(Linux Mint [0-9.]*\)\"/DISTRIB_DESCRIPTION=\"\1 $edition\"/" /etc/lsb-release > "$tmp"
update "$tmp" /etc/lsb-release
for f in /etc/issue /etc/issue.net; do
    [ -f "$f" ] || continue
    sed "/$edition/!s/^\(Linux Mint [0-9.]*\)/\1 $edition/" "$f" > "$tmp"
    update "$tmp" "$f"
done
# A Rendszerinformációk (KInfoCenter) névjegye
printf '[General]\nLogoPath=/usr/share/icons/hicolor/scalable/places/linuxmint-logo-ring.svg\nWebsite=https://www.linuxmint.com\nVariant=%s\n' "$edition" > "$tmp"
update "$tmp" /etc/xdg/kcm-about-distrorc
exit 0
EOF
    chmod 755 "$dir/usr/share/linuxmint/adjustments/90-mint-kde-edition.execute"
    cat > "$dir/DEBIAN/preinst" <<'EOF'
#!/bin/sh
set -e
if [ "$1" = install ] || [ "$1" = upgrade ]; then
    dpkg-divert --package mint-kde-desktop --add --rename --divert /etc/linuxmint/info.cinnamon /etc/linuxmint/info
fi
EOF
    cat > "$dir/DEBIAN/postinst" <<'EOF'
#!/bin/sh
set -e
if [ "$1" = configure ]; then
    touch /etc/linuxmint/info /etc/xdg/kcm-about-distrorc
    /usr/share/linuxmint/adjustments/90-mint-kde-edition.execute
    # A mint-artwork törlése az indítóképet is kiveszi a választékból, pedig a fájljai megmaradnak.
    splash=/usr/share/plymouth/themes/mint-logo/mint-logo.plymouth
    if [ -e "$splash" ] && ! update-alternatives --query default.plymouth 2>/dev/null | grep -qx "Value: $splash"; then
        update-alternatives --install /usr/share/plymouth/themes/default.plymouth default.plymouth "$splash" 200
        update-alternatives --set default.plymouth "$splash"
        if [ -n "$2" ]; then update-initramfs -u || true; fi
    fi
    # Már telepített rendszeren az indítómenü felirata is frissüljön.
    if [ -n "$2" ] && [ -s /boot/grub/grub.cfg ]; then update-grub || true; fi
fi
EOF
    cat > "$dir/DEBIAN/postrm" <<'EOF'
#!/bin/sh
set -e
if [ "$1" = remove ]; then
    rm -f /etc/linuxmint/info
    dpkg-divert --package mint-kde-desktop --remove --rename /etc/linuxmint/info
fi
EOF
    chmod 755 "$dir/DEBIAN/preinst" "$dir/DEBIAN/postinst" "$dir/DEBIAN/postrm"

    # A Mint telepítője csak a LightDM-hez tudja beírni az automatikus bejelentkezést.
    # Az első induláskor ez viszi át az SDDM beállításai közé.
    # Live módban pedig kikapcsolja a képernyőzárat és az altatást, hogy telepítés közben ne zavarjon.
    printf '[Service]\nExecStartPre=-/usr/lib/mint-kde/session-setup\n' \
        > "$dir/usr/lib/systemd/system/sddm.service.d/mint-kde.conf"
    cat > "$dir/usr/lib/mint-kde/session-setup" <<'EOF'
#!/bin/sh
if grep -qw 'boot=casper' /proc/cmdline; then
    printf '[Daemon]\nAutolock=false\nLockOnResume=false\n' > /etc/xdg/kscreenlockerrc
    printf '[AC][SuspendAndShutdown]\nAutoSuspendAction=0\n\n[AC][Display]\nTurnOffDisplayWhenIdle=false\n\n[Battery][SuspendAndShutdown]\nAutoSuspendAction=0\n' > /etc/xdg/powerdevilrc
    printf '[Basic Settings]\nIndexing-Enabled=false\n' > /etc/xdg/baloofilerc
    printf '[Wallet]\nEnabled=false\n' > /etc/xdg/kwalletrc
    # A telepítő setxkbmap-pel vált billentyűzetet, ami csak X11 alatt hat. Waylanden más kiosztással
    # íródna be a jelszó, mint amit a telepített rendszer használ.
    if [ -e /usr/share/xsessions/plasmax11.desktop ] && [ -f /etc/sddm.conf ]; then
        sed -i 's/^Session=.*/Session=plasmax11.desktop/' /etc/sddm.conf
    fi
    exit 0
fi
# Első belépéskor a Wayland-munkamenet legyen kiválasztva.
if [ ! -e /var/lib/sddm/state.conf ] && [ -d /var/lib/sddm ]; then
    printf '[Last]\nSession=/usr/share/wayland-sessions/plasma.desktop\n' > /var/lib/sddm/state.conf
    chown sddm:sddm /var/lib/sddm/state.conf
fi
src=/etc/lightdm/lightdm.conf
dst=/etc/sddm.conf.d/kde_settings.conf
[ -f "$src" ] && [ ! -e /usr/sbin/lightdm ] || exit 0
user=$(sed -n 's/^autologin-user[[:space:]]*=[[:space:]]*//p' "$src" | head -n1)
if [ -n "$user" ] && id "$user" >/dev/null 2>&1 && [ ! -e "$dst" ]; then
    mkdir -p /etc/sddm.conf.d
    printf '[Autologin]\nUser=%s\nSession=plasma\n' "$user" > "$dst"
fi
rm -f "$src"
rmdir /etc/lightdm 2>/dev/null
exit 0
EOF
    chmod 755 "$dir/usr/lib/mint-kde/session-setup"

    # A Discover helyére a Mint Szoftverkezelője kerül a tálcán (felhasználónként egyszer fut le).
    cat > "$dir/usr/share/plasma/shells/org.kde.plasma.desktop/contents/updates/mint-kde-launchers.js" <<'EOF'
panels().forEach(function (panel) {
    panel.widgets("org.kde.plasma.icontasks").forEach(function (tasks) {
        tasks.currentConfigGroup = ["General"];
        tasks.writeConfig("launchers", [
            "applications:systemsettings.desktop",
            "applications:mintinstall-kde.desktop",
            "preferred://filemanager",
            "preferred://browser"
        ]);
        tasks.reloadConfig();
    });
});
EOF
    # A Mint-programok (üdvözlő, rendszerinfó) emblémája a mint-artwork csomagban van, ami a témákkal
    # együtt törlődik. Más mappába kerül, mint az eredeti, így nem ütközik vele.
    local icon icons="$dir/usr/share/icons/hicolor/scalable/places"
    mkdir -p "$icons"
    for icon in /usr/share/icons/hicolor/scalable/apps/linuxmint-logo*.svg; do
        if [ -e "$icon" ]; then cp -L "$icon" "$icons/"; fi
    done
    if [ ! -e "$icons/linuxmint-logo-ring-symbolic.svg" ]; then warn "Nem találom a Mint emblémáját."; fi
    chmod -R u=rwX,go=rX "$dir/usr/share/icons"
    add_wallpapers "$dir/usr/share/wallpapers"

    # A Kickoff Tabs widget a szkript végén, a jelölősor után van becsomagolva.
    local applet="$dir/usr/share/plasma/plasmoids/studio.hassel.kickofftabs"
    mkdir -p "$applet"
    sed '1,/^__KICKOFF_TABS__$/d' "$(readlink -f "$0")" | base64 -d | tar -xJ --no-same-owner -C "$applet"
    [ -f "$applet/metadata.json" ] || die "Hiányos a szkript: nincs benne a Kickoff widget. Töltsd le újra."
    find "$dir" -type d -exec chmod 755 {} +
}

# A Mint telepítője a másolás után egyetlen apt-paranccsal törli a "live" csomagokat. Ami közülük a
# KDE-nek kell (pl. a partíciókezelőnek az fdisk), azt ki kell venni a listából: különben az apt
# i386-os pótlékot telepítene, vagy a KDE egy részét is törölné.
filter_live_packages() {
    local file=$1 p list=() ok=() protect out bad
    while read -r p; do if installed "$p"; then list+=("$p"); fi; done < <(tr -s ' \t' '\n\n' < "$file" | sort -u)
    protect=$(printf '%s\n' "${keep[@]}" $KDE_REQUIRED | sort -u | comm -23 - <(printf '%s\n' "${list[@]%%:*}" | sort -u))
    harmful() {
        out=$(LC_ALL=C apt-get -s remove --purge "$@") || return 0
        if grep -q '^Inst ' <<< "$out"; then return 0; fi
        bad=$(awk '$1=="Remv"||$1=="Purg"{sub(/:.*/,"",$2); print $2}' <<< "$out" | grep -Fxf <(echo "$protect") || true)
        [ -n "$bad" ]
    }
    if harmful "${list[@]}"; then
        for p in "${list[@]}"; do
            if harmful "$p"; then warn "a telepítő nem törli, mert szükséges: $p"; else ok+=("$p"); fi
        done
        list=("${ok[@]}")
        if harmful "${list[@]}"; then die "A live csomagok listája a KDE-t is érintené, leálltam."; fi
    fi
    printf '%s\n' "${list[@]}" > "$file"
    echo "A telepítő ${#list[@]} live csomagot fog törölni."
}

# A megadott csomaglistából azok, amelyek a PURGE listára illenek.
purge_candidates() {
    local glob p
    set -f
    for glob in $PURGE; do
        # Telepített rendszeren a programok (böngésző, levelező) ebben tarthatják a mentett jelszavakat.
        if [ "${MODE:-iso}" = installed ] && [ "$glob" = gnome-keyring ]; then continue; fi
        while read -r p; do
            # shellcheck disable=SC2053
            if [[ $p == $glob ]]; then echo "$p"; fi
        done <<< "$1"
    done | sort -u
    set +f
}

convert_system() {
    export DEBIAN_FRONTEND=noninteractive LC_ALL=C.UTF-8
    local APT=(apt-get -y -q -o Dpkg::Options::=--force-confold)
    local p tmp
    [ -e /etc/linuxmint/info ] || die "Ez nem Linux Mint rendszer (nincs /etc/linuxmint/info)."

    say "Csomaglisták frissítése"
    apt-get update -q -o APT::Update::Error-Mode=any || die "Az apt update nem sikerült. Van internet?"

    # --- KDE telepítése
    local want=() missing=()
    for p in $KDE_REQUIRED; do if available "$p"; then want+=("$p"); else missing+=("$p"); fi; done
    [ ${#missing[@]} -eq 0 ] || die "Hiányzó csomagok a tárolóban: ${missing[*]}"
    for p in $KDE_OPTIONAL; do if available "$p"; then want+=("$p"); else warn "nem elérhető, kihagyva: $p"; fi; done

    say "KDE Plasma telepítése (${#want[@]} fő csomag és függőségeik)"
    tmp=$(mktemp -d)
    chmod 755 "$tmp"
    local depends; depends=$(printf '%s, ' "${want[@]}")
    build_metapackage "$tmp/pkg" "${depends%, }"
    dpkg-deb --root-owner-group -b "$tmp/pkg" "$tmp/mint-kde-desktop.deb" >/dev/null
    for p in sddm lightdm; do echo "$p shared/default-x-display-manager select sddm" | debconf-set-selections; done
    # Az ajánlott csomagok behoznák a Discovert, a snapd-t és az unattended-upgradest.
    "${APT[@]}" install --no-install-recommends "$tmp/mint-kde-desktop.deb"
    if installed libreoffice-core && available libreoffice-kf6; then
        "${APT[@]}" install --no-install-recommends libreoffice-kf6 libreoffice-style-breeze || warn "a LibreOffice KDE-s felülete kimaradt"
    fi
    # Ezzel egy korábban telepített KDE-s Mint is frissíthető: sudo apt install ./mint-kde-desktop.deb
    if [ "${MODE:-iso}" = iso ]; then cp "$tmp/mint-kde-desktop.deb" /root/; fi
    rm -rf "$tmp"

    # --- Cinnamon és a fölösleges csomagok eltávolítása
    say "Cinnamon, GTK-témák, ikoncsomagok és kettőződő programok eltávolítása"
    local keep=() purge=() purge_set all
    for p in $KEEP; do if installed "$p"; then keep+=("$p"); fi; done
    keep+=(mint-kde-desktop)
    all=$(dpkg-query -W -f='${db:Status-Abbrev} ${Package}\n' | awk '$1 ~ /^[ih]i/{print $2}' | sort -u)
    mapfile -t purge < <(purge_candidates "$all")
    [ ${#purge[@]} -gt 0 ] || { warn "Nincs mit eltávolítani."; return 0; }
    purge_set=$(printf '%s\n' "${purge[@]}" | sort -u)

    # Amit a Mint gyűjtőcsomagjai húztak be, és nem töröljük, az maradjon is meg.
    local metas; metas=$(grep -E '^(mint-meta-|cinnamon-desktop-environment$|cinnamon-core$)' <<< "$all" || true)
    if [ -n "$metas" ]; then
        # shellcheck disable=SC2086
        dpkg-query -W -f='${Depends}, ${Recommends}\n' $metas | tr ',|' '\n\n' \
            | sed 's/([^)]*)//; s/:any//; s/[[:space:]]//g' | sort -u | comm -12 - <(echo "$all") \
            | comm -23 - <(echo "$purge_set") | grep -v '^mint-meta-' \
            | xargs -r apt-mark manual >/dev/null
    fi
    apt-mark manual "${keep[@]}" >/dev/null

    # Próbafutás: elvinne-e valamit, amit meg akarunk tartani?
    mapfile -t purge <<< "$purge_set"
    if [ -n "$(would_remove purge "${purge[@]}" | in_keep)" ]; then
        local ok=() hit
        for p in "${purge[@]}"; do
            hit=$(would_remove purge "$p" | in_keep | tr '\n' ' ')
            if [ -n "$hit" ]; then warn "$p marad, mert szükséges ehhez: $hit"; else ok+=("$p"); fi
        done
        purge=("${ok[@]}")
        [ -z "$(would_remove purge "${purge[@]}" | in_keep)" ] || die "Az eltávolítás védett csomagot is érintene, leálltam."
    fi
    "${APT[@]}" purge "${purge[@]}"
    [ -z "$(would_remove autoremove | in_keep)" ] || die "Az autoremove védett csomagot is érintene, leálltam."
    "${APT[@]}" autoremove --purge

    # A Debian hátterei és arculata (desktop-base) nem kell. A maradék beállításfájljával együtt a
    # névjegy és az indítókép beállítása is elveszhet, ezért a csomagunk még egyszer elvégzi.
    dpkg --purge desktop-base 2>/dev/null || true
    dpkg-reconfigure -f noninteractive mint-kde-desktop

    # --- Bejelentkezőképernyő és alapértelmezett program
    echo /usr/bin/sddm > /etc/X11/default-display-manager
    ln -sf /usr/lib/systemd/system/sddm.service /etc/systemd/system/display-manager.service
    if [ "${MODE:-iso}" = iso ]; then
        mkdir -p /etc/lightdm
        printf '[Seat:*]\n#autologin-user=\n#greeter-hide-users=false\n' > /etc/lightdm/lightdm.conf
    fi
    update-alternatives --set x-terminal-emulator /usr/bin/konsole >/dev/null 2>&1 || true
    glib-compile-schemas /usr/share/glib-2.0/schemas 2>/dev/null || true

    # --- Klasszikus Kickoff az alapértelmezett panelen
    # A gyári panelsablon másolata a /usr/local alatt, ami elsőbbséget élvez. (Utólag, induláskor
    # kicserélni a menüt nem jó: attól a panel meg sem jelenik.)
    if [ "$KICKOFF_TABS" = 1 ]; then
        local tpl=plasma/layout-templates/org.kde.plasma.desktop.defaultPanel
        if grep -q '^panel.addWidget("org.kde.plasma.kickoff")' "/usr/share/$tpl/contents/layout.js" 2>/dev/null; then
            mkdir -p /usr/local/share/plasma/layout-templates
            cp -rT "/usr/share/$tpl" "/usr/local/share/$tpl"
            cat > /tmp/mint-kde-menu.js <<'EOF'
var menu = panel.addWidget("studio.hassel.kickofftabs")
menu.currentConfigGroup = ["General"]
menu.writeConfig("favorites", ["preferred://browser", "org.kde.dolphin.desktop", "mintinstall-kde.desktop", "systemsettings.desktop", "org.kde.konsole.desktop"])
menu.writeConfig("systemApplications", ["systemsettings.desktop", "org.kde.kinfocenter.desktop", "mintinstall-kde.desktop", "mintupdate-kde.desktop"])
EOF
            sed -i -e '/^panel.addWidget("org.kde.plasma.kickoff")/{r /tmp/mint-kde-menu.js' -e 'd}' "/usr/local/share/$tpl/contents/layout.js"
            rm -f /tmp/mint-kde-menu.js
        else
            warn "Az alap panelsablon megváltozott, a Plasma saját menüje marad. A klasszikus az Alternatívák között választható."
        fi
    fi

    # --- A LibreOffice Breeze-stílusú indítóikonjai
    # A régebbi Breeze-ben benne voltak ezek a lapos ikonok, az újabból kikerültek. Változatlanul a
    # breeze-icons 5.115-ből (LGPL-3.0-or-later). A /usr/local alatt nem ütköznek egyetlen csomaggal sem.
    mkdir -p /usr/local/share/icons
    base64 -d <<'EOF' | tar xJ --no-same-owner --no-overwrite-dir -C /usr/local/share/icons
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
EOF
    chmod -R a+rX /usr/local/share/icons

    # --- Ellenőrzés
    say "Ellenőrzés"
    for p in "${keep[@]}" $KDE_REQUIRED; do installed "$p" || die "Hiányzik az átalakítás után: $p"; done
    [ -z "$(dpkg --audit)" ] || die "Félig telepített csomagok maradtak (dpkg --audit)."
    apt-get check -q >/dev/null || die "Sérült függőségek maradtak."
    [ -e /usr/share/wayland-sessions/plasma.desktop ] || die "Nincs Plasma-munkamenet."
    if installed desktop-base; then die "A desktop-base csomag bent maradt."; fi
    grep -qx "EDITION=\"$EDITION\"" /etc/linuxmint/info || die "A kiadás neve nem íródott át."
    if [ -f /root/manifest-remove ]; then filter_live_packages /root/manifest-remove; fi
    echo "Megmaradt Mint-eszközök: $(printf '%s ' "${keep[@]}")"
    apt-get clean
}

# ================================================================== 2. rész: ISO

ensure_tools() {
    local t miss=0
    for t in unsquashfs mksquashfs xorriso curl; do command -v "$t" >/dev/null || miss=1; done
    [ $miss -eq 1 ] || return 0
    say "Hiányzó eszközök telepítése"
    if command -v apt-get >/dev/null; then apt-get update -q && apt-get install -y -q squashfs-tools xorriso curl
    elif command -v dnf >/dev/null; then dnf install -y squashfs-tools xorriso curl
    elif command -v pacman >/dev/null; then pacman -Sy --noconfirm squashfs-tools libisoburn curl
    else die "Telepítsd ezeket: squashfs-tools, xorriso, curl"; fi
}

ROOT="" WORK=""
unmount_all() {
    [ -n "$ROOT" ] || return 0
    local m
    for m in dev/pts dev/shm dev run sys proc; do
        if mountpoint -q "$ROOT/$m"; then umount "$ROOT/$m" 2>/dev/null || umount -l "$ROOT/$m"; fi
    done
}

check_iso() {
    local iso=$1 sums expected actual
    say "Az ISO ellenőrzőösszege"
    sums=$(curl -fsSL -m 30 "$MIRROR/sha256sum.txt" 2>/dev/null || true)
    expected=$(awk -v n="$ISO_NAME" '{sub(/^\*/,"",$2)} $2==n{print $1}' <<< "$sums")
    actual=$(sha256sum "$iso" | cut -d' ' -f1)
    if [ -n "$expected" ] && [ "$actual" = "$expected" ]; then echo "Egyezik a hivatalossal."
    elif [ "$(basename "$iso")" = "$ISO_NAME" ] && [ -n "$expected" ]; then
        die "Az ISO sérült vagy módosított (sha256: $actual). Töröld, és töltsd le újra."
    else warn "Nem tudtam összevetni a hivatalossal. sha256: $actual"; fi
}

build_iso() {
    local iso=${1:-} out=${2:-} self free
    self=$(readlink -f "$0")
    [ "$(uname -m)" = x86_64 ] || die "x86-64-es gép kell hozzá (ez: $(uname -m)). Apple Silicon Macen nem fut."
    ensure_tools

    local base=${WORKDIR:-$PWD}
    mkdir -p "$base"
    case "$(stat -f -c %T "$base")" in
        v9fs|9p|drvfs|fuseblk|msdos|exfat|vfat|ntfs*) die "A munkakönyvtár ($base) Windows-os meghajtón van. Indítsd a Linux saját mappájából: cd ~";;
    esac
    free=$(df -BG --output=avail "$base" | tail -1 | tr -dc 0-9)
    [ "$free" -ge "${MIN_FREE_GB:-25}" ] || die "Kb. 25 GB szabad hely kell itt: $base (most $free GB van)."

    if [ -z "$iso" ]; then
        iso="$base/$ISO_NAME"
        say "Linux Mint 27 letöltése (kb. 3 GB)"
        curl -fL -C - --retry 5 -o "$iso" "$MIRROR/$ISO_NAME" || [ -s "$iso" ] || die "A letöltés nem sikerült."
    fi
    [ -f "$iso" ] || die "Nincs ilyen fájl: $iso"
    iso=$(readlink -f "$iso")
    out=${out:-$base/linuxmint-kde-64bit.iso}
    [ "$(readlink -f "$out")" != "$iso" ] || die "A kimenet nem lehet ugyanaz, mint a bemenet."
    check_iso "$iso"

    local work; work=$(mktemp -d "$base/mint-kde-work.XXXXXX")
    ROOT="$work/root"
    WORK=$work
    trap 'unmount_all; warn "Félbeszakadt. Ez a munkakönyvtár törölhető: $WORK"' EXIT
    trap 'exit 130' INT TERM

    say "Az ISO kicsomagolása"
    mkdir "$work/iso"
    xorriso -osirrox on -indev "$iso" -extract /casper "$work/iso/casper" \
        2> "$work/xorriso.log" || { tail -5 "$work/xorriso.log" >&2; die "Az ISO nem olvasható."; }
    xorriso -osirrox on -indev "$iso" -extract /md5sum.txt "$work/iso/md5sum.txt" 2>/dev/null || warn "nincs md5sum.txt az ISO-n"
    chmod -R u+w "$work/iso"
    local sq="$work/iso/casper/filesystem.squashfs" comp
    [ -f "$sq" ] || die "Ismeretlen ISO-felépítés (nincs casper/filesystem.squashfs)."
    comp=$(unsquashfs -s "$sq" | awk '/^Compression/{print $2}')
    unsquashfs -no-progress -d "$ROOT" "$sq" >/dev/null
    rm "$sq"

    say "Átalakítás a kicsomagolt rendszerben"
    local had_lists=0 boot_before machine_id=""
    if compgen -G "$ROOT/var/lib/apt/lists/*Packages*" >/dev/null; then had_lists=1; fi
    boot_before=$(ls -A "$ROOT/boot")
    if [ -f "$ROOT/etc/machine-id" ]; then machine_id=$(cat "$ROOT/etc/machine-id"); fi
    mount -t proc proc "$ROOT/proc"
    mount -t sysfs sys "$ROOT/sys"
    mount --bind /dev "$ROOT/dev"
    mount -t devpts -o gid=5,mode=620 devpts "$ROOT/dev/pts"
    mount -t tmpfs tmpfs "$ROOT/run"
    if [ -e "$ROOT/etc/resolv.conf" ] || [ -L "$ROOT/etc/resolv.conf" ]; then mv "$ROOT/etc/resolv.conf" "$ROOT/etc/resolv.conf.mint-kde"; fi
    cat /etc/resolv.conf > "$ROOT/etc/resolv.conf"
    printf '#!/bin/sh\nexit 101\n' > "$ROOT/usr/sbin/policy-rc.d"
    chmod 755 "$ROOT/usr/sbin/policy-rc.d"
    cp "$self" "$ROOT/root/mint-kde.sh"
    local remove_list="$work/iso/casper/filesystem.manifest-remove"
    if [ -f "$remove_list" ]; then cp "$remove_list" "$ROOT/root/manifest-remove"; fi

    chroot "$ROOT" /usr/bin/env -i HOME=/root TERM="${TERM:-dumb}" PATH=/usr/sbin:/usr/bin:/sbin:/bin \
        http_proxy="${http_proxy:-}" https_proxy="${https_proxy:-}" bash /root/mint-kde.sh --inside-chroot

    if [ -f "$ROOT/root/manifest-remove" ]; then
        cat "$ROOT/root/manifest-remove" > "$remove_list"
        rm -f "$ROOT/root/manifest-remove"
    fi

    mv "$ROOT/root/mint-kde-desktop.deb" "$(dirname "$out")/mint-kde-desktop.deb"

    # --- takarítás a rendszerképben
    rm -f "$ROOT/root/mint-kde.sh" "$ROOT/usr/sbin/policy-rc.d" "$ROOT/etc/resolv.conf"
    if [ -e "$ROOT/etc/resolv.conf.mint-kde" ] || [ -L "$ROOT/etc/resolv.conf.mint-kde" ]; then mv "$ROOT/etc/resolv.conf.mint-kde" "$ROOT/etc/resolv.conf"; fi
    unmount_all
    if [ -f "$ROOT/etc/machine-id" ]; then
        if [ -n "$machine_id" ]; then echo "$machine_id" > "$ROOT/etc/machine-id"; else : > "$ROOT/etc/machine-id"; fi
    fi
    if [ $had_lists -eq 0 ]; then find "$ROOT/var/lib/apt/lists" -type f -delete; fi
    local f
    while read -r f; do [ -z "$f" ] || rm -f "${ROOT:?}/boot/$f"; done < <(comm -13 <(sort <<< "$boot_before") <(ls -A "$ROOT/boot" | sort))

    say "Csomaglisták frissítése az ISO-n"
    local casper="$work/iso/casper"
    chroot "$ROOT" dpkg-query -W --showformat='${Package} ${Version}\n' > "$casper/filesystem.manifest"
    if [ -f "$casper/filesystem.size" ]; then du -sx --block-size=1 "$ROOT" | cut -f1 > "$casper/filesystem.size"; fi

    say "Tömörítés ($comp) - ez a leghosszabb lépés"
    mksquashfs "$ROOT" "$sq" -comp "$comp" -b 1M -noappend -no-progress >/dev/null

    # --- md5sum.txt: a megváltozott fájlok sorai
    [ ! -f "$work/iso/md5sum.txt" ] || while read -r f; do
        local rel="./casper/${f#"$casper"/}" sum
        sum=$(md5sum "$f" | cut -d' ' -f1)
        sed -i -E "s|^[0-9a-f]{32}( [ *])$rel\$|$sum\1$rel|" "$work/iso/md5sum.txt"
    done < <(find "$casper" -maxdepth 1 -type f)

    say "A kiadás neve az indítómenükben"
    local boot
    for boot in boot/grub/grub.cfg boot/grub/loopback.cfg isolinux/live.cfg isolinux/menu.cfg; do
        mkdir -p "$work/iso/$(dirname "$boot")"
        xorriso -osirrox on -indev "$iso" -extract "/$boot" "$work/iso/$boot" 2>/dev/null || continue
        chmod u+w "$work/iso/$boot"
        if ! grep -q Cinnamon "$work/iso/$boot"; then rm -f "$work/iso/$boot"; continue; fi
        sed -i "s/Cinnamon/$EDITION/g" "$work/iso/$boot"
        if [ -f "$work/iso/md5sum.txt" ]; then
            sum=$(md5sum "$work/iso/$boot" | cut -d' ' -f1)
            sed -i -E "s|^[0-9a-f]{32}( [ *])\./$boot\$|$sum\1./$boot|" "$work/iso/md5sum.txt"
        fi
        echo "$boot"
    done

    say "Az új ISO összeállítása"
    [ ! -f "$out" ] || mv "$out" "$out.regi"
    local maps=() uuid=() stamp volid
    for f in filesystem.squashfs filesystem.manifest filesystem.manifest-remove filesystem.size; do
        if [ -f "$casper/$f" ]; then maps+=(-map "$casper/$f" "/casper/$f"); fi
    done
    for boot in boot/grub/grub.cfg boot/grub/loopback.cfg isolinux/live.cfg isolinux/menu.cfg; do
        if [ -f "$work/iso/$boot" ]; then maps+=(-map "$work/iso/$boot" "/$boot"); fi
    done
    if [ -f "$work/iso/md5sum.txt" ]; then maps+=(-map "$work/iso/md5sum.txt" /md5sum.txt); fi
    # Az eredeti kötetazonosító megmarad, mert a rendszerbetöltő kereshet rá.
    stamp=$(dd if="$iso" bs=1 skip=$((32768 + 830)) count=16 status=none | tr -dc 0-9)
    if [ ${#stamp} -eq 16 ]; then uuid=(-volume_date uuid "$stamp"); fi
    volid=$(dd if="$iso" bs=1 skip=$((32768 + 40)) count=32 status=none | sed 's/ *$//; s/Cinnamon/KDE Plasma/')
    # A "replay" az eredeti BIOS- és UEFI-indítást (a Secure Bootos aláírt betöltővel együtt) viszi tovább.
    xorriso -indev "$iso" -outdev "$out" -boot_image any replay -volid "${volid:0:32}" "${uuid[@]}" "${maps[@]}" \
        2> "$work/xorriso.log" || { tail -15 "$work/xorriso.log" >&2; die "Az ISO összeállítása nem sikerült."; }

    trap - EXIT INT TERM
    # Csak a saját, frissen létrehozott munkakönyvtárat töröljük, és csak ha semmi nincs alá csatolva.
    if [ "${KEEP_WORK:-0}" = 1 ] || grep -q " $work/" /proc/mounts; then warn "A munkakönyvtár megmaradt: $work"
    else rm -rf --one-file-system "$work"; fi
    if [ -n "${SUDO_UID:-}" ]; then chown "$SUDO_UID:${SUDO_GID:-$SUDO_UID}" "$out" "$iso" 2>/dev/null || true; fi
    if [ -n "${SUDO_UID:-}" ]; then chown "$SUDO_UID" "$(dirname "$out")/mint-kde-desktop.deb" || true; fi
    say "Kész: $out ($(du -h "$out" | cut -f1))"
    sha256sum "$out"
}

# ================================================================== 3. rész: telepített rendszer

convert_installed() {
    local self free all answer unit=mint-kde-convert log=/var/log/mint-kde.log client
    MODE=installed
    self=$(readlink -f "$0")
    grep -qx 'RELEASE=27' /etc/linuxmint/info 2>/dev/null || die "Ez csak Linux Mint 27-en próbált, itt nem indulok el."
    [ ! -d /run/live ] && ! grep -q 'boot=casper' /proc/cmdline || die "Ez egy pendrive-ról futó rendszer, nem telepített."
    if systemctl is-active -q "$unit"; then die "Az átalakítás már fut. Napló: $log"; fi
    free=$(df -BM --output=avail / | tail -1 | tr -dc 0-9)
    [ "$free" -ge 6000 ] || die "Legalább 6 GB szabad hely kell (most $free MB van)."

    all=$(dpkg-query -W -f='${db:Status-Abbrev} ${Package}\n' | awk '$1 ~ /^[ih]i/{print $2}' | sort -u)
    say "Ezek a csomagok el lesznek távolítva"
    purge_candidates "$all" | tr '\n' ' ' | fold -s -w 100
    printf '\n\nA helyükre a KDE Plasma és a KDE programjai kerülnek. A saját fájljaid megmaradnak.\n'
    printf 'Előtte készíts pillanatképet a Timeshifttel: az a visszaút, ha valami nem tetszik.\n'
    if [ "$1" != --yes ]; then
        printf 'Mehet? Írd be, hogy igen: '
        read -r answer || answer=""
        [ "$answer" = igen ] || die "Nem történt semmi."
    fi

    # Külön szolgáltatásként fut, így akkor is végigmegy, ha közben a Cinnamon vagy a terminál bezárul.
    : > "$log"
    systemd-run --quiet --wait --collect --unit="$unit" --service-type=exec \
        -p StandardOutput="append:$log" -p StandardError="append:$log" -E HOME=/root -E TERM=dumb \
        -E http_proxy="${http_proxy:-}" -E https_proxy="${https_proxy:-}" \
        systemd-inhibit --what=sleep:idle:shutdown --who=mint-kde --why="KDE Plasma telepítése" \
        bash "$self" --installed-service &
    client=$!
    tail -n +1 -f --pid="$client" "$log" || true
    wait "$client" || die "Az átalakítás hibával leállt. Napló: $log"
}

# ================================================================== indítás

[ "$(id -u)" -eq 0 ] || die "Rendszergazdaként indítsd: sudo bash $0 $*"
case "${1:-}" in
    --inside-chroot) MODE=iso convert_system ;;
    --installed) convert_installed "${2:-}" ;;
    --installed-service)
        [ ! -e /usr/sbin/policy-rc.d ] || die "Már van /usr/sbin/policy-rc.d a gépen, nem írom felül."
        trap 'rm -f /usr/sbin/policy-rc.d' EXIT
        # Csomagcsere közben ne álljon le a futó munkamenet és a hálózat.
        printf '#!/bin/sh\nexit 101\n' > /usr/sbin/policy-rc.d
        chmod 755 /usr/sbin/policy-rc.d
        MODE=installed convert_system
        say "Kész. Indítsd újra a gépet, és a KDE Plasma fogad." ;;
    -h|--help) sed -n '3,15p' "$0" | sed 's/^# \{0,1\}//' ;;
    -*) die "Ismeretlen kapcsoló: $1" ;;
    *) build_iso "$@" ;;
esac
exit 0

__KICKOFF_TABS__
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
Aaz9AoCgGjwHdgWxxGf7AgAAAAAEWVo=
