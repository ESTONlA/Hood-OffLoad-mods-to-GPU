# Perf Probe for HOOD

Perf Probe shows where frame time goes and scans mod source for work that could move to the GPU. It can generate a separate, local HOOD patch when it recognizes a supported visual loop. It discovers mods through the game and Steam Workshop.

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

Rules match code structure and validate the inputs before enabling the GPU path. Additional findings, such as CPU pixel loops and repeated mesh construction, are listed as candidates for manual review. Candidate ranking uses source-level frame-callback reachability. Frame timings are engine-wide measurements and the scan cannot attribute that time to a particular script.

## Local files

These paths are relative to `%APPDATA%/Godot/app_userdata/HOOD` on Windows.

| Path | Contents |
|---|---|
| `perf_probe_gpu_candidates.json` | Mods scanned, candidate functions and lines, automatic matches, and whether the companion is loaded or needs a restart |
| `mods/perf_probe_gpu_generated/mod.json` | HOOD's generated companion manifest, created when a running mod matches |

Perf Probe also checks the game's Steam library under `steamapps/workshop/content/5165390` for Workshop packages with readable source. Missing or compiled-only source can limit a scan. Restart HOOD after updating a downloaded package to refresh discovery.

## Code layout

```text
perf_probe/
├── mod.json
├── probe.gd                   # Overlay and frame diagnostics
├── scan/
│   ├── scanner.gd             # Worker, reports, and rule dispatch
│   ├── source_catalog.gd      # Local mod and Workshop source discovery
│   ├── candidates.gd         # Source heuristics and callback reachability
│   ├── bob_rule.gd           # MultiMesh animation matcher
│   ├── cycle_rule.gd         # Staggered shader cycle matcher
│   └── patch_output.gd       # Local manifest generation
└── gpu/
    ├── bob.gd                # MultiMesh runtime checks and setup
    ├── cycle.gd              # Shared clock and shader setup
    ├── mod_version.gd        # Loaded version guard
    └── sine_bob.gdshader     # MultiMesh vertex animation
```

See the [contribution guide](CONTRIBUTING.md) for bug reports, pull requests, and testing new GPU rules.

## Verified in HOOD

The cycle rule automatically matched Better Roads 1.4.0. In an isolated HOOD 0.14.38 session using the Compatibility renderer, the original and patched shaders rendered the same pixels across all three light colors and both directions. The original shader was restored when another signal provider took control. The MultiMesh rule was also tested with a space-indented `range()` loop, including CPU fallback.
