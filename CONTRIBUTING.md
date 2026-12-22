# Contributing to Perf Probe

Bug reports, compatibility fixes, new scanner rules, and documentation improvements are welcome. For a change that affects how patches are generated or applied, open an issue first so the approach can be discussed before you build it.

## Reporting a problem

Search the open issues, then include enough detail for someone else to reproduce what happened.

- Include your HOOD and Perf Probe versions, operating system, and renderer. For rendering issues, include your GPU and driver version.
- List the affected mods and versions. Say whether they came from the Workshop or a local folder.
- Describe what you expected, what happened, and the steps to reproduce it. For generated patches, include the companion status shown by Perf Probe and say whether the problem persists with the companion disabled after a restart.
- Attach the relevant `[Probe GPU scan]` log lines or entries from `perf_probe_gpu_candidates.json`. Remove personal paths and account details. Share only the source snippets you have permission to publish.

If you’re suggesting something to offload, include the script and function if you know them. Mention how often the work runs, what it updates, and how you measured its cost if you’ve profiled it.

## Pull requests

1. Fork the repository and create a branch from the default branch.
2. Keep the change focused. Use clear names, follow the surrounding GDScript style, and keep source matching in `scan/` and runtime shader logic in `gpu/`.
3. Test in HOOD with the companion enabled and disabled if your change affects generated patches. Record the game version, renderer, and scenarios you tested in the PR.
4. Explain the problem, what changed, and any limits you found. Link the issue if there is one. Update the README if the change affects installation, use, or the meaning of the report.

Keep generated manifests, personal logs, local mod settings, and copies of other mods out of the PR. Keep issue and review discussion focused on the work. Harassment and personal attacks are unwelcome.

## Rules for GPU patches

- Match a reusable source pattern. Keep mod names and Workshop IDs out of the rule so it works for any mod that meets the same conditions.
- Patch visual work only. Keep gameplay decisions, physics, save data, and multiplayer authority in the original code.
- Use HOOD’s companion patch loader and leave the installed mod files intact. Match a precise source block and check runtime assumptions before replacing the CPU work.
- Keep the CPU implementation available when the renderer, data, or shader is incompatible. Clean up any shader changes when the GPU path is released.
- Treat scan results as leads until you measure the workload. For a performance claim, describe the scene, hardware, renderer, and how you compared the CPU and GPU paths.

## Testing a new rule

- Run a fresh scan and check that the report points to the right script and function.
- Include a similar example that should be skipped. Check that the scanner leaves it as a candidate or ignores it, as appropriate.
- Enable the generated companion and restart. Confirm that HOOD applied the patch and that another scan still finds the original source.
- Compare the rendered result with the CPU path. Exercise an incompatible input to confirm fallback, then disable the companion and restart to check that the original behavior returns.
