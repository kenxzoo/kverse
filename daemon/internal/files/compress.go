package files

import (
	"archive/zip"
	"io"
	"io/fs"
	"os"
	"path"
	"path/filepath"
	"strings"
	"syscall"
)

// Compress membuat arsip dari beberapa item. Format dipilih dari ekstensi tujuan:
// .zip atau .tar.gz (lainnya ditolak). Symlink disimpan sebagai tautan (tidak diikuti).
func (f *FS) Compress(rels []string, dest string) error {
	lower := strings.ToLower(dest)
	switch {
	case strings.HasSuffix(lower, ".zip"):
		return f.archiveZip(rels, dest)
	case strings.HasSuffix(lower, ".tar.gz"):
		return f.Archive(rels, dest)
	}
	return ErrUnsupported
}

type zipItem struct{ real, parent string }

// archiveZip menulis arsip zip ke tmp lalu mengganti nama, sama seperti Archive.
func (f *FS) archiveZip(rels []string, dest string) error {
	if len(rels) == 0 || len(rels) > 500 {
		return ErrTooLarge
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
	items := make([]zipItem, 0, len(rels))
	var total int64
	for _, rel := range rels {
		if f.Denied(rel) {
			return ErrDenied
		}
		p, err := Clean(rel)
		if err != nil || p == "/" {
			return ErrDenied
		}
		parentReal, err := f.Resolve(path.Dir(p))
		if err != nil {
			return err
		}
		real := filepath.Join(parentReal, path.Base(p))
		if _, err := os.Lstat(real); err != nil {
			return err
		}
		total += DirSize(real)
		items = append(items, zipItem{real: real, parent: parentReal})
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

	zw := zip.NewWriter(fh)
	for _, it := range items {
		werr := filepath.WalkDir(it.real, func(p string, d fs.DirEntry, werr error) error {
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
			if info.Mode()&os.ModeSymlink != 0 {
				return nil // symlink dilewati agar tidak ada tautan keluar root di arsip
			}
			rel, err := filepath.Rel(it.parent, p)
			if err != nil {
				return err
			}
			hdr, err := zip.FileInfoHeader(info)
			if err != nil {
				return err
			}
			hdr.Name = filepath.ToSlash(rel)
			if info.IsDir() {
				hdr.Name += "/"
				_, err := zw.CreateHeader(hdr)
				return err
			}
			if !info.Mode().IsRegular() {
				return nil
			}
			hdr.Method = zip.Deflate
			w, err := zw.CreateHeader(hdr)
			if err != nil {
				return err
			}
			src, err := os.Open(p)
			if err != nil {
				return err
			}
			_, err = io.Copy(w, src)
			_ = src.Close()
			return err
		})
		if werr != nil {
			return werr
		}
	}
	if err := zw.Close(); err != nil {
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
