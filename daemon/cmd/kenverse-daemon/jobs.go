package main

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"errors"
	"fmt"
	"log"
	"sync"
	"time"

	"kenverse/daemon/internal/files"
)

// Job operasi panjang (ekstrak) yang berjalan di latar belakang. Panel mem-polling statusnya,
// sehingga permintaan RPC tidak menunggu sampai ekstraksi selesai (tidak kena timeout RPC).
const (
	jobTimeout    = 30 * time.Minute
	jobKeepFor    = 15 * time.Minute
	maxActiveJobs = 4
)

type job struct {
	id       string
	serverID string
	cancel   context.CancelFunc
	counter  *files.Counter

	mu           sync.Mutex
	state        string // running | done | failed | canceled
	userCanceled bool
	result       files.ExtractResult
	err          error
	finished     time.Time
}

var jobReg = struct {
	sync.Mutex
	m map[string]*job
}{m: map[string]*job{}}

func newJobID() string {
	b := make([]byte, 12)
	_, _ = rand.Read(b)
	return hex.EncodeToString(b)
}

// gcJobsLocked membuang job yang sudah selesai lebih lama dari jobKeepFor. Pemanggil memegang jobReg.
func gcJobsLocked() {
	for id, j := range jobReg.m {
		j.mu.Lock()
		old := j.state != "running" && time.Since(j.finished) > jobKeepFor
		j.mu.Unlock()
		if old {
			delete(jobReg.m, id)
		}
	}
}

// startExtract menjalankan ekstraksi di goroutine dan mengembalikan id job.
func startExtract(serverID string, fsys *files.FS, src, dest string) (string, error) {
	jobReg.Lock()
	defer jobReg.Unlock()
	gcJobsLocked()
	active := 0
	for _, j := range jobReg.m {
		j.mu.Lock()
		if j.state == "running" {
			active++
		}
		j.mu.Unlock()
	}
	if active >= maxActiveJobs {
		return "", rpcErr{"busy", "terlalu banyak operasi berjalan; tunggu sebentar"}
	}
	ctx, cancel := context.WithTimeout(context.Background(), jobTimeout)
	j := &job{id: newJobID(), serverID: serverID, cancel: cancel, counter: &files.Counter{}, state: "running"}
	jobReg.m[j.id] = j

	go func() {
		defer cancel()
		var res files.ExtractResult
		var err error
		func() {
			defer func() {
				if r := recover(); r != nil {
					log.Printf("panic saat ekstrak: %v", r)
					err = rpcErr{"internal", "operasi file gagal"}
				}
			}()
			res, err = fsys.Extract(ctx, src, dest, j.counter)
		}()

		j.mu.Lock()
		defer j.mu.Unlock()
		j.finished = time.Now()
		j.result = res
		switch {
		case err == nil:
			j.state = "done"
		case j.userCanceled:
			j.state = "canceled"
			j.err = rpcErr{"canceled", "operasi dibatalkan"}
		case errors.Is(ctx.Err(), context.DeadlineExceeded):
			j.state = "failed"
			j.err = rpcErr{"timeout", "ekstraksi melewati batas waktu " + fmt.Sprint(int(jobTimeout.Minutes())) + " menit"}
		default:
			j.state = "failed"
			j.err = fsErr(err)
		}
	}()
	return j.id, nil
}

func findJob(id, serverID string) (*job, error) {
	jobReg.Lock()
	j := jobReg.m[id]
	jobReg.Unlock()
	if j == nil || j.serverID != serverID {
		return nil, rpcErr{"not_found", "operasi tidak ditemukan atau sudah kedaluwarsa"}
	}
	return j, nil
}

// jobStatus mengembalikan progres job. Hasil akhir dan error disertakan setelah job selesai.
func jobStatus(id, serverID string) (map[string]any, error) {
	j, err := findJob(id, serverID)
	if err != nil {
		return nil, err
	}
	j.mu.Lock()
	defer j.mu.Unlock()
	out := map[string]any{
		"jobId":   id,
		"state":   j.state,
		"files":   j.counter.Files.Load(),
		"dirs":    j.counter.Dirs.Load(),
		"skipped": j.counter.Skipped.Load(),
		"bytes":   j.counter.Bytes.Load(),
	}
	if j.state == "done" {
		out["files"] = j.result.Files
		out["dirs"] = j.result.Dirs
		out["skipped"] = j.result.Skipped
		out["bytes"] = j.result.Bytes
	}
	if j.err != nil {
		out["code"] = errCode(j.err)
		out["message"] = j.err.Error()
	}
	return out, nil
}

// cancelJob meminta pembatalan job yang masih berjalan. File yang sudah ditulis tidak dihapus.
func cancelJob(id, serverID string) error {
	j, err := findJob(id, serverID)
	if err != nil {
		return err
	}
	j.mu.Lock()
	defer j.mu.Unlock()
	if j.state == "running" {
		j.userCanceled = true
		j.cancel()
	}
	return nil
}
