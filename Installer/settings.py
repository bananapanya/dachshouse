# dmgbuild settings for the installer window, run by release.sh. dmgbuild writes the window's
# .DS_Store itself: Finder on recent macOS drops the icon size, arrangement and background that an
# AppleScript sets. The icon positions must match Installer/background.swift.
import os.path

app = defines['app']
here = os.path.dirname(os.path.abspath(defines['settings']))

format = 'UDZO'
files = [app]
symlinks = {'Applications': '/Applications'}
icon = os.path.join(here, '..', 'Resources', 'DachsHouse.icns')
background = os.path.join(here, 'background.tiff')

# The bounds include the title bar and the status bar Finder now always shows; the background is 660x400 points.
window_rect = ((200, 120), (660, 462))
default_view = 'icon-view'
show_status_bar = False
show_tab_view = False
show_toolbar = False
show_pathbar = False
show_sidebar = False
icon_size = 128
text_size = 13
arrange_by = None
icon_locations = {os.path.basename(app): (170, 200), 'Applications': (490, 200)}
