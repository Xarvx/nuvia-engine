package engine

import "core:os"
import "core:sync"
import "core:thread"

// Splits a job between a few threads that stay asleep the rest of the time: the rows of an image, or the pieces of the meshes. Used by
// the software 3D renderer. Every part must be independent of the others, so the result never depends on how many threads there are.

@(private = "file") MAX_WORKERS :: 7 // besides the thread that asks
@(private = "file") STRIP :: 16      // parts taken at a time

@(private = "file")
Job :: struct {
	work:       proc(data: rawptr, from, to: int),
	data:       rawptr,
	count:      int,
	strip:      int,
	next:       int, // atomic
	start:      [MAX_WORKERS]sync.Sema,
	done:       sync.Sema,
	workers:    int,
	ready:      bool,
}
@(private = "file") job: Job

@(private = "file")
take_some :: proc() {
	for {
		i := sync.atomic_add(&job.next, job.strip)
		if i >= job.count { return }
		job.work(job.data, i, min(i + job.strip, job.count))
	}
}

@(private = "file")
worker :: proc(index: int) {
	for {
		sync.sema_wait(&job.start[index])
		take_some()
		sync.sema_post(&job.done)
	}
}

// Calls work(data, from, to) until 0..<count are done. `work` must not allocate. One caller at a time.
@(private)
in_parallel :: proc(count: int, data: rawptr, work: proc(data: rawptr, from, to: int), strip := STRIP) {
	if !job.ready {
		job.ready = true
		for i in 0 ..< clamp(os.get_processor_core_count() - 1, 0, MAX_WORKERS) {
			if thread.create_and_start_with_poly_data(i, worker, self_cleanup = true) == nil { break }
			job.workers += 1
		}
	}
	job.work, job.data, job.count, job.strip = work, data, count, strip
	sync.atomic_store(&job.next, 0)
	for i in 0 ..< job.workers { sync.sema_post(&job.start[i]) }
	take_some()
	for _ in 0 ..< job.workers { sync.sema_wait(&job.done) }
}
