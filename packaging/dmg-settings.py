# dmgbuild settings for build/Nib.dmg. scripts/package.sh passes:
#   -D app=<path to Nib.app> -D background=<path to background.tiff>
import os

app = defines["app"]  # noqa: F821 (provided by dmgbuild)
background = defines["background"]  # noqa: F821

icon = os.path.join(app, "Contents/Resources/AppIcon.icns")
format = "ULFO"
filesystem = "APFS"
files = [app]
symlinks = {"Applications": "/Applications"}
hide_extensions = ["Nib.app"]

# Window: 660×400 content area; icon centers match Sources/Nib/DMGBackground.swift.
window_rect = ((200, 120), (660, 400))
default_view = "icon-view"
show_status_bar = False
show_tab_view = False
show_toolbar = False
show_pathbar = False
show_sidebar = False
icon_size = 112
text_size = 13
icon_locations = {
    os.path.basename(app): (180, 205),
    "Applications": (480, 205),
}
