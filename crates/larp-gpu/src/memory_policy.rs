//! Opt-in cache limits for low-memory laptops. Modified 2026-12-06.
//!
//! These limits only change allocation granularity and unreferenced caches.
//! Required resources, synchronization and in-flight lifetimes are unchanged.

use std::sync::LazyLock;

#[derive(Clone, Copy, Debug)]
pub(crate) struct Policy {
    pub(crate) low: bool,
    pub(crate) buffer_heap_bytes: u64,
    pub(crate) snapshot_bytes: usize,
    snapshot_entries: usize,
}

impl Policy {
    pub(crate) fn from_name(name: &str) -> Option<Self> {
        match name.trim() {
            "" | "default" => Some(Self {
                low: false,
                buffer_heap_bytes: 128 << 20,
                snapshot_bytes: 512 << 20,
                snapshot_entries: 8,
            }),
            "low" => Some(Self {
                low: true,
                buffer_heap_bytes: 64 << 20,
                snapshot_bytes: 256 << 20,
                snapshot_entries: 4,
            }),
            _ => None,
        }
    }

    /// Active snapshots are never passed here: only completed, reusable ones.
    /// The low profile has a strict cap, including the largest buffer. The
    /// default preserves the original exception that keeps the largest one.
    pub(crate) fn trim_snapshots(self, buffers: &mut Vec<Vec<u8>>) {
        buffers.sort_by_key(|v| std::cmp::Reverse(v.capacity()));
        let (mut seen, mut retained, mut bytes) = (0, 0, 0usize);
        buffers.retain(|v| {
            seen += 1;
            if !self.low {
                bytes = bytes.saturating_add(v.capacity());
                return seen <= self.snapshot_entries && (seen == 1 || bytes <= self.snapshot_bytes);
            }
            let next = bytes.saturating_add(v.capacity());
            if retained == self.snapshot_entries || next > self.snapshot_bytes {
                return false;
            }
            retained += 1;
            bytes = next;
            true
        });
    }

    pub(crate) fn idle_ms(self, original: u64) -> u64 {
        if self.low { original.min(2_000) } else { original }
    }
}

pub(crate) fn current() -> &'static Policy {
    static POLICY: LazyLock<Policy> = LazyLock::new(|| {
        let name = std::env::var("LARP_MEMORY_PROFILE").unwrap_or_default();
        Policy::from_name(&name).unwrap_or_else(|| {
            eprintln!("memory profile: unknown LARP_MEMORY_PROFILE={name:?}; using default");
            Policy::from_name("default").unwrap()
        })
    });
    &POLICY
}

/// Compiling only pipelines actually requested reduces startup work and avoids
/// retaining translations for unused permutations. First uses can hitch; all
/// real draws/dispatches still follow the existing full-wait path.
pub(crate) fn prewarm_all() -> bool {
    static ALL: LazyLock<bool> = LazyLock::new(|| {
        let name = std::env::var("LARP_PIPELINE_PREWARM").unwrap_or_default();
        parse_prewarm(&name).unwrap_or_else(|| {
            eprintln!("pipeline prewarm: unknown LARP_PIPELINE_PREWARM={name:?}; using all");
            true
        })
    });
    *ALL
}

fn parse_prewarm(name: &str) -> Option<bool> {
    match name.trim() {
        "" | "default" | "all" => Some(true),
        "on-demand" => Some(false),
        _ => None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn buffers(sizes: &[usize]) -> Vec<Vec<u8>> {
        sizes.iter().map(|&n| Vec::with_capacity(n)).collect()
    }

    #[test]
    fn strict_cache_rejects_oversized_but_keeps_smaller_reusable_buffers() {
        let mut p = Policy::from_name("low").unwrap();
        p.snapshot_bytes = 64;
        let mut held = buffers(&[100, 40, 24, 16]);
        p.trim_snapshots(&mut held);
        assert_eq!(held.iter().map(Vec::capacity).collect::<Vec<_>>(), [40, 24]);
        assert!(held.iter().map(Vec::capacity).sum::<usize>() <= 64);
    }

    #[test]
    fn low_cache_has_entry_limit() {
        let p = Policy::from_name("low").unwrap();
        let mut held = buffers(&[16, 16, 16, 16, 16, 16]);
        p.trim_snapshots(&mut held);
        assert_eq!(held.len(), 4);
    }

    #[test]
    fn default_retains_original_largest_buffer_exception() {
        let mut p = Policy::from_name("default").unwrap();
        p.snapshot_bytes = 64;
        let mut held = buffers(&[100, 40, 24]);
        p.trim_snapshots(&mut held);
        assert_eq!(held.iter().map(Vec::capacity).collect::<Vec<_>>(), [100]);
        assert_eq!(p.idle_ms(10_000), 10_000);
        assert_eq!(p.buffer_heap_bytes, 128 << 20);
    }

    #[test]
    fn low_heaps_fit_existing_maximum_piece_and_keep_alignment() {
        let p = Policy::from_name("low").unwrap();
        assert_eq!(p.buffer_heap_bytes, 64 << 20);
        assert!(p.buffer_heap_bytes >= 32 << 20);
        assert_eq!(p.buffer_heap_bytes % (64 << 10), 0);
        assert_eq!(p.idle_ms(10_000), 2_000);
        assert_eq!(p.idle_ms(1_000), 1_000);
        assert!(Policy::from_name("typo").is_none());
    }

    #[test]
    fn pipeline_prewarm_requires_explicit_on_demand_opt_in() {
        for name in ["", "default", "all"] {
            assert_eq!(parse_prewarm(name), Some(true));
        }
        assert_eq!(parse_prewarm("on-demand"), Some(false));
        assert_eq!(parse_prewarm("off"), None);
    }
}
