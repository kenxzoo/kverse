// Paket files: operasi file aman yang dikunci ke satu direktori server.
package files

import (
	"errors"
	"io"
	"os"
	"path"
	"path/filepath"
	"sort"
	"strings"
	"syscall"
)

// Error yang dapat dikenali pemanggil.
var (
	ErrEscape   = errors.New("path keluar dari direktori server")
	ErrDenied   = errors.New("path ini dilindungi dan tidak boleh diubah")
	ErrDiskFull = errors.New("kuota disk server terlampaui")
	ErrTooLarge = errors.New("ukuran melebihi batas")
	ErrIsDir    = errors.New("path adalah direktori")
	ErrExists   = errors.New("sudah ada")
)

// FS mengelola satu direktori server.
type FS struct {
	Root     string
	Denylist []string
	UID, GID int
	// DiskUsed mengembalikan pemakaian disk saat ini (byte). Boleh nil.
	DiskUsed func() int64
	// DiskLimit batas lunak (byte); 0 = tanpa batas.
	DiskLimit int64
	// Batas ekstraksi (dari daemon.json); 0 = pakai default.
	ExtractMaxFiles int
	ExtractMaxBytes int64
}

// Entry satu baris daftar direktori.
type Entry struct {
	Name    string `json:"name"`
	IsDir   bool   `json:"isDir"`
	Size    int64  `json:"size"`
	MTime   int64  `json:"mtime"`
	Mode    string `json:"mode"`
	Symlink bool   `json:"symlink"`
}

func within(root, p string) bool {
	return p == root || strings.HasPrefix(p, root+string(os.PathSeparator))
}

// Clean menormalkan path relatif pengguna menjadi bentuk "/a/b" (tanpa "..").
func Clean(rel string) (string, error) {
	if strings.ContainsRune(rel, 0) {
		return "", ErrEscape
	}
	rel = strings.ReplaceAll(rel, "\\", "/")
	return path.Clean("/" + rel), nil
}

// Resolve mengubah path relatif menjadi path absolut nyata (symlink sudah diselesaikan)
// dan menolak bila hasilnya berada di luar Root. Bagian yang belum ada ditambahkan apa adanya.
func (f *FS) Resolve(rel string) (string, error) {
	p, err := Clean(rel)
	if err != nil {
		return "", err
	}
	rootReal, err := filepath.EvalSymlinks(f.Root)
	if err != nil {
		return "", err
	}
	abs := filepath.Join(rootReal, filepath.FromSlash(p))
	cur := abs
	var rest []string
	for {
		if _, err := os.Lstat(cur); err == nil {
			break
		}
		parent := filepath.Dir(cur)
		if parent == cur {
			break
		}
		rest = append([]string{filepath.Base(cur)}, rest...)
		cur = parent
	}
	real, err := filepath.EvalSymlinks(cur)
	if err != nil {
		return "", err
	}
	if !within(rootReal, real) {
		return "", ErrEscape
	}
	for _, r := range rest {
		real = filepath.Join(real, r)
	}
	return real, nil
}

// Denied memeriksa apakah path (relatif) cocok dengan pola denylist.
func (f *FS) Denied(rel string) bool {
	p, err := Clean(rel)
	if err != nil {
		return true
	}
	parts := strings.Split(strings.TrimPrefix(p, "/"), "/")
	for i := 1; i <= len(parts); i++ {
		sub := strings.Join(parts[:i], "/")
		for _, pat := range f.Denylist {
			if ok, _ := path.Match(strings.TrimPrefix(pat, "/"), sub); ok {
				return true
			}
			if ok, _ := path.Match(strings.TrimPrefix(pat, "/"), parts[i-1]); ok && !strings.Contains(pat, "/") {
				return true
			}
		}
	}
	return false
}

func (f *FS) chown(p string) {
	if f.UID != 0 || f.GID != 0 {
		_ = os.Lchown(p, f.UID, f.GID)
	}
}

func (f *FS) checkQuota(add int64) error {
	if f.DiskLimit > 0 && f.DiskUsed != nil && f.DiskUsed()+add > f.DiskLimit {
		return ErrDiskFull
	}
	return nil
}

// List mendaftar isi direktori (direktori lebih dulu, urut nama).
func (f *FS) List(rel string) ([]Entry, error) {
	real, err := f.Resolve(rel)
	if err != nil {
		return nil, err
	}
	st, err := os.Stat(real)
	if err != nil {
		return nil, err
	}
	if !st.IsDir() {
		return nil, errors.New("bukan direktori")
	}
	des, err := os.ReadDir(real)
	if err != nil {
		return nil, err
	}
	out := make([]Entry, 0, len(des))
	for _, de := range des {
		info, err := de.Info()
		if err != nil {
			continue
		}
		e := Entry{Name: de.Name(), IsDir: info.IsDir(), Size: info.Size(), MTime: info.ModTime().Unix(), Mode: info.Mode().Perm().String()}
		if info.Mode()&os.ModeSymlink != 0 {
			e.Symlink = true
			// symlink yang menunjuk keluar root ditandai tetapi tidak diikuti
			if tgt, err := filepath.EvalSymlinks(filepath.Join(real, de.Name())); err == nil {
				if ti, err := os.Stat(tgt); err == nil {
					e.IsDir = ti.IsDir()
				}
			}
		}
		out = append(out, e)
	}
	sort.Slice(out, func(i, j int) bool {
		if out[i].IsDir != out[j].IsDir {
			return out[i].IsDir
		}
		return strings.ToLower(out[i].Name) < strings.ToLower(out[j].Name)
	})
	return out, nil
}

// Read membaca file (maksimal max byte). binary=true bila tampak biner.
func (f *FS) Read(rel string, max int64) (data []byte, binary bool, err error) {
	real, err := f.Resolve(rel)
	if err != nil {
		return nil, false, err
	}
	st, err := os.Stat(real)
	if err != nil {
		return nil, false, err
	}
	if st.IsDir() {
		return nil, false, ErrIsDir
	}
	if st.Size() > max {
		return nil, false, ErrTooLarge
	}
	fh, err := os.Open(real)
	if err != nil {
		return nil, false, err
	}
	defer fh.Close()
	b, err := io.ReadAll(io.LimitReader(fh, max+1))
	if err != nil {
		return nil, false, err
	}
	head := b
	if len(head) > 8000 {
		head = head[:8000]
	}
	for _, c := range head {
		if c == 0 {
			return nil, true, nil
		}
	}
	return b, false, nil
}

// Write menulis/menimpa file. Komponen terakhir tidak boleh symlink (O_NOFOLLOW).
func (f *FS) Write(rel string, data []byte) error {
	if f.Denied(rel) {
		return ErrDenied
	}
	real, err := f.Resolve(rel)
	if err != nil {
		return err
	}
	if st, err := os.Lstat(real); err == nil {
		if st.IsDir() {
			return ErrIsDir
		}
		if err := f.checkQuota(int64(len(data)) - st.Size()); err != nil {
			return err
		}
	} else if err := f.checkQuota(int64(len(data))); err != nil {
		return err
	}
	fh, err := os.OpenFile(real, os.O_WRONLY|os.O_CREATE|os.O_TRUNC|syscall.O_NOFOLLOW, 0o644)
	if err != nil {
		return err
	}
	defer fh.Close()
	if _, err := fh.Write(data); err != nil {
		return err
	}
	f.chown(real)
	return nil
}

// Mkdir membuat direktori (beserta induk).
func (f *FS) Mkdir(rel string) error {
	if f.Denied(rel) {
		return ErrDenied
	}
	real, err := f.Resolve(rel)
	if err != nil {
		return err
	}
	if err := os.MkdirAll(real, 0o755); err != nil {
		return err
	}
	f.chown(real)
	return nil
}

// Delete menghapus file/direktori. Symlink dihapus tanpa diikuti. Root tidak boleh dihapus.
func (f *FS) Delete(rel string) error {
	p, err := Clean(rel)
	if err != nil {
		return err
	}
	if p == "/" {
		return ErrDenied
	}
	if f.Denied(rel) {
		return ErrDenied
	}
	real, err := f.Resolve(path.Dir(p))
	if err != nil {
		return err
	}
	target := filepath.Join(real, path.Base(p))
	st, err := os.Lstat(target)
	if err != nil {
		return err
	}
	if st.Mode()&os.ModeSymlink != 0 {
		return os.Remove(target)
	}
	return os.RemoveAll(target)
}

// Rename memindahkan file/direktori di dalam Root; tidak menimpa yang sudah ada.
func (f *FS) Rename(from, to string) error {
	if f.Denied(from) || f.Denied(to) {
		return ErrDenied
	}
	pf, err := Clean(from)
	if err != nil {
		return err
	}
	if pf == "/" {
		return ErrDenied
	}
	a, err := f.Resolve(path.Dir(pf))
	if err != nil {
		return err
	}
	src := filepath.Join(a, path.Base(pf))
	dst, err := f.Resolve(to)
	if err != nil {
		return err
	}
	if _, err := os.Lstat(dst); err == nil {
		return ErrExists
	}
	return os.Rename(src, dst)
}

// WriteChunk menerima potongan unggahan. Data ditulis ke berkas sementara lalu
// dipindah saat last=true. limit = batas total byte unggahan (0 = tanpa batas).
func (f *FS) WriteChunk(rel string, offset int64, data []byte, last bool, limit int64) error {
	if f.Denied(rel) {
		return ErrDenied
	}
	if limit > 0 && offset+int64(len(data)) > limit {
		return ErrTooLarge
	}
	real, err := f.Resolve(rel)
	if err != nil {
		return err
	}
	if st, err := os.Lstat(real); err == nil && st.IsDir() {
		return ErrIsDir
	}
	if err := f.checkQuota(int64(len(data))); err != nil {
		return err
	}
	part := filepath.Join(filepath.Dir(real), "."+filepath.Base(real)+".kvpart")
	flags := os.O_WRONLY | os.O_CREATE | syscall.O_NOFOLLOW
	if offset == 0 {
		flags |= os.O_TRUNC
	}
	fh, err := os.OpenFile(part, flags, 0o644)
	if err != nil {
		return err
	}
	st, err := fh.Stat()
	if err != nil {
		fh.Close()
		return err
	}
	if st.Size() != offset {
		fh.Close()
		return errors.New("offset unggahan tidak sesuai")
	}
	if _, err := fh.WriteAt(data, offset); err != nil {
		fh.Close()
		return err
	}
	if err := fh.Close(); err != nil {
		return err
	}
	f.chown(part)
	if last {
		return os.Rename(part, real)
	}
	return nil
}

// DirSize menghitung total byte file di bawah dir (symlink tidak diikuti).
func DirSize(dir string) int64 {
	var total int64
	_ = filepath.Walk(dir, func(_ string, info os.FileInfo, err error) error {
		if err != nil {
			return nil
		}
		if info.Mode().IsRegular() {
			total += info.Size()
		}
		return nil
	})
	return total
}

// ChownTree mengubah kepemilikan seluruh isi dir (tanpa mengikuti symlink).
func ChownTree(dir string, uid, gid int) {
	_ = filepath.Walk(dir, func(p string, _ os.FileInfo, err error) error {
		if err == nil {
			_ = os.Lchown(p, uid, gid)
		}
		return nil
	})
}
