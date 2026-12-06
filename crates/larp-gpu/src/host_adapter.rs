//! Opt-in performance-ranked D3D12 adapter selection for hybrid laptops.

use windows::Win32::Graphics::Direct3D::D3D_FEATURE_LEVEL_12_0;
use windows::Win32::Graphics::Direct3D12::*;
use windows::Win32::Graphics::Dxgi::*;

/// The normal Windows default remains available. Laptop launchers can opt
/// into DXGI's performance ordering without editing a global driver profile.
/// An explicit request fails if no hardware device can be made; it never
/// silently switches to the software adapter.
pub(super) fn create_device() -> windows::core::Result<ID3D12Device> {
    let preference = std::env::var("LARP_GPU_PREFERENCE").unwrap_or_default();
    match preference.trim() {
        "" | "default" => {
            let mut device = None;
            // SAFETY: standard device creation with an owned output slot.
            unsafe { D3D12CreateDevice(None, D3D_FEATURE_LEVEL_12_0, &mut device)? };
            device.ok_or_else(windows::core::Error::empty)
        }
        "high-performance" => {
            // SAFETY: a valid factory flag and typed COM interface.
            let factory =
                unsafe { CreateDXGIFactory2::<IDXGIFactory6>(DXGI_CREATE_FACTORY_FLAGS(0))? };
            let mut index = 0;
            loop {
                // SAFETY: enumeration of live adapter interfaces from this factory.
                let adapter = match unsafe {
                    factory.EnumAdapterByGpuPreference::<IDXGIAdapter1>(
                        index,
                        DXGI_GPU_PREFERENCE_HIGH_PERFORMANCE,
                    )
                } {
                    Ok(adapter) => adapter,
                    Err(e) if e.code() == DXGI_ERROR_NOT_FOUND => break,
                    Err(e) => return Err(e),
                };
                index += 1;
                // SAFETY: the adapter is a live COM interface; the method owns its result.
                let desc = unsafe { adapter.GetDesc1()? };
                if desc.Flags & DXGI_ADAPTER_FLAG_SOFTWARE.0 as u32 != 0 {
                    continue;
                }
                let mut device = None;
                // SAFETY: live adapter and an owned output slot.
                match unsafe { D3D12CreateDevice(&adapter, D3D_FEATURE_LEVEL_12_0, &mut device) } {
                    Ok(()) => return device.ok_or_else(windows::core::Error::empty),
                    Err(e) => {
                        tracing::warn!(adapter_index = index - 1, error = %e, "host adapter: hardware device refused; trying the next performance-ranked adapter")
                    }
                }
            }
            Err(windows::core::Error::from_hresult(DXGI_ERROR_UNSUPPORTED))
        }
        _ => {
            tracing::error!(%preference, "host adapter: LARP_GPU_PREFERENCE must be default or high-performance");
            Err(windows::core::Error::from_hresult(
                windows::Win32::Foundation::E_INVALIDARG,
            ))
        }
    }
}
