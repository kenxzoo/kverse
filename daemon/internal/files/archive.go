// Paket files: arsip tar.gz dan pembacaan mentah (pratinjau gambar).
package files

import (
	"archive/tar"
	"compress/gzip"
	"errors"
	"io"
	"io/fs"
	"os"
	"path"
	"path/filepath"
	"syscall"
)

// ReadRaw membaca isi file apa adanya (untuk pratinjau biner). max = batas byte.
func (f *FS) ReadRaw(rel string, max int64) ([]byte, error) {
	real, err := f.Resolve(rel)
	if err != nil {
		return nil, err
	}
	st, err := os.Stat(real)
	if err != nil {
		return nil, err
	}
	if st.IsDir() {
		return nil, ErrIsDir
	}
	if st.Size() > max {
		return nil, ErrTooLarge
	}
	return os.ReadFile(real)
}

// Archive membuat arsip tar.gz dari beberapa item (file/folder) ke dest di dalam Root.
// Symlink diarsipkan sebagai tautan (target tidak diikuti), sehingga tidak bisa dipakai membaca luar root.
func (f *FS) Archive(rels []string, dest string) error {
	if len(rels) == 0 || len(rels) > 500 {
		return errors.New("pilih 1 sampai 500 item untuk diarsipkan")
	}
	if f.Denied(dest) {
		return ErrDenied
	}
	destReal, err := f.Resolve(dest)
	if err != nil {
		return err
	}
	if _, err := os.Lstat(destReal); err == nil {
		return ErrExists
	}

	type item struct{ real, parent string }
	items := make([]item, 0, len(rels))
	var total int64
	for _, rel := range rels {
		if f.Denied(rel) {
			return ErrDenied
		}
		p, err := Clean(rel)
		if err != nil || p == "/" {
			return ErrDenied
		}
		// Induk diselesaikan (harus tetap di root); item terakhir TIDAK diikuti bila symlink,
		// jadi symlink diarsipkan sebagai tautan dengan namanya sendiri.
		parentReal, err := f.Resolve(path.Dir(p))
		if err != nil {
			return err
		}
		real := filepath.Join(parentReal, path.Base(p))
		if _, err := os.Lstat(real); err != nil {
			return err
		}
		total += DirSize(real)
		items = append(items, item{real: real, parent: parentReal})
	}
	if err := f.checkQuota(total); err != nil {
		return err
	}

	tmp := destReal + ".kvpart"
	fh, err := os.OpenFile(tmp, os.O_WRONLY|os.O_CREATE|os.O_TRUNC|syscall.O_NOFOLLOW, 0o644)
	if err != nil {
		return err
	}
	done := false
	defer func() {
		_ = fh.Close()
		if !done {
			_ = os.Remove(tmp)
		}
	}()

	gz := gzip.NewWriter(fh)
	tw := tar.NewWriter(gz)
	for _, it := range items {
		werr := filepath.WalkDir(it.real, func(p string, _ fs.DirEntry, werr error) error {
			if werr != nil {
				return werr
			}
			if p == destReal || p == tmp {
				return nil
			}
			info, err := os.Lstat(p)
			if err != nil {
				return err
			}
			var link string
			if info.Mode()&os.ModeSymlink != 0 {
				link, err = os.Readlink(p)
				if err != nil {
					return err
				}
			}
			hdr, err := tar.FileInfoHeader(info, link)
			if err != nil {
				return err
			}
			rel, err := filepath.Rel(it.parent, p)
			if err != nil {
				return err
			}
			hdr.Name = filepath.ToSlash(rel)
			if info.IsDir() {
				hdr.Name += "/"
			}
			if err := tw.WriteHeader(hdr); err != nil {
				return err
			}
			if info.Mode().IsRegular() {
				src, err := os.Open(p)
				if err != nil {
					return err
				}
				_, err = io.Copy(tw, src)
				_ = src.Close()
				return err
			}
			return nil
		})
		if werr != nil {
			return werr
		}
	}
	if err := tw.Close(); err != nil {
		return err
	}
	if err := gz.Close(); err != nil {
		return err
	}
	if err := fh.Close(); err != nil {
		return err
	}
	if err := os.Rename(tmp, destReal); err != nil {
		return err
	}
	done = true
	f.chown(destReal)
	return nil
}
