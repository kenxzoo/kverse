package files

import (
	"os"
	"path/filepath"
	"testing"
)

func newFS(t *testing.T) (*FS, string) {
	t.Helper()
	base := t.TempDir()
	root := filepath.Join(base, "srv")
	if err := os.MkdirAll(root, 0o755); err != nil {
		t.Fatal(err)
	}
	return &FS{Root: root, Denylist: []string{"*.secret", "locked"}}, base
}

func TestTraversalDitolak(t *testing.T) {
	f, base := newFS(t)
	if err := os.WriteFile(filepath.Join(base, "luar.txt"), []byte("x"), 0o644); err != nil {
		t.Fatal(err)
	}
	// ".." dinormalkan ke root, tidak pernah keluar
	got, err := f.Resolve("../../luar.txt")
	if err != nil {
		t.Fatal(err)
	}
	if !within(f.Root, got) {
		t.Fatalf("path keluar root: %s", got)
	}
	if _, _, err := f.Read("../luar.txt", 100); err == nil {
		t.Fatal("seharusnya gagal membaca file di luar root")
	}
}

func TestSymlinkKeluarDitolak(t *testing.T) {
	f, base := newFS(t)
	if err := os.WriteFile(filepath.Join(base, "rahasia.txt"), []byte("rahasia"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.Symlink(base, filepath.Join(f.Root, "tautan")); err != nil {
		t.Fatal(err)
	}
	if _, _, err := f.Read("/tautan/rahasia.txt", 100); err != ErrEscape {
		t.Fatalf("Read via symlink: err=%v, want ErrEscape", err)
	}
	if err := f.Write("/tautan/baru.txt", []byte("x")); err != ErrEscape {
		t.Fatalf("Write via symlink: err=%v, want ErrEscape", err)
	}
	if _, err := f.List("/tautan"); err != ErrEscape {
		t.Fatalf("List via symlink: err=%v, want ErrEscape", err)
	}
}

func TestTulisBacaHapus(t *testing.T) {
	f, _ := newFS(t)
	if err := f.Write("/a/../b.txt", []byte("halo")); err != nil {
		t.Fatal(err)
	}
	b, bin, err := f.Read("/b.txt", 100)
	if err != nil || bin || string(b) != "halo" {
		t.Fatalf("baca: %v %v %q", err, bin, b)
	}
	if err := f.Delete("/"); err != ErrDenied {
		t.Fatalf("hapus root harus ditolak: %v", err)
	}
	if err := f.Delete("/b.txt"); err != nil {
		t.Fatal(err)
	}
}

func TestDenylistDanKuota(t *testing.T) {
	f, _ := newFS(t)
	if err := f.Write("/kunci.secret", []byte("x")); err != ErrDenied {
		t.Fatalf("denylist: %v", err)
	}
	f.DiskLimit = 10
	f.DiskUsed = func() int64 { return 8 }
	if err := f.Write("/besar.txt", []byte("1234567890")); err != ErrDiskFull {
		t.Fatalf("kuota: %v", err)
	}
}

func TestUnggahChunk(t *testing.T) {
	f, _ := newFS(t)
	if err := f.WriteChunk("/u.bin", 0, []byte("abc"), false, 100); err != nil {
		t.Fatal(err)
	}
	if err := f.WriteChunk("/u.bin", 3, []byte("def"), true, 100); err != nil {
		t.Fatal(err)
	}
	b, _, err := f.Read("/u.bin", 100)
	if err != nil || string(b) != "abcdef" {
		t.Fatalf("hasil unggah: %v %q", err, b)
	}
	if err := f.WriteChunk("/x.bin", 0, make([]byte, 200), true, 100); err != ErrTooLarge {
		t.Fatalf("batas unggah: %v", err)
	}
}
