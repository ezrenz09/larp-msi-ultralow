// Hardware smoke test of the exact helper used by host.rs, without game code.
// Compile against the already built windows/tracing dependencies (see results).
#[path = "../../crates/larp-gpu/src/host_adapter.rs"]
mod adapter;

use windows::Win32::Graphics::Dxgi::*;

fn main() -> windows::core::Result<()> {
    let device = adapter::create_device()?;
    // SAFETY: typed COM calls with a live device/adapter and owned result.
    let desc = unsafe {
        CreateDXGIFactory2::<IDXGIFactory4>(DXGI_CREATE_FACTORY_FLAGS(0))?
            .EnumAdapterByLuid::<IDXGIAdapter1>(device.GetAdapterLuid())?
            .GetDesc1()?
    };
    let end = desc
        .Description
        .iter()
        .position(|&c| c == 0)
        .unwrap_or(desc.Description.len());
    println!(
        "adapter={} vendor={:#x} dedicated_vram_mib={}",
        String::from_utf16_lossy(&desc.Description[..end]),
        desc.VendorId,
        desc.DedicatedVideoMemory >> 20
    );
    if std::env::args().any(|arg| arg == "--expect-nvidia") {
        assert_eq!(
            desc.VendorId, 0x10de,
            "the laptop profile must select NVIDIA"
        );
        // DXGI excludes some reserved VRAM; nvidia-smi reports physical total.
        assert!(desc.DedicatedVideoMemory >= 3 << 30);
    }
    Ok(())
}
