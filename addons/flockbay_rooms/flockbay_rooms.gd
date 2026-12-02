## FlockbayRooms — the session seam every Flockbay project ships with.
##
## The session itself is native (`FlockbayRoomsNative`, in the app's extension):
## Steam lobby, local two-window pipe, the version check before a join, the
## room report and the overlay all live there. This file exists so
## `[autoload] FlockbayRooms="*res://addons/flockbay_rooms/flockbay_rooms.gd"`
## keeps naming a file, which is what an autoload has to name. Nothing here is
## worth copying, on purpose.
extends FlockbayRoomsNative
