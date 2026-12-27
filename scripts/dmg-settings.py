# dmgbuild layout for the CahVeil DMG: one centred app icon over a light,
# glowing background ("Double-click CahVeil to open"). Paths come in as defines
# from scripts/build-dmg.sh: -D app=... -D background=...
import os.path

application = defines["app"]  # noqa: F821 (provided by dmgbuild)
appname = os.path.basename(application)

format = "UDZO"
filesystem = "HFS+"
files = [application]
symlinks = {}  # no Applications link: CahVeil installs itself when opened
hide_extension = [appname]

background = defines["background"]  # noqa: F821; background@2x.png beside it is used on Retina
# Taller than the 640x400 art: the title bar and any path/status bar take room,
# and the art is white at the bottom so spare space blends in.
window_rect = ((200, 160), (640, 470))
default_view = "icon-view"
show_status_bar = False
show_tab_view = False
show_toolbar = False
show_pathbar = False
show_sidebar = False
icon_size = 128
text_size = 13
# dmgbuild stores the art as a hidden file. Below the window's edge, it stays out of
# sight even when Finder shows hidden files.
icon_locations = {appname: (320, 138), ".background.tiff": (320, 900)}
