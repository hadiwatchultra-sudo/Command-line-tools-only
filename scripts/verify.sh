#!/usr/bin/env bash
set -euo pipefail

game_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
godot_bin="${GODOT_BIN:-godot}"

if [[ "$godot_bin" == */* ]]; then
  if [[ ! -x "$godot_bin" ]]; then
    echo "GODOT_BIN is not executable: $godot_bin" >&2
    exit 1
  fi
elif ! command -v "$godot_bin" >/dev/null 2>&1; then
  echo "Set GODOT_BIN to a Godot executable." >&2
  exit 1
fi

tests=(
  verify_world.gd
  verify_movement.gd
  verify_requested_regressions.gd
  verify_vehicle_customization.gd
  verify_high_speed_steering.gd
  verify_mobile_controls.gd
  verify_weather.gd
)

for test_script in "${tests[@]}"; do
  if [[ "$test_script" == "verify_world.gd" ]]; then
    # This test reads back MultiMesh transforms. Godot's headless dummy renderer
    # intentionally returns identity transforms, so it needs a real renderer.
    "$godot_bin" --path "$game_root" --script "res://tests/$test_script"
  else
    "$godot_bin" --headless --path "$game_root" --script "res://tests/$test_script"
  fi
done
