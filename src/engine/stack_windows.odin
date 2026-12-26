package engine

foreign import kernel32 "system:Kernel32.lib"

@(default_calling_convention = "system")
foreign kernel32 {
	GetCurrentThreadStackLimits :: proc(low, high: ^uintptr) ---
}

// Bytes of the thread's stack that are still free: how deep scripts can go depends on it (ks.Interp.native_stack).
stack_room :: proc() -> int {
	low, high: uintptr
	GetCurrentThreadStackLimits(&low, &high)
	return int(uintptr(&low) - low)
}
