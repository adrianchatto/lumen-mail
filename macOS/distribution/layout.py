import os
format = "UDZO"
filesystem = "HFS+"
size = "110M"
files = [os.path.abspath("Lumen Mail.app")]
symlinks = {"Applications":"/Applications"}
icon_locations = {"Lumen Mail.app":(173,215), "Applications":(507,215)}
icon = os.path.abspath("Lumen Mail.app/Contents/Resources/Lumen.icns")
background = os.path.abspath("Install.png")
window_rect = ((150,140),(680,410))
icon_size=106
text_size=14
show_toolbar=False
show_sidebar=False
show_status_bar=False
show_pathbar=False
hide_extensions=[]

