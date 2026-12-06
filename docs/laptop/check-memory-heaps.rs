//! Hardware allocation/reuse smoke benchmark of the real heap allocator.
//! No title code, downloads, shader execution or game files are involved.
#![allow(dead_code)]

#[path = "../../crates/larp-gpu/src/host_adapter.rs"]
mod adapter;
#[path = "../../crates/larp-gpu/src/memory_policy.rs"]
mod memory_policy;
#[path = "../../crates/larp-gpu/src/heaps.rs"]
mod heaps;

// The allocator's accounting/name hooks; D3D12 allocation and its private
// data lifetime callbacks are the unmodified real implementation above.
mod host {
    pub fn name<T>(_: &T, _: impl FnOnce() -> String) {}
}
mod made {
    pub fn at(_: &str, _: u64) {}
}
mod hostmem {
    use std::sync::atomic::{AtomicU64, Ordering::Relaxed};
    #[derive(Clone, Copy)]
    pub enum Pool { Diagnostics }
    #[derive(Clone, Copy)]
    pub enum Place { Card, Pc }
    pub static HELD: [AtomicU64; 2] = [const { AtomicU64::new(0) }; 2];
    pub static PIECES: AtomicU64 = AtomicU64::new(0);
    pub fn heap_of_pieces(p: Place, n: u64) { HELD[p as usize].fetch_add(n, Relaxed); }
    pub fn heap_of_pieces_gone(p: Place, n: u64) { HELD[p as usize].fetch_sub(n, Relaxed); }
    pub fn piece(_: Pool, _: Place, n: u64) { PIECES.fetch_add(n, Relaxed); }
    pub fn piece_back(_: Pool, _: Place, n: u64) { PIECES.fetch_sub(n, Relaxed); }
}

fn main() -> windows::core::Result<()> {
    use std::sync::atomic::Ordering::Relaxed;
    use windows::Win32::Graphics::Direct3D12::*;
    let device = adapter::create_device()?;
    let began = std::time::Instant::now();
    let mut buffers = Vec::new();
    for kind in [heaps::Kind::Card, heaps::Kind::Upload, heaps::Kind::ReadBack, heaps::Kind::Shared] {
        let state = match kind {
            heaps::Kind::Upload => D3D12_RESOURCE_STATE_GENERIC_READ,
            heaps::Kind::ReadBack => D3D12_RESOURCE_STATE_COPY_DEST,
            _ => D3D12_RESOURCE_STATE_COMMON,
        };
        for _ in 0..6 {
            buffers.push(heaps::buffer(
                &device, kind, hostmem::Pool::Diagnostics, 24 << 20,
                state, D3D12_RESOURCE_FLAG_NONE,
            ).expect("real placed allocation"));
        }
    }
    let peak_card = hostmem::HELD[0].load(Relaxed) >> 20;
    let peak_pc = hostmem::HELD[1].load(Relaxed) >> 20;
    assert_eq!(hostmem::PIECES.load(Relaxed), 24 * (24 << 20));
    let referenced = buffers[0].clone();
    drop(buffers);
    assert_eq!(hostmem::PIECES.load(Relaxed), 24 << 20, "a live reference must retain its piece");
    drop(referenced);
    assert_eq!(hostmem::PIECES.load(Relaxed), 0, "all pieces must be returned exactly once");
    let spare_card = hostmem::HELD[0].load(Relaxed) >> 20;
    let spare_pc = hostmem::HELD[1].load(Relaxed) >> 20;
    let heap_mib = memory_policy::current().buffer_heap_bytes >> 20;
    assert_eq!(spare_card, heap_mib);
    assert_eq!(spare_pc, 3 * heap_mib);
    let before_reuse = heaps::counts();
    drop(heaps::buffer(
        &device, heaps::Kind::Card, hostmem::Pool::Diagnostics, 24 << 20,
        D3D12_RESOURCE_STATE_COMMON, D3D12_RESOURCE_FLAG_NONE,
    ).expect("reuse spare"));
    assert_eq!(before_reuse[4], heaps::counts()[4], "reuse must not add a heap");
    assert_eq!(hostmem::PIECES.load(Relaxed), 0);
    println!(
        "{{\"Profile\":\"{}\",\"Scenario\":\"24 real placed buffers of 24 MiB, release and reuse\",\"PeakAllocatedCardHeapMiB\":{},\"PeakAllocatedSystemHeapMiB\":{},\"RetainedCardHeapMiB\":{},\"RetainedSystemHeapMiB\":{},\"ElapsedMs\":{:.3},\"LifetimeAndReuseAssertionsPassed\":true,\"GameplayBenchmark\":false}}",
        if memory_policy::current().low { "low" } else { "default" },
        peak_card, peak_pc, spare_card, spare_pc, began.elapsed().as_secs_f64() * 1000.0
    );
    Ok(())
}
