# Perf Probe for HOOD

Perf Probe shows where frame time goes and scans mod source for work that could move to the GPU. It can generate a separate, local HOOD patch when it recognizes a supported visual loop. It discovers mods through the game and Steam Workshop.

## Base game performance

Perf Probe creates a separate **Perf Probe Base Game** entry for HOOD 0.14.38. Enable it from the Mods menu, accept the game's prompt, and restart. It works independently of **Perf Probe GPU Offload**.

- Distant, calm ambient pedestrians use a lower animation update rate. NPC AI, replication, and population limits use the original game rules.
- Nearest-player checks use one distance calculation after selecting a candidate, and traffic sensors reuse their ray-query objects.
- Day and night skip redundant sun and sky updates. Weather reuses its roof ray, and the stock rain shader skips motion and geometry calculations for streaks that would be hidden.

Disable **Perf Probe Base Game** and restart to restore the stock behavior. HOOD classifies the companion as a gameplay mod because it patches game scripts.

## Install

1. Copy the `perf_probe` folder into HOOD's `mods` folder. Keep `mod.json`, `probe.gd`, `scan/` and `gpu/` together.
2. Enable **Perf Probe** in HOOD's Mods menu. Accept the game's code-mod prompt when it appears, then restart.
3. Check the overlay or look for `[Probe GPU scan]` in the log. When the report lists generated patches, enable **Perf Probe GPU Offload** in the Mods menu, approve it and restart again.

Disable **Perf Probe GPU Offload** and restart to revert the generated changes. The companion uses HOOD's script patch system and is classified as a gameplay mod by the game. Multiplayer can require matching mod lists.

## What can move to the GPU?

| Recognized pattern | What moves |
|---|---|
| MultiMesh sine-wave animation | A vertex shader moves decorative instances while the CPU supplies the shared time. |
| Staggered two-direction shader cycle | A vertex shader computes both visual phases from one periodic clock update and a fixed offset per material. The existing game logic keeps using its CPU phase calculation. |
| Parabolic tube built with ImmediateMesh | A vertex shader shapes a reusable tube mesh from two endpoints and the sag. Better Movement's grapple rope uses this pattern. |
| Procedural HDR panorama | A sky shader evaluates the original pixel formula for a static lighting panorama. Reshape Jewelers uses this pattern in its watch preview. |
| Cosmetic one-shot particles | A GPU emitter simulates particles while the original script controls when the effect starts and stops. |
| RGBA8 image edits and procedural textures | On RenderingDevice renderers, compute shaders run supported tint, regional recolor, radial sprite, sector-and-ring, and icon outline loops. The result returns as the original kind of image or texture. |

Rules match code structure and validate the inputs before enabling the GPU path. Additional findings, such as CPU pixel loops and repeated mesh construction, are listed as candidates for manual review. Candidate ranking uses source-level frame-callback reachability. Frame timings are engine-wide measurements and the scan cannot attribute that time to a particular script.

## Local files

These paths are relative to `%APPDATA%/Godot/app_userdata/HOOD` on Windows.

| Path | Contents |
|---|---|
| `perf_probe_gpu_candidates.json` | Workshop downloads, per-mod scan counts, candidate functions and lines, match or review reasons, and companion status |
| `mods/perf_probe_gpu_generated/mod.json` | HOOD's generated companion manifest, created when a running mod matches |

Perf Probe also checks the game's Steam library under `steamapps/workshop/content/5165390`. It refreshes the downloaded-mod list in the background. Downloaded mods with a supported pattern can appear under pending matches. Enable the target mod in HOOD before Perf Probe generates its patch. Missing or compiled-only source can limit a scan.

## Code layout

```text
perf_probe/
├── mod.json
├── probe.gd                   # Overlay and frame diagnostics
├── base_game/                 # Stock HOOD patch manifest and runtime helpers
├── scan/
│   ├── scanner.gd             # Worker, reports, and rule dispatch
│   ├── source_catalog.gd      # Local mod and Workshop source discovery
│   ├── append_targets.gd      # Resolve fragments appended to game scripts
│   ├── candidates.gd         # Source heuristics and callback reachability
│   ├── bob_rule.gd           # MultiMesh animation matcher
│   ├── cycle_rule.gd         # Staggered shader cycle matcher
│   ├── panorama_rule.gd      # Pure scalar HDR panorama matcher
│   ├── particle_rule.gd      # One-shot emitter and lifecycle matcher
│   ├── image_rule.gd         # Exact matches for RGBA8 pixel loops
│   ├── rope_rule.gd          # Parabolic tube matcher
│   └── patch_output.gd       # Local manifest generation
└── gpu/
    ├── bob.gd                # MultiMesh runtime checks and setup
    ├── cycle.gd              # Shared clock and shader setup
    ├── mod_version.gd        # Loaded version guard
    ├── panorama.gd           # Procedural sky shader and fallback
    ├── particles.gd          # GPU emitter conversion and bounds
    ├── image_compute.gd      # Bounded compute submission and readback
    ├── image_kernel.gd       # Compute shader for image operations
    ├── rope.gd               # Reusable tube mesh and runtime fallback
    ├── parabolic_tube.gdshader # Tube vertex deformation
    └── sine_bob.gdshader     # MultiMesh vertex animation
```

See the [contribution guide](CONTRIBUTING.md) for bug reports, pull requests, and testing new GPU rules.

## Verified in HOOD

The cycle rule automatically matched Better Roads 1.4.0. In an isolated HOOD 0.14.38 session using the Compatibility renderer, the original and patched shaders rendered the same pixels across all three light colors and both directions. The original shader was restored when another signal provider took control. The MultiMesh rule was also tested with a space-indented `range()` loop, including CPU fallback.

The tube rule automatically matched Better Movement 4.2.0. The native loader installed it in the player script, the shader followed changes to the endpoints on a reusable mesh, and invalid geometry restored the CPU path.
