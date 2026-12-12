package files

import (
	"archive/tar"
	"archive/zip"
	"bytes"
	"compress/gzip"
	"context"
	"os"
	"path/filepath"
	"testing"
)

type entriZip struct{ nama, isi string }

func tulisZip(t *testing.T, p string, entri []entriZip) {
	t.Helper()
	var buf bytes.Buffer
	zw := zip.NewWriter(&buf)
	for _, e := range entri {
		w, err := zw.Create(e.nama)
		if err != nil {
			t.Fatal(err)
		}
		if e.isi != "" {
			if _, err := w.Write([]byte(e.isi)); err != nil {
				t.Fatal(err)
			}
		}
	}
	if err := zw.Close(); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(p, buf.Bytes(), 0o644); err != nil {
		t.Fatal(err)
	}
}

func ekstrak(t *testing.T, f *FS, src, dest string) (ExtractResult, error) {
	t.Helper()
	return f.Extract(context.Background(), src, dest, nil)
}

// ZIP normal: folder, file bertingkat, dan folder tujuan yang belum ada dibuat otomatis.
func TestExtractZipNormal(t *testing.T) {
	f, _ := newFS(t)
	tulisZip(t, filepath.Join(f.Root, "pack.zip"), []entriZip{{"dir/", ""}, {"dir/sub/a.txt", "halo"}})
	res, err := ekstrak(t, f, "pack.zip", "/baru/tujuan")
	if err != nil {
		t.Fatalf("extract gagal: %v", err)
	}
	if res.Files != 1 || res.Dirs != 1 { // "dir/sub/" tidak punya entri sendiri di zip
		t.Fatalf("hasil tidak sesuai: %+v", res)
	}
	b, err := os.ReadFile(filepath.Join(f.Root, "baru", "tujuan", "dir", "sub", "a.txt"))
	if err != nil || string(b) != "halo" {
		t.Fatalf("isi salah: %q %v", b, err)
	}
}

// Zip-slip: nama "../" dan absolut tetap berada di folder tujuan.
func TestExtractZipAmanDariTraversal(t *testing.T) {
	f, base := newFS(t)
	tulisZip(t, filepath.Join(f.Root, "pack.zip"), []entriZip{
		{"../evil.txt", "x"},
		{"/abs.txt", "y"},
	})
	res, err := ekstrak(t, f, "pack.zip", "/out")
	if err != nil {
		t.Fatalf("extract gagal: %v", err)
	}
	if res.Files != 2 {
		t.Fatalf("files=%d", res.Files)
	}
	if _, err := os.Stat(filepath.Join(base, "evil.txt")); err == nil {
		t.Fatal("traversal keluar dari root")
	}
	if _, err := os.Stat(filepath.Join(f.Root, "out", "evil.txt")); err != nil {
		t.Fatal("evil.txt seharusnya ada di folder tujuan")
	}
}

// Symlink di tar.gz dilewati, bukan dibuat.
func TestExtractTarGzLewatiSymlink(t *testing.T) {
	f, base := newFS(t)
	var buf bytes.Buffer
	gz := gzip.NewWriter(&buf)
	tw := tar.NewWriter(gz)
	must := func(err error) {
		t.Helper()
		if err != nil {
			t.Fatal(err)
		}
	}
	must(tw.WriteHeader(&tar.Header{Name: "d/", Typeflag: tar.TypeDir, Mode: 0o755}))
	must(tw.WriteHeader(&tar.Header{Name: "d/x.txt", Typeflag: tar.TypeReg, Mode: 0o644, Size: 3}))
	_, err := tw.Write([]byte("isi"))
	must(err)
	must(tw.WriteHeader(&tar.Header{Name: "link", Typeflag: tar.TypeSymlink, Linkname: filepath.Join(base, "luar.txt")}))
	must(tw.Close())
	must(gz.Close())
	must(os.WriteFile(filepath.Join(f.Root, "pack.tgz"), buf.Bytes(), 0o644))

	res, err := ekstrak(t, f, "pack.tgz", "/t")
	if err != nil {
		t.Fatalf("extract gagal: %v", err)
	}
	if res.Files != 1 || res.Skipped != 1 {
		t.Fatalf("hasil tidak sesuai: %+v", res)
	}
	if _, err := os.Lstat(filepath.Join(f.Root, "t", "link")); err == nil {
		t.Fatal("symlink seharusnya tidak dibuat")
	}
}

// Zip bomb: 20 MB nol terkompresi jadi ~20 KB (rasio >500) harus ditolak sebelum menulis.
func TestExtractZipBombDitolak(t *testing.T) {
	f, _ := newFS(t)
	var buf bytes.Buffer
	zw := zip.NewWriter(&buf)
	w, err := zw.Create("bomb.bin")
	if err != nil {
		t.Fatal(err)
	}
	chunk := make([]byte, 1<<20)
	for i := 0; i < 20; i++ {
		if _, err := w.Write(chunk); err != nil {
			t.Fatal(err)
		}
	}
	if err := zw.Close(); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(f.Root, "bomb.zip"), buf.Bytes(), 0o644); err != nil {
		t.Fatal(err)
	}
	if _, err := ekstrak(t, f, "bomb.zip", "/b"); err != ErrBomb {
		t.Fatalf("seharusnya ErrBomb, dapat %v", err)
	}
	if _, err := os.Stat(filepath.Join(f.Root, "b", "bomb.bin")); err == nil {
		t.Fatal("tidak boleh ada file yang ditulis")
	}
}

// Batas total byte: ukuran melebihi ExtractMaxBytes ditolak.
func TestExtractBatasTotalByte(t *testing.T) {
	f, _ := newFS(t)
	f.ExtractMaxBytes = 4
	tulisZip(t, filepath.Join(f.Root, "p.zip"), []entriZip{{"a", "123"}, {"b", "456"}})
	if _, err := ekstrak(t, f, "p.zip", "/x"); err != ErrTooLarge {
		t.Fatalf("seharusnya ErrTooLarge, dapat %v", err)
	}
}

// Batas jumlah file: melebihi ExtractMaxFiles ditolak.
func TestExtractBatasJumlahFile(t *testing.T) {
	f, _ := newFS(t)
	f.ExtractMaxFiles = 2
	tulisZip(t, filepath.Join(f.Root, "p.zip"), []entriZip{{"a", "1"}, {"b", "2"}, {"c", "3"}})
	if _, err := ekstrak(t, f, "p.zip", "/x"); err != ErrTooLarge {
		t.Fatalf("seharusnya ErrTooLarge, dapat %v", err)
	}
}

// Kuota disk: total melebihi kuota ditolak sebelum menulis.
func TestExtractKuotaDisk(t *testing.T) {
	f, _ := newFS(t)
	f.DiskLimit = 5
	f.DiskUsed = func() int64 { return 0 }
	tulisZip(t, filepath.Join(f.Root, "p.zip"), []entriZip{{"a", "123456789"}})
	if _, err := ekstrak(t, f, "p.zip", "/x"); err != ErrDiskFull {
		t.Fatalf("seharusnya ErrDiskFull, dapat %v", err)
	}
}

// File bernama sama ditimpa.
func TestExtractMenimpaFile(t *testing.T) {
	f, _ := newFS(t)
	if err := os.MkdirAll(filepath.Join(f.Root, "x"), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(f.Root, "x", "a.txt"), []byte("lama lebih panjang"), 0o644); err != nil {
		t.Fatal(err)
	}
	tulisZip(t, filepath.Join(f.Root, "p.zip"), []entriZip{{"a.txt", "baru"}})
	if _, err := ekstrak(t, f, "p.zip", "/x"); err != nil {
		t.Fatalf("extract gagal: %v", err)
	}
	b, _ := os.ReadFile(filepath.Join(f.Root, "x", "a.txt"))
	if string(b) != "baru" {
		t.Fatalf("file tidak ditimpa: %q", b)
	}
}

// Arsip rusak dan format tidak didukung.
func TestExtractArsipRusakDanFormat(t *testing.T) {
	f, _ := newFS(t)
	if err := os.WriteFile(filepath.Join(f.Root, "rusak.zip"), []byte("bukan zip"), 0o644); err != nil {
		t.Fatal(err)
	}
	if _, err := ekstrak(t, f, "rusak.zip", "/x"); err != ErrArchive {
		t.Fatalf("seharusnya ErrArchive, dapat %v", err)
	}
	if err := os.WriteFile(filepath.Join(f.Root, "data.rar"), []byte("xx"), 0o644); err != nil {
		t.Fatal(err)
	}
	if _, err := ekstrak(t, f, "data.rar", "/y"); err != ErrUnsupported {
		t.Fatalf("seharusnya ErrUnsupported, dapat %v", err)
	}
	if _, err := os.Stat(filepath.Join(f.Root, "y")); err == nil {
		t.Fatal("folder tujuan tidak boleh dibuat untuk format tak didukung")
	}
}

// Pembatalan: konteks yang sudah batal menghentikan ekstraksi tanpa menulis.
func TestExtractDibatalkan(t *testing.T) {
	f, _ := newFS(t)
	tulisZip(t, filepath.Join(f.Root, "p.zip"), []entriZip{{"a", "1"}})
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	if _, err := f.Extract(ctx, "p.zip", "/x", nil); err != ErrCanceled {
		t.Fatalf("seharusnya ErrCanceled, dapat %v", err)
	}
	if _, err := os.Stat(filepath.Join(f.Root, "x", "a")); err == nil {
		t.Fatal("tidak boleh ada file setelah dibatalkan")
	}
}

// Kompres: zip hasil Compress bisa diekstrak lagi dengan isi yang sama.
func TestCompressZipRoundTrip(t *testing.T) {
	f, _ := newFS(t)
	if err := os.MkdirAll(filepath.Join(f.Root, "src", "in"), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(f.Root, "src", "in", "b.txt"), []byte("bulat"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := f.Compress([]string{"src"}, "out.zip"); err != nil {
		t.Fatalf("compress gagal: %v", err)
	}
	if _, err := ekstrak(t, f, "out.zip", "/hasil"); err != nil {
		t.Fatalf("extract hasil kompres gagal: %v", err)
	}
	b, err := os.ReadFile(filepath.Join(f.Root, "hasil", "src", "in", "b.txt"))
	if err != nil || string(b) != "bulat" {
		t.Fatalf("isi hasil salah: %q %v", b, err)
	}
	if err := f.Compress([]string{"src"}, "out.rar"); err != ErrUnsupported {
		t.Fatalf("format tak didukung harus ditolak: %v", err)
	}
}
