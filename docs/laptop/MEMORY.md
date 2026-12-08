# Low-memory experiment, 2026-12-06

This iteration responds to measured 6-7 FPS in the original installed build.
It is opt-in and does not establish a 15-20 FPS gameplay result by itself.

**Loading failure found:** the initial 1024 MiB stream budget hit a title
breakpoint at `+0x2279daa` while entering a save. Its crash report recorded
1023 MiB used of a 1024 MiB TileHeap; the preceding dedicated-memory report
was about 1241 MiB. This is consistent with title streaming-pool exhaustion,
not proof of VRAM exhaustion or a pipeline-mode failure. The next test changes
only the stream budget to 2048 MiB. Standard launchers now retain the title's
native Series S pool (`-StreamBudgetMB 0`, no stream-budget override); an
explicit smaller pool is an experiment. Do not treat 1024 MiB as a validated
gameplay setting. The assertion is not patched or bypassed.

## Source changes

Set `LARP_MEMORY_PROFILE=low` before launch to use:

| Retained allocation | Default | Low |
|---|---:|---:|
| Reusable buffer heap size | 128 MiB | 64 MiB |
| Completed CPU snapshot cache | 512 MiB, largest-buffer exception | Strict 256 MiB |
| Snapshot cache entries | 8 | 4 |
| Unreferenced shadow idle timeout | 2-10 seconds with RAM pressure | At most 2 seconds |

The maximum piece remains 32 MiB and all heap accounting uses the selected
size. One spare heap per kind remains to avoid allocation/free churn each
frame. Snapshot trimming affects completed buffers returned to the reuse
cache. Active snapshots and resources referenced by descriptors, lists or
in-flight GPU submissions retain the original lifetime checks. The low cap
still accommodates the 174 MiB snapshot described in the source; a smaller
cap could cause repeated large allocations. Oversized or frequently reused
buffers can still make the lower limits slower, so measure the workload.

Unset/`default` retains the original limits. This does not remove required
CPU/GPU synchronization copies or guarantee a cap on total memory.

Set `LARP_MEMORY_STATS=1` for pool totals in a normal release build every
30 seconds and when crossing the card budget. This includes dedicated and
shared DXGI totals, pool sizes and completed CPU snapshot cache capacity.
It avoids enabling the full diagnostics build and per-object tracing.

`LARP_PIPELINE_PREWARM=on-demand` is a separate experiment. It avoids replaying
and precompiling every pipeline creation from previous runs and skips queuing
unused title creations. A real draw/dispatch still requests its pipeline and
uses the original full-wait behavior. No rendering work is deliberately
dropped. This can reduce unused shader translation/driver work and startup
memory, but first uses may hitch substantially. The default remains `all`.
`Run-Laptop.ps1 -PipelinePrewarm on-demand` selects this explicitly; it is not
silently enabled by the low-memory profile. Keep full prewarming for a fair
steady-state comparison after its cache is ready. In the 2048 MiB loading
retest, the user passed the loading screen but saw a dark picture with audio
stopping. Logs recorded no new frame, and a busy thread's captured stack was
inside NVIDIA's `nvgpucomp64.dll`; the pipeline cache continued receiving
writes. This supports a first-use compilation stall, not a verified playable
result. A menu's stale FPS title must not be counted as active gameplay FPS.

## Launch profile

`Run-Laptop.ps1 -Preset MemoryLow` selects the source policy, explicitly
enables the existing alias sharing, applies 1280x720 before startup,
caps real frames at 30, disables frame generation and uses DLSS Ultra
Performance. At 720p this requests approximately 432x240 internal rendering,
with a substantial image-quality loss. It retains the native Series S streaming
pool and a 3072 MiB soft card budget. The stream pool is a title allocator
limit, not a total VRAM limit; the soft card budget does not cap required heaps.
The separate 2048 MiB retest uses an explicit `-StreamBudgetMB 2048` argument.

The profile uses the separately labeled experimental overlay: recognized
settings whose gameplay behavior is not fully validated. Unlike the prior
installed settings it leaves asynchronous compute and transfer queues at
title defaults, raises the small-object culling threshold from 0 to 2 and
uses lower-resolution decorations/lens flares. Setting every numeric value
to zero is not equivalent to minimum work.

Process working set/private bytes, whole-GPU NVIDIA readings and per-process
Windows dedicated/shared GPU counters are recorded separately. Do not add
these figures together; they can account for overlapping allocations.
Windows shared GPU memory is already RAM backing, and paging to disk is
slower still. Increasing the pagefile does not add VRAM bandwidth.

## Observed starting point

The user's original installed process started at 1920x1080. Its subsequent
720p settings edit was recorded as requiring a restart. The old launcher
overrode the saved 30 FPS cap with 60. On a sampled 90-second interval of
user-reported gameplay, 17 log windows averaged 6.52 FPS; worst-window p99
was 644.3 ms. No pipelines were compiling in the observed slow windows.

Separate Windows counter samples showed about 3669 MiB of dedicated and
3271 MiB of NVIDIA shared GPU memory for the process. The latter is already
system RAM, not unused potential VRAM. NVIDIA utilization was 100% with a
temperature of 62 C in one sample. These samples were not synchronized to
the whole log interval and are not a controlled A/B benchmark.

## Preservation and validation

Before editing, the affected source/scripts were copied to a timestamped
sibling backup. The original installation and saves remain intact. The new
runtime uses a separate copied warm cache and copied saves/data. Original
logs remain private. Five standalone policy tests cover strict byte caps,
oversized entries, count limits, default behavior, heap alignment and explicit
prewarm selection. The
normal preset tests remain applicable.

The standalone `check-memory-heaps.rs` benchmark uses the actual heap allocator
and the laptop's NVIDIA D3D12 device. Only the accounting/name hooks are
replaced; allocations and COM lifetime callbacks are real. It creates six
24 MiB buffers in each of four heap kinds, releases them, checks that a live
reference retains its piece and reuses the spare heap. Both modes passed.

| Measured allocator scenario | Default | Low |
|---|---:|---:|
| Peak allocated card heaps | 256 MiB | 192 MiB |
| Peak allocated system-memory heaps | 768 MiB | 576 MiB |
| Retained spare card heap | 128 MiB | 64 MiB |
| Retained spare system-memory heaps | 384 MiB | 192 MiB |

These are actual heap allocations in a synthetic allocation/reuse workload,
not a gameplay benchmark or measured whole-process resident-memory saving.
The test ran while the separate startup test was compiling; its elapsed
times cannot establish a reliable latency improvement. Source allocation
sizes and lifetime/reuse assertions are the meaningful result.

After a release build, reproduce it using the existing compiled dependencies:

```powershell
$windows = (Get-ChildItem target\release\deps\libwindows-*.rlib | Select-Object -First 1).FullName
$tracing = (Get-ChildItem target\release\deps\libtracing-*.rlib | Select-Object -First 1).FullName
rustc --edition 2024 -O -C lto=thin docs\laptop\check-memory-heaps.rs `
    --extern "windows=$windows" --extern "tracing=$tracing" `
    -L dependency=target\release\deps -o "$env:TEMP\larp-memory-heaps.exe"
$env:LARP_GPU_PREFERENCE = 'high-performance'
$env:LARP_MEMORY_PROFILE = 'default'
& "$env:TEMP\larp-memory-heaps.exe"
$env:LARP_MEMORY_PROFILE = 'low'
& "$env:TEMP\larp-memory-heaps.exe"
```

Use the same Rust toolchain as the release build; these commands download
nothing and execute no title code. Run in a separate PowerShell process if
you want the environment changes to disappear when it exits.

Gameplay measurements must use a loaded save and comparable camera/route;
startup FPS does not validate this target. Results and remaining limitations
will be recorded after the new build is exercised.

Rollback: launch the previous runtime, or remove `LARP_MEMORY_PROFILE` to
restore the source's original memory limits. Keep saves made in the separate
data directory before returning to the original installation.

The **Recovery** preset addresses a later test where a live change to DLSS
Performance and back grew the shared render-target heap from 432 MiB to 887 MiB
and then 1307 MiB. The reported frame rate stayed near 6 FPS and the run ended
with `DXGI_ERROR_DEVICE_REMOVED`. The additional allocations and stale-buffer
read errors warrant investigation. They do not identify the faulting GPU command
or explain the colour banding seen before the first reset.

Recovery sets the upscaler and scale at launch, keeps the native Series S stream
budget, and uses the Series S lighting and shadow settings. It retains five
experimental geometry/texture streaming overrides, 720p output, DLSS Ultra
Performance and eight prewarm workers. The generated launcher uses 32 MiB
blocks for streamed texture heaps to test unused space left inside the previous
64 MiB blocks. Smaller blocks may create more heaps or put more large textures
in individual allocations. The source still defaults to 64 MiB. Use
`-TextureHeapMiB 64` with the same preset and build to isolate this setting.

`-StorageStats` records read throughput, read latency and queue length for the
game and runtime drives in `storage-counters.csv`, with UTC timestamps. Use
`-DeviceRemovalDiagnostics` for a separate crash investigation if needed.
That enables Direct3D breadcrumbs and page-fault data and can change performance.

For a cold start with a different upscaler, use `-RecoveryUpscaler fsr` with
the same requested render scale. Setup's `-IncludeFsr` option copies only the
existing signed AMD loader and upscaler into the isolated runtime. Recovery
allows only DLSS and the external FSR runtime. The title's built-in FSR4
reported that it required 1920×1080 output with its fixed Quality shader
tables and rejected Recovery's 1280×720. That test ended at world entry
with `0xC0000094` (integer divide-by-zero) in the title. The launcher now
rejects `-RecoveryUpscaler off` before starting the game.

A separate 1920×1080 test at two-thirds render scale avoided that
configuration error and reached world rendering. The built-in FSR4 path
reported 29 failures to deserialize console pipeline states, with
`0x80004001` and a fallback. The world image remained black and 16 log
windows reported 20 dropped draws per frame with zero pipelines pending.
The diagnostic was stopped. Its reported FPS does not represent playable
output, and it cannot establish whether the built-in path would show the
colour banding.

On the RTX 3050 Laptop, the first Recovery launch reused the existing cache
and reached the menu with no pipeline backlog in about 95 seconds. It also
entered the rendered opening scenes. At the menu, the streamed texture
heaps allocated 160 MiB rather than 192 MiB, with 122 MiB of live streamed
textures reported in both runs. An 84-second interval after entry averaged
11.56 FPS across 15 log windows, with a 1.9–19.7 FPS range. Those moving
cutscenes are not matched to the earlier 14.5 FPS gameplay sample. The alias
pool held at 454 MiB without live settings resets. Two samples in the interval
reported 262 and 463 MiB free inside the 32 MiB texture heaps. These numbers
do not isolate the heap-size effect from the changed profile and scene.

The game drive's sampled average read latency peaked at 0.82 ms in that
interval. Windows had less than 500 MiB available RAM during some early
world-entry stalls. The observations support investigating memory pressure
and renderer costs before changing storage or increasing the pagefile.

Switching from DLSS to FSR 3.1.6 in a fresh process kept the same 432×240
render size, executable, configuration file and cache. FSR averaged 11.36
FPS across nine windows of its opening sequence, from 1.9 to 18.9 FPS.
These intervals differ in scene content and startup pressure, so the
comparison does not rank the upscalers by performance. Colour banding
was visible in both, with the shader queue empty.

A separate 720p DLSS run captured a frame directly from the boat sequence.
The capture copies the 8-bit SDR back buffer and writes a lossless RGB PNG
of every other pixel and row. Wide colour bands were visible in the sky and
water in this capture, which places the artifact in the rendered output.
The 13 log windows before the capture averaged 12.8 FPS (10.2–15.4 FPS),
with zero dropped draws and no pipelines pending. The nearest GPU-memory
sample before capture reported 4,184 MiB against a 3,367 MiB local budget,
along with 870 MiB of shared GPU memory. The game drive's sampled average
read latency peaked at 0.87 ms over the same interval.

These observations identify GPU-memory pressure during the slow gameplay
and leave the source of the colour bands unresolved. An intermediate-target
capture can compare the lighting buffers, the upscaler output and the SDR
back buffer to locate the first pass where the bands appear.

## 3072 MiB streaming-pool trial

An isolated run with `-StreamBudgetMB 3072` loaded the same opening save
with the same executable, Recovery settings, cache and eight-worker full
prewarm. The game confirmed that its pool went from 3977 to 3072 MiB and
scaled the category budgets proportionally. An indoor stretch reached
16–18 FPS, with lower rates in the boat sequence.

| Boat sequence, 65-second window | Stock pool | 3072 MiB pool |
| --- | ---: | ---: |
| Mean FPS across rendered log windows | 12.76 | 11.00 |
| Range of reported FPS | 10.2–15.4 | 7.7–14.8 |
| Rendered log windows | 13 | 11 |
| Worst window's 95th-percentile frame time | 156 ms | 158 ms |
| NVIDIA-reported mean VRAM in use | 3729 MiB | 3707 MiB |
| DXGI local usage samples (3367 MiB budget in both) | 4184–4208 MiB | 4392–4400 MiB |
| Lowest sampled available system RAM | 508 MiB | 517 MiB |

The boat positions varied between windows. Neither sample had pending
pipelines or dropped draws. The measured FPS and memory pressure give no
reason to choose 3072 MiB as the default for this laptop. The sky and water
still showed wide colour bands in the lossless capture. Recovery retains
the stock Series S pool.

## Colour-pass trace

Build with `cargo build --locked --offline --profile diag -p larp --features diagnostics`.
Set `LARP_CAPTURE` to a fresh local capture folder and
`LARP_CAPTURE_TARGET_SIZES=432x240,1280x720` for the Recovery render sizes.
Create an empty `now` file in the folder after gameplay starts. The operation
log labels the scene-colour input and output of DLSS so the corresponding
target PNGs can be compared with the final present. This mode reads back
targets and pauses rendering during the capture. Use the release build for
performance measurements.

The trace reproduced visible bands in both the indoor cutscene and the boat
sequence. The DLSS output uses a 16-bit floating-point colour target. The
first captured target with distinct bands is the intermediate RGB10A2 target
written by the full-screen pixel shader `7c649c422f6208e4`. The SDR back
buffer preserves the bands. In a flat patch of the indoor wall, 0 of
30,740 vertically adjacent pixel pairs changed by at least eight 8-bit code
values in any channel in the DLSS diagnostic PNG. The RGB10A2 PNG had 1,507
such jumps, and the presented SDR PNG had 1,503. This comparison measures
the captured image gradient, not the intrinsic precision of either format.

A comparison used the same diagnostic executable, settings, save starting
point and cache. It omitted only `7c649c422f6208e4.pixel.dxil` from the
replacement catalogue, in both the base and wide descriptor-heap layouts.
Larp ran its normal translation for that pixel shader. The broad bands in
the indoor and boat captures disappeared, with smooth gradients visible in
the RGB10A2 and final SDR images. This implicates the replacement path on
the tested configuration. In two 60-second boat windows of the diagnostic
build, the replacement averaged 11.50 FPS and the translation 11.07 FPS
across 11 reports each. The boat positions differed, and these timings
establish no release-build performance gain.

To reproduce the workaround, create a separate copy of your build's
`shader-replace` folder, preserving its subdirectories and omitting
`7c649c422f6208e4.pixel.dxil` both at the root and inside `heap-2097152`.
Pass the copied folder to `Run-Laptop.ps1 -ShaderReplacementDirectory`.
Omit the parameter to use the original replacement catalogue again. Each
catalogue can use the existing cache because the pipeline cache keys include
the shader bytecode. Recreate the alternate catalogue when updating builds.

The optional staged-and-compared copy path reported zero live card buffers
and zero bytes of comparison history late in the first traced gameplay
session. The aggregate title-memory copies counter also includes GPU-owned
buffers allocated by the renderer. That aggregate is not a measurement of
discardable duplicate data. At the same time, one sample showed 4,443 MiB of
local allocation against a 3,367 MiB DXGI budget, including 841 MiB free
within still-allocated layer heaps (424 MiB in streamed texture heaps).
Whole empty heaps can be released. Free ranges in partially used heaps are
available to the allocator and cannot be counted as recovered VRAM.

## Indexed buffer-view bookkeeping

The renderer maintains indices from the title's descriptor slots to host
buffers and byte ranges. The previous pass removed and reinserted each
revisited mapping even when the same buffer and range resolved again.
The new pass retains a mapping only when the buffer identity, mapped byte
range, watched range and descriptor-table entry all match. It still mirrors
the descriptor and asks for the normal buffer refreshes. Changed and removed
mappings update all three indices. `LARP_OPT_PICK_REUSE=0` selects the
original bookkeeping path for comparisons and rollback.

On the i5-12450H, an isolated run of the renderer's index code and hasher
with 60,000 entries and 4,000 updates took 5.68 ms without reuse and 0.97 ms
with reuse when 90% of mappings were identical. At 50% they took 5.00 and
2.77 ms. The standalone regression test and a replay of resource swaps,
range changes and removals verified equivalent index contents. The benchmark
used synthetic mappings and measured index maintenance alone.

Two 65-second boat windows used the same release executable, initial save,
graphics settings, corrected colour shader and pipeline cache. Both used
eight workers and on-demand pipeline creation after a full warm-up stalled.
Windows reporting pending pipelines, dropped draws or fewer than 1,000
draws per frame were excluded. The game continued rendering on both paths.

| Release boat sample | Reuse off | Reuse on |
| --- | ---: | ---: |
| Average FPS across report windows | 9.15 | 12.44 |
| Range of reported FPS | 1.5–15.7 | 8.9–14.7 |
| Qualifying report windows | 11 | 12 |
| Mean draws per frame | 3,842 | 4,018 |
| Host preparation per frame | 13.83 ms | 15.22 ms |
| Longest reported interval between presents | 5,293 ms | 812 ms |
| DXGI local GPU memory samples (budget 3,367 MiB) | 4,341–4,353 MiB | 4,045–4,061 MiB |

The captures showed different boat positions, and the second run reused
any pipelines created by the first. Pending counts are sampled at the end
of a report, so a first-use stall can still be inside a qualifying window.
The two windows also had different GPU memory pressure, so the gameplay
difference cannot be assigned to the indexed-view change.
The release logs report aggregate preparation time. Per-pass counts are
available in a diagnostics build, and the isolated microbenchmark measures
only the added reuse path's effect on the indices. Neither run sustained
20 FPS.
