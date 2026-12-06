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
