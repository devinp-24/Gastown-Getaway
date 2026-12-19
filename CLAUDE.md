# Gastown Getaway: notes for Claude Code

A Godot 4.8 (GDScript) arcade city racer set in Vancouver that aims to feel as close as
possible to Midtown Madness (1999). Read `docs/DESIGN.md` first: it has the feature checklist, the roadmap and
the content rule.

## Hard rules
- No names, logos, models, textures, sounds or music from Midtown Madness or real car
  brands. Recreate mechanics only. Cars get made-up names.
- Must run well on a 2019 Intel MacBook Air (Intel UHD 617). Keep the **Compatibility
  renderer** (OpenGL). Merge static geometry into a few meshes. Use MultiMesh for repeated
  props. Avoid per-frame allocations in hot loops.
- Must export to both macOS (universal) and Windows. Avoid platform-specific code.

## Conventions
- GDScript with static types (`var x := 1.0`, typed function signatures). Tabs for indents.
- Tunable numbers go in `@export` vars or `.tres` resources (see `cars/`), not inline constants.
- Input actions are registered in `scripts/game_input.gd`. Add new actions there, with both
  keyboard and gamepad bindings.
- Placeholder art is built in code (boxes, SurfaceTool). That's fine until a real art pass.
- Units: metres and seconds internally; MPH only on the HUD, like the original.

## Testing
- `godot --headless --path . --import` must print no script errors.
- `godot --headless --path . -- --autotest` must end with `AUTOTEST PASSED`. Extend
  `_autotest()` in `scripts/main.gd` whenever you add gameplay.
- To check visuals: `godot --path . -- --screenshot=/tmp/shot.png --view=0 --car=0`.
