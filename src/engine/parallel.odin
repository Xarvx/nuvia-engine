package engine

import "core:os"
import "core:sync"
import "core:thread"

// Splits work on the rows of an image between a few threads that stay asleep the rest of the time. Used by the software 3D
// renderer. Every row must be independent of the others, so the result never depends on how many threads there are.

@(private = "file") MAX_WORKERS :: 7 // besides the thread that asks
@(private = "file") STRIP :: 16      // rows taken at a time

@(private = "file")
Rows_Job :: struct {
	work:       proc(data: rawptr, y0, y1: int),
	data:       rawptr,
	rows:       int,
	strip:      int,
	next:       int, // atomic
	start:      [MAX_WORKERS]sync.Sema,
	done:       sync.Sema,
	workers:    int,
	ready:      bool,
}
@(private = "file") job: Rows_Job

@(private = "file")
take_rows :: proc() {
	for {
		y := sync.atomic_add(&job.next, job.strip)
		if y >= job.rows { return }
		job.work(job.data, y, min(y + job.strip, job.rows))
	}
}

@(private = "file")
worker :: proc(index: int) {
	for {
		sync.sema_wait(&job.start[index])
		take_rows()
		sync.sema_post(&job.done)
	}
}

// Calls work(data, y0, y1) until rows 0..<rows are done. `work` must not allocate. One caller at a time.
@(private)
parallel_rows :: proc(rows: int, data: rawptr, work: proc(data: rawptr, y0, y1: int), strip := STRIP) {
	if !job.ready {
		job.ready = true
		for i in 0 ..< clamp(os.get_processor_core_count() - 1, 0, MAX_WORKERS) {
			if thread.create_and_start_with_poly_data(i, worker, self_cleanup = true) == nil { break }
			job.workers += 1
		}
	}
	job.work, job.data, job.rows, job.strip = work, data, rows, strip
	sync.atomic_store(&job.next, 0)
	for i in 0 ..< job.workers { sync.sema_post(&job.start[i]) }
	take_rows()
	for _ in 0 ..< job.workers { sync.sema_wait(&job.done) }
}
