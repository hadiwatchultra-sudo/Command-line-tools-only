extends Node
## Writes `.flockbay/thumbnail.png` so the project card can show the game
## instead of a folder glyph.
##
## An autoload, mounted into every project the app runs, beside the rooms
## autoload. An exported game carries neither the script nor its autoload:
## the card is the app's, not the game's. It photographs what the creator is
## looking at twice: a few seconds in, while the window is fresh and in front,
## and when the window is closed.
##
## The picture is read back through the viewport's own texture, the same way
## `harness.gd` takes its shots, and it must be read AFTER a frame has been
## drawn — `RenderingServer.frame_post_draw` is that moment. Reading it any
## earlier hands back an empty image on a window that has not painted yet,
## which is also what an occluded window gives you
## (`documentation/21-testing-what-a-creator-actually-sees.md`).
##
## Only that read is on the main thread. Cropping, shrinking and the PNG
## encode run on the worker pool, so taking the shot does not stall the
## game's frame. The shot on close is taken where the close is asked: no
## frame is drawn after it, so it is read and written there and then.
##
## 560x350 is twice the card's 280x175 at 16:10, so the card stays sharp on a
## HiDPI screen without carrying a screen-sized PNG in every project folder.
## The write is atomic: a partial file next to it, then a rename, so a card
## reading while the game writes never sees half a picture.

const TARGET_WIDTH := 560
const TARGET_HEIGHT := 350
const FIRST_SHOT_SECONDS := 3.0

var _timer := 0.0
var _first_done := false
var _closing_done := false
## The worker pool's id for the shot being written, or -1.
var _task := -1


func _ready() -> void:
	# The app does not boot the game's own scene: it boots the arranger, which
	# pauses the tree and leaves it paused for as long as the creator is in it.
	# An autoload inherits that pause, so `_process` below is never called and
	# the game is never photographed — measured on an installed
	# Windows build, where a ten-minute session wrote no picture at all while
	# the same project run straight from the engine wrote one in three seconds.
	#
	# A paused game still draws, and a photograph of what the creator is looking
	# at is the point, so this node runs whatever the tree is doing.
	process_mode = Node.PROCESS_MODE_ALWAYS


func _process(delta: float) -> void:
	if _task != -1:
		if WorkerThreadPool.is_task_completed(_task):
			_finish_task()
			set_process(false)
		return
	if _first_done:
		return
	_timer += delta
	if _timer < FIRST_SHOT_SECONDS:
		return
	_first_done = true
	_shoot_after_this_frame()


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST and not _closing_done:
		_closing_done = true
		_finish_task()
		var image := _drawn_image()
		if image != null:
			_frame_and_save(image, _thumbnail_directory())
	elif what == NOTIFICATION_EXIT_TREE:
		_finish_task()


func _shoot_after_this_frame() -> void:
	await RenderingServer.frame_post_draw
	if _closing_done or _task != -1:
		return
	var image := _drawn_image()
	if image == null:
		set_process(false)
		return
	_task = WorkerThreadPool.add_task(
		_frame_and_save.bind(image, _thumbnail_directory()), false, "flockbay_thumbnail")


## Every task added to the pool is waited for once, which frees what it holds.
func _finish_task() -> void:
	if _task == -1:
		return
	WorkerThreadPool.wait_for_task_completion(_task)
	_task = -1


## The drawn frame, read back from the viewport. Null when there is nothing
## drawn to read.
func _drawn_image() -> Image:
	var viewport := get_viewport()
	if viewport == null:
		return null
	var texture := viewport.get_texture()
	if texture == null:
		return null
	var image := texture.get_image()
	if image == null or image.is_empty():
		return null
	if image.get_width() <= 0 or image.get_height() <= 0:
		return null
	return image


func _thumbnail_directory() -> String:
	return ProjectSettings.globalize_path("res://.flockbay")


## Crops the frame to 16:10 about its centre, brings it to the card's size and
## writes it. Halving while the frame is at least twice the card, then one
## bilinear resize, reads every pixel the way a box filter does at a fraction
## of a Lanczos resize's cost. Runs on the worker pool, or on the main thread
## for the shot on close.
static func _frame_and_save(image: Image, directory: String) -> void:
	var width := image.get_width()
	var height := image.get_height()
	var cropped_height := int(round(float(width) * float(TARGET_HEIGHT) / float(TARGET_WIDTH)))
	if cropped_height <= height:
		image = image.get_region(Rect2i(0, (height - cropped_height) / 2, width, cropped_height))
	else:
		var cropped_width := int(round(float(height) * float(TARGET_WIDTH) / float(TARGET_HEIGHT)))
		image = image.get_region(Rect2i((width - cropped_width) / 2, 0, cropped_width, height))
	while image.get_width() >= TARGET_WIDTH * 2 and image.get_height() >= TARGET_HEIGHT * 2:
		image.shrink_x2()
	image.resize(TARGET_WIDTH, TARGET_HEIGHT, Image.INTERPOLATE_BILINEAR)
	if DirAccess.make_dir_recursive_absolute(directory) != OK:
		return
	var partial := directory.path_join("thumbnail.partial.png")
	if image.save_png(partial) != OK:
		return
	# Rename over the old picture. `rename_absolute` replaces on both platforms
	# we ship; a failure leaves the previous picture standing, which is the
	# right outcome — a card showing yesterday's game beats a card showing half
	# of today's.
	if DirAccess.rename_absolute(partial, directory.path_join("thumbnail.png")) != OK:
		DirAccess.remove_absolute(partial)
