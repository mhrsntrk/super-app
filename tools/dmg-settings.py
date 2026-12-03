# dmgbuild layout for the Super App install window (see tools/make-dmg-background.swift).
# Used by release.sh: dmgbuild -s tools/dmg-settings.py -D app=... -D background=... "Super App" out.dmg
app = defines["app"]
files = [app]
symlinks = {"Applications": "/Applications"}
icon = app + "/Contents/Resources/AppIcon.icns"   # volume icon
background = defines["background"]

format = "UDZO"
filesystem = "HFS+"

window_rect = ((200, 140), (640, 428))
default_view = "icon-view"
show_status_bar = False
show_tab_view = False
show_toolbar = False
show_pathbar = False
show_sidebar = False
show_icon_preview = False

arrange_by = None
icon_size = 112
text_size = 13
icon_locations = {
    "Super App.app": (170, 196),
    "Applications": (470, 196),
}
hide_extension = ["Super App.app"]
