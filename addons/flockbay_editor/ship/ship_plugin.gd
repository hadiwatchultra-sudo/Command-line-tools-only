@tool
extends "../screen_page.gd"
## Publishing Tools (Ship in source): the game's launch and publishing work,
## across the editor's main area beside the docked chat. The page draws its
## tabs (Launch plan, Market, Steam page, Website, Video studio, Social posts,
## Ads, Playtests), Export, and which of them this account has.
##
## The app shows it here with `showShip {section, item}` while the game's chat
## is in the dock: the screen comes to the front and the page is told which
## section, and which thing of it, to open on (`shipAsked`).


func _screen_name() -> String:
	return FB_TEXT.SHIP


func _screen_id() -> String:
	return "ship"


## Lucide's Rocket, as the app's Ship carries it.
func _icon_path() -> String:
	return "icons/rocket.svg"


func _on_app_message(what: String, body: Dictionary) -> void:
	if what != "showShip":
		return
	var asked := {}
	var section: Variant = body.get("section")
	if section is String and section != "":
		asked["section"] = section
	var item: Variant = body.get("item")
	if item is String and item != "":
		asked["item"] = item
	post_when_loaded(JSON.stringify({"shipAsked": asked}))
	show_screen()
