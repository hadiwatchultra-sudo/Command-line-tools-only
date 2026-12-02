# Open-World Driving

This Godot 4 project started from Flockbay's Open-World Driving template (https://flockbay.com). A seeded procedural world of terrain and roads to explore on foot, with a physics car you can get into.

A complete GDScript-only open-world starter.

## Entry

res://main.tscn. scripts/world_generator.gd creates the finite seeded terrain, chunks, through-road and T-junction network, four level districts, enterable house shells, parkour plots, vegetation and landmark mountain. scripts/movement_player.gd owns the on-foot CharacterBody3D, first/third-person cameras, sprint, jump and mantle. scripts/arcade_car.gd owns the four-wheel RigidBody3D vehicle, suspension, drive profiles, recovery and parking behavior. scripts/movement_lab.gd wires startup generation settings, player/car spawning, E enter/exit, V cameras, reset and pause. scripts/weather_system.gd cycles clear, overcast, rain and fog. scripts/mobile_controls.gd owns the multi-touch on-foot and driving layouts. The visuals intentionally use Godot primitives so the project is safe to redistribute and easy to reskin. Customize the world constants, vehicle profiles and one focused gameplay loop; do not replace the complete generator/controller spine before verifying the requested game.

## Run and test it

Run and test this game with Flockbay's MCP tools, not a Godot from your shell: a Godot on your PATH is not this game's engine, and Flockbay's add-ons fail to load in it. The Flockbay app serves the tools; to connect an agent of your own, see https://flockbay.com/docs/connect-your-own-agent/.

- `flockbay_play` runs the game in the app's Game screen. `flockbay_game_input` sends it input events, and `flockbay_game_screenshot` captures its viewport.
- `flockbay_run_headless` runs a scene (`{scene, seconds}`) or a script (`{script, seconds}`) headless and returns its exit code, output and errors.
- `flockbay_script_errors` checks every script for parse errors.

## The plan

GAME-BRIEF.md, once the developer has approved a brief, holds it. Build against it.
