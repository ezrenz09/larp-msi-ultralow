# larp: MSI RTX 3050 laptop profile

A source build and experimental Ultra Low profile for the **MSI Thin 15 B12UC**, with an Intel i5-12450H, RTX 3050 Laptop GPU (4 GB VRAM) and 24 GB RAM.

**A stable 30 FPS in gameplay has not been verified.** Actual startup measurements are included with their limitations. This is a hardware-specific tuning experiment, not a performance guarantee.

## What changed

- An opt-in `LARP_GPU_PREFERENCE=high-performance` device selector. On the tested laptop, the default device was Intel UHD; the new option selected NVIDIA. Unset/default retains the original selection behavior.
- A Series S profile targeting 720p output, DLSS Performance, a 30 FPS cap, lower texture detail and no frame generation.
- Lower supported worker counts, staging budgets and texture detail, with a launcher that keeps its runtime, cache, settings and measurements in a separate folder. The title's native streaming pool is preserved by default after a smaller pool failed a gameplay-loading test.
- A separately labeled experimental overlay for settings marked **Untested** by upstream.
- An opt-in **[low-memory mode](docs/laptop/MEMORY.md)**: smaller reusable heaps, a bounded completed-snapshot cache and earlier release of unused copies, with separate RAM/VRAM measurements.

See the **[laptop build, settings and measurement guide](docs/laptop/README.md)** for setup, results, security review scope and rollback. No executable downloads are provided here.

## Source and license

This repository imports the locally supplied source archive of **[gamingwithhomie/larp](https://github.com/gamingwithhomie/larp)** and adds the laptop changes in a separate commit. It is an independent source snapshot, not a copy of upstream's complete Git history. The exact imported files are preserved at the [`source-snapshot`](https://github.com/ezrenz09/larp-msi-ultralow/tree/source-snapshot) tag.

The upstream project builds on [VIctory](https://github.com/Marvisak/VIctory) and [Darner](https://github.com/tyr0nsur/Darner). Original notices, third-party licenses and credits remain in the source. See [LICENSE](LICENSE) for GPL-3.0-or-later terms and [the original README](README.upstream.md) for upstream documentation and attribution. Upstream instructions and performance claims have not all been validated for this laptop.

**No game files, saves, runtime binaries, proprietary SDK DLLs, personal paths or raw local logs are included in this publication.** Supply your own game files and existing SDK components. This project is not affiliated with the game's developer or publisher.
