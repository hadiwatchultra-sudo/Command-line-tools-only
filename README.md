# Open-World Driving

A procedural open-world starter: seeded terrain and roads in streamed chunks, buildings and vegetation, weather, on-foot movement and an enterable physics car. Everything is generated from Godot primitives and project code, with no external assets.

## What's inside

- Seeded procedural terrain: by default 1152 x 1152 m in 36 chunks that render and collide on their own, up to 10 x 10 chunks or 2560 x 2560 m.
- A terrain-aware through road with four collision-backed T-junction branches, four level districts, 64 enterable house shells and four parkour spots.
- First- and third-person movement on foot with sprint, jump and mantle.
- An enterable four-wheel physics car with SPORT, CHILL or fully editable handling: mass, suspension, power, grip, drive split, traction control.
- Weather that cycles clear, overcast, rain and fog, with fog, sky and light changing together.
- Desktop controls plus a multi-touch Android layout, and a world settings panel to tweak and regenerate.

## Controls

| Action | Input |
|---|---|
| Move or drive | W, A, S, D |
| Look around on foot | Mouse |
| Sprint | Shift |
| Jump on foot / handbrake and drift in the car | Space |
| Switch first/third person or cockpit/chase camera | V |
| Enter or exit the car | E |
| Reset the controlled actor | R |
| Show or hide the world parameter panel | F1 |
| Cycle clear, overcast, rain and fog | F2 |
| Pause menu (Resume, world settings, Quit) | Esc |
| Capture the mouse after closing menus | Left click |

On Android the game locks to landscape. On foot you get a left virtual stick, a right-side look drag and action buttons, all usable at the same time. In the car the stick becomes separate `BRAKE` / `GAS` buttons on the left and `LEFT` / `RIGHT` steering on the right. Android Back opens or closes the pause flow.

The world panel exposes seed, terrain feature scale, hill and mountain heights, mountain coverage, landmark scale, road width, maximum grade, earthwork width, branch count, plot size and decoration count. Press **Regenerate** to apply values or **Random Seed** for a new world.

## Customize it

- World generation: `scripts/world_generator.gd`
- Player movement and cameras: `scripts/movement_player.gd`
- Vehicle handling and appearance: `scripts/arcade_car.gd`
- Enter/exit flow and startup menus: `scripts/movement_lab.gd`
- Weather: `scripts/weather_system.gd`
- Desktop and mobile controls: `scripts/mobile_controls.gd`

The world is finite and regenerated from a seed. Persistence, traffic, missions, combat, interiors, streaming and multiplayer are left for the game you build on top.

## License

MIT, see [LICENSE](LICENSE).
