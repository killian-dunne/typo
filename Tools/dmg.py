# Settings for dmgbuild. Tools/release.sh passes the app.
import os.path

app = defines["app"]
name = os.path.basename(app)
files = [app]
symlinks = {"Applications": "/Applications"}
icon = os.path.join(app, "Contents/Resources/AppIcon.icns")
background = defines["background"]
icon_locations = {name: (150, 150), "Applications": (410, 150)}
window_rect = ((200, 200), (560, 340))
default_view = "icon-view"
icon_size = 104
text_size = 13
show_toolbar = show_status_bar = show_tab_view = show_pathbar = show_sidebar = False
format = "UDZO"
