package files

import (
	"archive/tar"
	"compress/gzip"
	"io"
	"os"
	"path/filepath"
	"testing"
)

// Arsip berisi folder, file, dan symlink (disimpan sebagai tautan, tidak diikuti).
func TestArchiveIsiDanSymlink(t *testing.T) {
	f, base := newFS(t)
	root := f.Root
	if err := os.MkdirAll(filepath.Join(root, "a"), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(root, "a", "b.txt"), []byte("halo"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(root, "c.txt"), []byte("c"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.Symlink(filepath.Join(base, "luar.txt"), filepath.Join(root, "link")); err != nil {
		t.Fatal(err)
	}
	if err := f.Archive([]string{"a", "c.txt", "link"}, "pack.tar.gz"); err != nil {
		t.Fatalf("archive gagal: %v", err)
	}
	fh, err := os.Open(filepath.Join(root, "pack.tar.gz"))
	if err != nil {
		t.Fatal(err)
	}
	defer fh.Close()
	gz, err := gzip.NewReader(fh)
	if err != nil {
		t.Fatal(err)
	}
	tr := tar.NewReader(gz)
	seen := map[string]byte{}
	var isiB string
	for {
		h, err := tr.Next()
		if err == io.EOF {
			break
		}
		if err != nil {
			t.Fatal(err)
		}
		seen[h.Name] = h.Typeflag
		if h.Name == "a/b.txt" {
			b, _ := io.ReadAll(tr)
			isiB = string(b)
		}
		if h.Name == "link" && h.Linkname != filepath.Join(base, "luar.txt") {
			t.Fatalf("symlink tidak disimpan sebagai tautan: %q", h.Linkname)
		}
	}
	for _, want := range []string{"a/", "a/b.txt", "c.txt", "link"} {
		if _, ok := seen[want]; !ok {
			t.Fatalf("entri %q tidak ada di arsip: %v", want, seen)
		}
	}
	if seen["link"] != tar.TypeSymlink {
		t.Fatalf("link bukan symlink di arsip")
	}
	if isiB != "halo" {
		t.Fatalf("isi a/b.txt salah: %q", isiB)
	}
}

func TestArchiveTolakTraversalDanTimpa(t *testing.T) {
	f, _ := newFS(t)
	if err := os.WriteFile(filepath.Join(f.Root, "x.txt"), []byte("x"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := f.Archive([]string{"../../etc"}, "p.tar.gz"); err == nil {
		t.Fatal("path traversal seharusnya ditolak")
	}
	if err := f.Archive(nil, "p.tar.gz"); err == nil {
		t.Fatal("daftar kosong seharusnya ditolak")
	}
	if err := f.Archive([]string{"x.txt"}, "p.tar.gz"); err != nil {
		t.Fatalf("archive awal gagal: %v", err)
	}
	if err := f.Archive([]string{"x.txt"}, "p.tar.gz"); err == nil {
		t.Fatal("tujuan yang sudah ada seharusnya ditolak (tidak menimpa)")
	}
	if _, err := os.Stat(filepath.Join(f.Root, "p.tar.gz.kvpart")); err == nil {
		t.Fatal("file sementara .kvpart tertinggal")
	}
}
