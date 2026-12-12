// Paket files: ekstraksi arsip (.zip, .tar, .tar.gz/.tgz) dengan batas keamanan.
// Arsip dibaca sebagai aliran (streaming); tidak ada seluruh isi arsip yang dimuat ke memori.
package files

import (
	"archive/tar"
	"archive/zip"
	"compress/gzip"
	"context"
	"errors"
	"io"
	"io/fs"
	"os"
	"path"
	"path/filepath"
	"strings"
	"sync/atomic"
	"syscall"
)

// Batas default; nilai di FS (dari daemon.json) menggantikannya bila > 0.
const (
	DefaultExtractMaxFiles = 50000
	DefaultExtractMaxBytes = 4 << 30 // total byte hasil ekstrak
	bombMinSize            = 16 << 20
	bombMaxRatio           = 500 // ukuran/terkompresi; di atas ini dan >16 MB dianggap zip bomb
)

var (
	ErrArchive     = errors.New("arsip rusak atau tidak bisa dibaca")
	ErrUnsupported = errors.New("format belum didukung (gunakan .zip, .tar, .tar.gz, atau .tgz)")
	ErrBomb        = errors.New("arsip ditolak: rasio kompresi mencurigakan")
	ErrCanceled    = errors.New("operasi dibatalkan")
)

// Counter: penghitung progres yang aman dibaca dari goroutine lain (mis. saat polling job).
type Counter struct {
	Files   atomic.Int64
	Dirs    atomic.Int64
	Skipped atomic.Int64
	Bytes   atomic.Int64
}

// ExtractResult ringkasan hasil ekstraksi.
type ExtractResult struct {
	Files   int   `json:"files"`
	Dirs    int   `json:"dirs"`
	Skipped int   `json:"skipped"`
	Bytes   int64 `json:"bytes"`
}

type archEntry struct {
	name    string // relatif terhadap folder tujuan, sudah dibersihkan; "" = abaikan
	dir     bool
	regular bool
	link    bool // symlink/hardlink/perangkat: tidak pernah diekstrak
	size    int64
	csize   int64 // ukuran terkompresi (zip); 0 bila tidak diketahui
	mode    fs.FileMode
}

type opener func() (io.ReadCloser, error)

// archiveKind menentukan format dari nama file; "" bila tidak didukung.
func archiveKind(name string) string {
	n := strings.ToLower(name)
	switch {
	case strings.HasSuffix(n, ".zip"):
		return "zip"
	case strings.HasSuffix(n, ".tar.gz"), strings.HasSuffix(n, ".tgz"):
		return "tgz"
	case strings.HasSuffix(n, ".tar"):
		return "tar"
	}
	return ""
}

// cleanEntry membersihkan nama entri arsip. Awalan "/" dan ".." dihapus sehingga
// hasilnya selalu di bawah folder tujuan (mencegah zip-slip).
func cleanEntry(name string) string {
	name = strings.ReplaceAll(name, "\\", "/")
	if strings.ContainsRune(name, 0) {
		return ""
	}
	return strings.TrimPrefix(path.Clean("/"+name), "/")
}

// walkArchive memanggil fn untuk setiap entri. open hanya non-nil untuk file reguler.
func walkArchive(ctx context.Context, kind, src string, fn func(archEntry, opener) error) error {
	if kind == "zip" {
		zr, err := zip.OpenReader(src)
		if err != nil {
			return ErrArchive
		}
		defer zr.Close()
		for _, zf := range zr.File {
			if err := ctx.Err(); err != nil {
				return ErrCanceled
			}
			m := zf.Mode()
			e := archEntry{
				name:  cleanEntry(zf.Name),
				size:  int64(zf.UncompressedSize64),
				csize: int64(zf.CompressedSize64),
				mode:  m,
			}
			switch {
			case m&fs.ModeSymlink != 0:
				e.link = true
			case zf.FileInfo().IsDir():
				e.dir = true
			case m.IsRegular():
				e.regular = true
			default:
				e.link = true
			}
			var open opener
			if e.regular {
				zfile := zf
				open = func() (io.ReadCloser, error) { return zfile.Open() }
			}
			if err := fn(e, open); err != nil {
				return err
			}
		}
		return nil
	}

	fh, err := os.Open(src)
	if err != nil {
		return err
	}
	defer fh.Close()
	var rd io.Reader = fh
	if kind == "tgz" {
		gz, err := gzip.NewReader(fh)
		if err != nil {
			return ErrArchive
		}
		defer gz.Close()
		rd = gz
	}
	tr := tar.NewReader(rd)
	for {
		if err := ctx.Err(); err != nil {
			return ErrCanceled
		}
		h, err := tr.Next()
		if err == io.EOF {
			return nil
		}
		if err != nil {
			return ErrArchive
		}
		e := archEntry{name: cleanEntry(h.Name), size: h.Size, mode: h.FileInfo().Mode()}
		switch h.Typeflag {
		case tar.TypeDir:
			e.dir = true
		case tar.TypeReg, 0:
			e.regular = true
		default:
			e.link = true
		}
		var open opener
		if e.regular {
			open = func() (io.ReadCloser, error) { return io.NopCloser(tr), nil }
		}
		if err := fn(e, open); err != nil {
			return err
		}
	}
}

// ctxReader membatalkan pembacaan saat konteks selesai (untuk file besar).
type ctxReader struct {
	ctx context.Context
	r   io.Reader
}

func (c ctxReader) Read(p []byte) (int, error) {
	if err := c.ctx.Err(); err != nil {
		return 0, ErrCanceled
	}
	return c.r.Read(p)
}

// mkdirAllOwned membuat folder bertingkat di bawah base (base harus sudah ada)
// dan menyerahkan kepemilikan setiap folder baru ke pemilik server.
func (f *FS) mkdirAllOwned(base, dir string) error {
	rel, err := filepath.Rel(base, dir)
	if err != nil || rel == ".." || strings.HasPrefix(rel, ".."+string(os.PathSeparator)) {
		return ErrEscape
	}
	if rel == "." {
		return nil
	}
	cur := base
	for _, c := range strings.Split(rel, string(os.PathSeparator)) {
		cur = filepath.Join(cur, c)
		fi, err := os.Lstat(cur)
		if err == nil {
			if !fi.IsDir() {
				return ErrExists
			}
			continue
		}
		if !os.IsNotExist(err) {
			return err
		}
		if err := os.Mkdir(cur, 0o755); err != nil {
			return err
		}
		f.chown(cur)
	}
	return nil
}

func (f *FS) limits() (maxFiles int, maxBytes int64) {
	maxFiles, maxBytes = f.ExtractMaxFiles, f.ExtractMaxBytes
	if maxFiles <= 0 {
		maxFiles = DefaultExtractMaxFiles
	}
	if maxBytes <= 0 {
		maxBytes = DefaultExtractMaxBytes
	}
	return
}

// Extract mengekstrak arsip src (relatif terhadap root server) ke folder dest.
// Folder dest dibuat bila belum ada (dest kosong = root). Berkas dengan nama sama ditimpa.
// Symlink, hardlink, dan entri perangkat dilewati (dihitung di Skipped).
// Tahap 1 memvalidasi jumlah, ukuran, rasio, dan kuota sebelum ada yang ditulis.
// c (boleh nil) menerima progres yang bisa dibaca dari goroutine lain.
func (f *FS) Extract(ctx context.Context, src, dest string, c *Counter) (ExtractResult, error) {
	var res ExtractResult
	if c == nil {
		c = &Counter{}
	}
	if f.Denied(src) || f.Denied(dest) {
		return res, ErrDenied
	}
	kind := archiveKind(path.Base(src))
	if kind == "" {
		return res, ErrUnsupported
	}
	maxFiles, maxBytes := f.limits()
	srcReal, err := f.Resolve(src)
	if err != nil {
		return res, err
	}
	st, err := os.Lstat(srcReal)
	if err != nil {
		return res, err
	}
	if st.IsDir() {
		return res, ErrIsDir
	}
	if !st.Mode().IsRegular() {
		return res, ErrDenied
	}
	dpath, err := Clean(dest)
	if err != nil {
		return res, err
	}
	destReal, err := f.Resolve(dpath)
	if err != nil {
		return res, err
	}
	if fi, err := os.Lstat(destReal); err == nil && !fi.IsDir() {
		return res, ErrExists
	}
	rootReal, err := filepath.EvalSymlinks(f.Root)
	if err != nil {
		return res, err
	}

	// Tahap 1: validasi seluruh arsip tanpa menulis apa pun.
	var total int64
	var count int
	err = walkArchive(ctx, kind, srcReal, func(e archEntry, _ opener) error {
		count++
		if count > maxFiles {
			return ErrTooLarge
		}
		if e.size < 0 || e.size > maxBytes {
			return ErrTooLarge
		}
		if e.regular && e.name != "" {
			total += e.size
			if e.csize > 0 && e.size > bombMinSize && e.size/e.csize > bombMaxRatio {
				return ErrBomb
			}
			if total > maxBytes {
				return ErrTooLarge
			}
		}
		return nil
	})
	if err != nil {
		return res, err
	}
	if err := f.checkQuota(total); err != nil {
		return res, err
	}

	// Tahap 2: tulis entri satu per satu.
	if err := f.mkdirAllOwned(rootReal, destReal); err != nil {
		return res, err
	}
	err = walkArchive(ctx, kind, srcReal, func(e archEntry, open opener) error {
		if e.name == "" {
			return nil
		}
		if e.link {
			res.Skipped++
			c.Skipped.Add(1)
			return nil
		}
		rel := path.Join(dpath, e.name)
		if f.Denied(rel) {
			res.Skipped++
			c.Skipped.Add(1)
			return nil
		}
		target, err := f.Resolve(rel)
		if err != nil {
			return err
		}
		if e.dir {
			if err := f.mkdirAllOwned(rootReal, target); err != nil {
				return err
			}
			res.Dirs++
			c.Dirs.Add(1)
			return nil
		}
		if !e.regular {
			res.Skipped++
			c.Skipped.Add(1)
			return nil
		}
		if err := f.mkdirAllOwned(rootReal, filepath.Dir(target)); err != nil {
			return err
		}
		in, err := open()
		if err != nil {
			return err
		}
		defer in.Close()
		perm := e.mode.Perm() & 0o755
		if perm == 0 {
			perm = 0o644
		}
		// O_NOFOLLOW: bila tujuan berupa symlink, penulisan ditolak (tidak diikuti).
		out, err := os.OpenFile(target, os.O_WRONLY|os.O_CREATE|os.O_TRUNC|syscall.O_NOFOLLOW, perm)
		if err != nil {
			return err
		}
		n, err := io.Copy(out, io.LimitReader(ctxReader{ctx, in}, e.size+1))
		if cerr := out.Close(); err == nil {
			err = cerr
		}
		if err != nil {
			return err
		}
		if n != e.size {
			return ErrArchive
		}
		f.chown(target)
		res.Files++
		res.Bytes += n
		c.Files.Add(1)
		c.Bytes.Add(n)
		return nil
	})
	return res, err
}
