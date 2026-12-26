#+build linux, darwin
package engine

import "core:c"
import "core:sys/posix"

when ODIN_OS == .Darwin {
	foreign import pthread "system:System"

	foreign pthread {
		pthread_get_stackaddr_np :: proc(t: posix.pthread_t) -> rawptr --- // the top: it grows down from there
		pthread_get_stacksize_np :: proc(t: posix.pthread_t) -> c.size_t ---
	}
} else {
	foreign import libc "system:c"

	foreign libc {
		pthread_getattr_np :: proc(t: posix.pthread_t, attr: ^posix.pthread_attr_t) -> c.int ---
	}
}

// Bytes of the thread's stack that are still free: how deep scripts can go depends on it (ks.Interp.native_stack).
stack_room :: proc() -> int {
	here: u8
	when ODIN_OS == .Darwin {
		me := posix.pthread_self()
		low := uintptr(pthread_get_stackaddr_np(me)) - uintptr(pthread_get_stacksize_np(me))
		return int(uintptr(&here) - low)
	} else {
		attr: posix.pthread_attr_t
		if pthread_getattr_np(posix.pthread_self(), &attr) != 0 { return 0 }
		defer posix.pthread_attr_destroy(&attr)
		base: [^]byte
		size: c.size_t
		posix.pthread_attr_getstack(&attr, &base, &size)
		return int(uintptr(&here) - uintptr(base))
	}
}
