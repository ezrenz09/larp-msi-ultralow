# MSI Thin 15 Ultra Low profile

This experiment targets a real 30 FPS on the tested laptop. Device selection and supported settings were verified; **stable gameplay at 30 FPS, a performance improvement and lower measured RAM consumption were not established**. Read the measurement limits before treating this profile as a recommended configuration. The subsequent [low-memory iteration](MEMORY.md) addresses user-reported 6-7 FPS and a 15-20 FPS target with additional opt-in source changes; the startup results below describe the initial iteration.

## Tested hardware

| Component | Detected hardware |
|---|---|
| Laptop | MSI Thin 15 B12UC |
| CPU | Intel Core i5-12450H, 8 cores / 12 threads |
| RAM | 24 GiB DDR4-3200, 16 + 8 GiB modules |
| Discrete GPU | NVIDIA GeForce RTX 3050 Laptop GPU |
| VRAM | 4096 MiB physical; DXGI reported 3962 MiB dedicated usable memory |
| Integrated GPU | Intel UHD Graphics; DXGI reported 128 MiB dedicated memory |

The standalone device test selected Intel UHD through the original default path and NVIDIA through `LARP_GPU_PREFERENCE=high-performance`. These results do not establish the GPU used by every prior game run. Invalid preference values failed. See [adapter-smoke.json](results/adapter-smoke.json).

## Build and run

Use Windows x64 with an existing, trusted local toolchain and SDK installation. The tested build used Rust `1.98.1-x86_64-pc-windows-msvc`, Visual Studio 2022 Build Tools and Windows SDK `10.0.26100.0` with DXC. The helper expects their standard installation paths. Inspect the scripts and adapt paths if your installation differs.

Dependencies must already be cached for the offline build. The helpers do not download binaries, change antivirus settings, edit driver profiles or bypass execution policy. A fresh machine must provision its toolchain and dependencies separately from trusted sources. The upstream project may have additional setup requirements.

From PowerShell at the source root, replace these example paths with your own:

```powershell
.\docs\laptop\Build-Laptop.ps1 `
    -ExistingSdkRoot 'C:\path\to\existing-larp' `
    -RuntimeRoot 'C:\path\to\larp-msi-ultralow' `
    -GameExe 'C:\path\to\your-game\game_scarlett_master.exe'

.\docs\laptop\Run-Laptop.ps1 `
    -RuntimeRoot 'C:\path\to\larp-msi-ultralow' `
    -Preset UltraLow
```

The build command is:

```powershell
cargo +1.98.1-x86_64-pc-windows-msvc build --locked --offline --release -p larp -j 4
```

Build-Laptop copies Agility SDK and NVIDIA DLSS DLLs from the existing installation only after checking valid Microsoft/NVIDIA signatures. It copies locally built code and replacement shaders into the separate runtime. On first setup, it copies existing title saves/storage to separate preset directories; original saves remain untouched. It creates `Play-UltraLow.cmd` and stores the supplied game executable path in the runtime's private `game-exe.txt`.

Run-Laptop accepts `-GameExe` or `LARP_GAME_EXE`, otherwise reads that runtime file. `Baseline`, `UltraLow` and `Experimental` use separate data directories and share only this isolated runtime's cache. Presets seed settings only if absent, so later settings edits survive. To try a different seed, choose a fresh runtime/data directory or back up and rename that preset's `settings.ini` yourself.

The runtime must be outside the source checkout and separate from the original installation. Use `Play-UltraLow.cmd` after setup or run the helper directly. Close this isolated instance before rebuilding it. Existing game instances are not automatically closed. An `OriginalSource` launch requires an original-source executable in `bin-original-source`; the build helper does not produce that comparison build automatically.

## Settings and source changes

| Setting | Ultra Low |
|---|---|
| Console profile | Series S |
| Output resolution | 1280 x 720 |
| Upscaler | DLSS Performance |
| Frame rate | 30, enforced in launcher environment too |
| Frame generation | Off |
| Texture detail | 2 levels down |
| Scaling fallback | 1/2 |
| Motion blur / upscaler sharpening | Off |
| Reflex | On |
| Preload / subrender / DirectStorage workers | 4 / 5 / 4 |
| DirectStorage staging | 32 MiB |
| Stream / soft card budget | Native Series S pool / 3072 MiB; explicit stream overrides are experimental |

The source derives a DLSS Performance render request of approximately **640 x 368**, aligned to a 16-pixel grid. The title's scaling fallback is not an additional multiplier on that DLSS size. Lower output/render resolution trades detail for less pixel work; texture reduction trades texture quality for lower demand. Budgets are requests and soft limits, not hard caps on VRAM allocations. Required heaps, render targets and title resources still consume memory.

The launcher reduces preload workers from this machine's default 9 to 4 and storage workers from 12 to 4. The initial startup trials used a 1024 MiB streaming pool, but a later gameplay-loading test filled it and hit a title breakpoint. The current launcher preserves the native 3977 MiB Series S pool by default; a 2048 MiB override is a separate experiment. Fewer workers may reduce contention but may also increase load/compile time. The original five subrender workers remain. These choices have not demonstrated reduced peak gameplay RAM in the captured tests.

`ultra-low.ini` uses 11 choices from the upstream Picture settings page. `experimental-low.ini` adds more than 40 choices from the upstream **Untested** page. The experimental overlay is optional and has not been validated in gameplay. The two schema tests check recognized keys, values and classification; schema acceptance does not prove the title uses every setting correctly.

The initial adapter change uses `crates/larp-gpu/src/host.rs` and its new `host_adapter.rs` helper. `high-performance` enumerates adapters in DXGI performance order, skips software adapters and tries D3D12 feature level 12 hardware. It logs the selected adapter and dedicated memory. Unset/`default` retains original device creation. On other systems performance order does not guarantee an NVIDIA adapter. The later opt-in memory policy also changes heap granularity, completed snapshot caching and unused-copy retention; see [MEMORY.md](MEMORY.md) for its scope and rollback.

No universal ray-tracing disable is implemented. The old external launcher's `--no-rt` argument is unsupported by this executable, so this launcher does not use it. It keeps the normal pipeline wait policy, since alternative budgeted waits can drop draws.

## Security review scope

Before executing project code, the local review inventoried source, reviewed workspace manifests/build scripts and inspected relevant launcher, native-loading, GPU, memory and shader code. It was a focused review, not a line-by-line proof of all source or a formal security audit.

On 2026-12-06, exact versions for 85 locked registry dependencies were queried against OSV with no advisories returned. Of their cached archives, 72 matched Cargo.lock checksums; 13 optional/other-platform archives were not cached locally. The [OSV snapshot](results/osv-audit.json) and [archive checks](results/dependency-archives.json) record that scope. These describe the review date and lockfile, not a permanent safety guarantee. Check advisories again before building a later revision.

The program executes native title code, uses unsafe/native graphics interfaces and supports native modification loading. Those are trust boundaries. The isolated launcher sets `LARP_NO_MODS=1` and rejects common proxy DLL names in its own binary folder; those checks are not a sandbox or exhaustive malware detector. It uses existing signed Microsoft/NVIDIA runtime components and performs no downloads, DRM changes or antivirus changes. Legacy upstream scripts remain for source preservation and are not invoked by these helpers; review them separately before use.

## Bottlenecks, crashes and measurements

The default device test exposed a hybrid-GPU selection risk. A 4 GiB discrete GPU also has little headroom for title resources, replacement shaders, pipelines, upscaling and rendering targets. Lower budgets cannot eliminate required allocations. The cold runs had roughly 53,000-58,000 pipelines pending and severe startup spikes; pipeline/shader work and cache warmup contribute to startup stutter. CPU concurrency and other running game instances confound measurements. Reported GPU queue wait is CPU waiting time, not GPU timestamp-measured execution time, so it cannot establish a GPU bottleneck alone.

Historical private logs showed a frame-zero title UI-pool assertion at `+0x247af2d`, a launch override of 60 FPS despite saved 30 FPS, and the unsupported `--no-rt` option. The new startup tests did not reproduce the assertion, but this does not establish that the crash is fixed. The launcher consistently applies its intended 30 FPS cap. It does not patch closed-source title assertions or claim to cure all crashes.

Three actual startup runs were captured. Each was deliberately stopped at its duration limit; the resulting exit code is not evidence of a spontaneous crash. All ran with another game instance active, under cold-cache/compilation conditions, and without verified gameplay. Durations and scenarios differ. **They are not a controlled before/after benchmark.**

| Run | Mean reported FPS | Worst window p99 | Peak working set | Peak private memory |
|---|---:|---:|---:|---:|
| Original-source baseline, 60 FPS launch override | 37.48 | 111.7 ms | 2241.1 MiB | 4470.9 MiB |
| Ultra Low, 30 FPS cap | 26.16 | 2630.6 ms | 2752.6 MiB | 5759.0 MiB |
| Experimental, 30 FPS cap | 27.93 | 394.3 ms | 2636.1 MiB | 5551.1 MiB |

These measurements **do not demonstrate an FPS improvement or a RAM reduction**. FPS is an average of periodic report-window averages, not a frame-weighted aggregate. The p99 column is the worst window's p99, not an aggregate percentile or 1% low. See [baseline](results/baseline-startup-summary.json), [Ultra Low](results/ultra-low-startup-summary.json) and [experimental](results/experimental-startup-summary.json) summaries.

After skipping the first 60 seconds and an additional boundary window, six late Ultra Low startup windows averaged 30.0 FPS, minimum 29.9, worst-window p95 35.6 ms, p99 36.7 ms and longest frame 38.9 ms. There were still around 58,000 pipelines pending and only 11 draws per frame. This verifies a late startup cap, **not gameplay performance**. See [late startup summary](results/ultra-low-late-startup-summary.json).

Whole-system NVIDIA readings peaked at 2567 MiB used, 88% utilization and 58 C during Ultra Low. Those include the desktop and another game instance and cannot be attributed to this process. See [GPU summary](results/ultra-low-system-gpu-summary.json). Raw logs, process metadata and personal paths remain private; only selected summaries are published.

For a valid comparison, use original-source and optimized builds from the same toolchain, the same replayable gameplay route, comparable warm caches, resolution, frame cap, driver and laptop power conditions. Close other game instances yourself before measurement. Repeat runs, record real frame times and compare aggregate percentiles and peak per-process memory. Timed testing refuses concurrent instances unless `-AllowConcurrent` is explicitly supplied; that flag marks a contended smoke test.

```powershell
.\docs\laptop\Run-Laptop.ps1 -Preset UltraLow `
    -RuntimeRoot 'C:\path\to\larp-msi-ultralow' -DurationSeconds 180

.\docs\laptop\Summarize-Run.ps1 `
    -RunDirectory 'C:\path\to\larp-msi-ultralow\logs\your-run' `
    -Scenario gameplay -SkipSeconds 60
```

Only label a capture `gameplay` after observing gameplay; the script cannot detect that state. It leaves `Gameplay30FPSVerified=false` for human review. A timed run can stop this launcher-created process at its limit. No other running instance is terminated.

## Validation and reversibility

Original and modified release builds passed using the locked offline command above. Two preset/schema tests passed, the adapter smoke test selected NVIDIA and rejected an invalid preference, and the PowerShell scripts parsed. The public scripts replace the private game path with configuration and use a portable runtime folder name; the full game was not rerun to validate that packaging change.

To rerun schema tests without executing title code:

```powershell
rustc --edition 2024 --test .\docs\laptop\validate-presets.rs -o "$env:TEMP\larp-preset-tests.exe"
& "$env:TEMP\larp-preset-tests.exe"
```

The imported originals remain in the initial commit and `source-snapshot` tag. Enhancements are a subsequent commit. Inspect `git log --oneline`, then `git revert <enhancement-commit>` on a clean working tree to undo them while retaining history. To inspect the baseline separately, use `git worktree add ..\larp-source-baseline source-snapshot`. No force push or destructive reset is needed.

For runtime rollback, close this isolated instance and launch the original installation. Its files/settings/saves were not overwritten. Back up progress made in the separate runtime before removing that folder. Ignore rules exclude common runtime products and only allow selected results files; review `git diff --cached` before publishing future logs.

## Closed-source limits

This source controls the compatibility layer, host adapter selection, some resource budgets and exposed settings. The game's native executable, GPU drivers, Microsoft runtime DLLs and NVIDIA DLSS/NGX internals are closed-source components outside this change. Their scheduling, mandatory allocations, title logic, rendering passes, memory leaks and internal crashes cannot all be inspected or rewritten here. Lower settings cannot guarantee that a 4 GiB GPU meets the title's requirements. Stable gameplay must be measured on the actual hardware and workload.
