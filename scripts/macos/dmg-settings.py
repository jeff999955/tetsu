# dmgbuild settings for the Tetsu DMG: the app beside an Applications shortcut over a background
# that says to drag one onto the other. dmgbuild writes the window layout itself, so unlike
# create-dmg it needs no Finder scripting and works on headless CI runners.
# Pass -D app=<path to Tetsu.app> -D background=<background.tiff>
import os.path

app = defines["app"]
app_name = os.path.basename(app)

format = "UDZO"
files = [app]
symlinks = {"Applications": "/Applications"}
icon = os.path.join(app, "Contents", "Resources", "AppIcon.icns")

background = defines["background"]
# 470 high, not 400: Finder on macOS 27 always shows the toolbar (show_toolbar is ignored),
# and the title bar plus toolbar take about 70 points. The 660 x 400 background must fit below.
window_rect = ((200, 120), (660, 470))
show_status_bar = False
show_tab_view = False
show_toolbar = False
show_pathbar = False
show_sidebar = False
default_view = "icon-view"
icon_size = 128
text_size = 13
icon_locations = {
    app_name: (180, 190),
    "Applications": (480, 190),
}
