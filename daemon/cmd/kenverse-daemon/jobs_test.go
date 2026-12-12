package main

import (
	"archive/zip"
	"bytes"
	"os"
	"path/filepath"
	"testing"
	"time"

	"kenverse/daemon/internal/files"
)

func zipKecil(t *testing.T, p string) {
	t.Helper()
	var buf bytes.Buffer
	zw := zip.NewWriter(&buf)
	w, err := zw.Create("a.txt")
	if err != nil {
		t.Fatal(err)
	}
	if _, err := w.Write([]byte("halo")); err != nil {
		t.Fatal(err)
	}
	if err := zw.Close(); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(p, buf.Bytes(), 0o644); err != nil {
		t.Fatal(err)
	}
}

// tunggu sampai job tidak lagi "running" (maks 5 detik)
func tungguJob(t *testing.T, id, server string) map[string]any {
	t.Helper()
	for i := 0; i < 500; i++ {
		st, err := jobStatus(id, server)
		if err != nil {
			t.Fatal(err)
		}
		if st["state"] != "running" {
			return st
		}
		time.Sleep(10 * time.Millisecond)
	}
	t.Fatal("job tidak selesai dalam 5 detik")
	return nil
}

func TestJobEkstrakSelesai(t *testing.T) {
	root := filepath.Join(t.TempDir(), "srv")
	if err := os.MkdirAll(root, 0o755); err != nil {
		t.Fatal(err)
	}
	zipKecil(t, filepath.Join(root, "p.zip"))
	fsys := &files.FS{Root: root}
	id, err := startExtract("srv-1", fsys, "p.zip", "/o")
	if err != nil {
		t.Fatal(err)
	}
	st := tungguJob(t, id, "srv-1")
	if st["state"] != "done" || st["files"] != 1 {
		t.Fatalf("status tidak sesuai: %+v", st)
	}
	// job milik server lain tidak boleh terbaca
	if _, err := jobStatus(id, "srv-2"); err == nil {
		t.Fatal("job server lain seharusnya tidak ditemukan")
	}
}

func TestJobDibatalkan(t *testing.T) {
	root := filepath.Join(t.TempDir(), "srv")
	if err := os.MkdirAll(root, 0o755); err != nil {
		t.Fatal(err)
	}
	zipKecil(t, filepath.Join(root, "p.zip"))
	fsys := &files.FS{Root: root}
	id, err := startExtract("srv-1", fsys, "p.zip", "/o")
	if err != nil {
		t.Fatal(err)
	}
	// membatalkan job yang sudah selesai tidak mengubah statusnya
	_ = cancelJob(id, "srv-1")
	st := tungguJob(t, id, "srv-1")
	if st["state"] != "done" && st["state"] != "canceled" {
		t.Fatalf("state tidak valid: %+v", st)
	}
}
