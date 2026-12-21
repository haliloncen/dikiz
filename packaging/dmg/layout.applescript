-- Lays out the DMG's Finder window (make-dmg.sh --layout finder: real releases on the CI runner; never on a Mac someone
-- is using, it opens a Finder window). Adapted from Zembil (preview/packaging/dmg/layout.applescript).
-- The window is 660 x 400 pt with background.tiff; Dikiz.app on the left, Applications on the right, 128 pt icons.
-- Usage: osascript layout.applescript <volume name> <app file name>
on run argv
	set volumeName to item 1 of argv
	set appName to item 2 of argv
	tell application "Finder"
		tell disk volumeName
			open
			set current view of container window to icon view
			set toolbar visible of container window to false
			set statusbar visible of container window to false
			set the bounds of container window to {200, 120, 860, 548}
			set viewOptions to the icon view options of container window
			set arrangement of viewOptions to not arranged
			set icon size of viewOptions to 128
			set text size of viewOptions to 13
			set background picture of viewOptions to file ".background:background.tiff"
			set position of item appName of container window to {165, 190}
			set position of item "Applications" of container window to {495, 190}
			close
			open
			update without registering applications
			delay 1
			close
		end tell
	end tell
end run
