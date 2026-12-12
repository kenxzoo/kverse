package main

import (
	"encoding/base64"
	"encoding/json"
	"errors"
	"os"
	"unicode/utf8"

	"kenverse/daemon/internal/files"
)

// protocolVersion dinaikkan setiap ada perubahan tipe/format pesan.
// Panel (lib/protocol.ts) harus memakai nilai yang sama; bila tidak, panel meminta node diperbarui.
const protocolVersion = 3

const (
	maxEditBytes  = 2 << 20
	maxWriteBytes = 10 << 20
)

// rpcErr: error dengan kode mesin. Panel memetakan kode ini ke pesan Indonesia.
type rpcErr struct {
	Code string
	Msg  string
}

func (e rpcErr) Error() string { return e.Msg }

// errCode mengambil kode error untuk balasan ke panel.
func errCode(err error) string {
	var re rpcErr
	if errors.As(err, &re) {
		return re.Code
	}
	var es errString
	if errors.As(err, &es) {
		return "invalid"
	}
	return "internal"
}

// fsErr menerjemahkan error file ke kode + pesan aman (tanpa membocorkan path host).
func fsErr(err error) error {
	switch {
	case errors.Is(err, files.ErrEscape):
		return rpcErr{"escape", "path keluar dari direktori server"}
	case errors.Is(err, files.ErrDenied):
		return rpcErr{"denied", "path ini dilindungi dan tidak boleh diubah"}
	case errors.Is(err, files.ErrDiskFull):
		return rpcErr{"disk_full", "kuota disk server terlampaui"}
	case errors.Is(err, files.ErrTooLarge):
		return rpcErr{"too_large", "ukuran atau jumlah file melebihi batas"}
	case errors.Is(err, files.ErrIsDir):
		return rpcErr{"is_dir", "path adalah direktori"}
	case errors.Is(err, files.ErrExists):
		return rpcErr{"exists", "sudah ada"}
	case errors.Is(err, files.ErrArchive):
		return rpcErr{"archive_invalid", "arsip rusak atau tidak bisa dibaca"}
	case errors.Is(err, files.ErrUnsupported):
		return rpcErr{"unsupported_format", "format belum didukung"}
	case errors.Is(err, files.ErrBomb):
		return rpcErr{"archive_bomb", "arsip ditolak karena rasio kompresinya mencurigakan"}
	case errors.Is(err, files.ErrCanceled):
		return rpcErr{"canceled", "operasi dibatalkan"}
	case errors.Is(err, os.ErrNotExist):
		return rpcErr{"not_found", "tidak ditemukan"}
	case errors.Is(err, os.ErrPermission):
		return rpcErr{"permission", "izin ditolak"}
	default:
		return rpcErr{"internal", "operasi file gagal"}
	}
}

type serverReq struct {
	ServerID string `json:"serverId"`
}

// HandleEvent memproses pesan tanpa id (tidak perlu balasan).
func (m *Manager) HandleEvent(typ string, raw json.RawMessage) {
	var r serverReq
	if json.Unmarshal(raw, &r) != nil {
		return
	}
	s := m.get(r.ServerID)
	if s == nil {
		return
	}
	switch typ {
	case "console.subscribe":
		s.subscribed.Store(true)
		m.send("console.history", map[string]any{"serverId": s.id, "lines": s.con.History()}, false)
	case "console.unsubscribe":
		s.subscribed.Store(false)
	}
}

// Handle memproses permintaan RPC dari panel.
func (m *Manager) Handle(typ string, raw json.RawMessage) (any, error) {
	switch typ {
	case "node.info":
		return map[string]any{
			"version":  version,
			"protocol": protocolVersion,
			"features": []string{"fs.extract", "fs.job", "fs.jobCancel", "fs.archive.zip"},
		}, nil
	case "console.subscribe", "console.unsubscribe":
		m.HandleEvent(typ, raw)
		return map[string]any{"ok": true}, nil
	case "server.create", "server.sync":
		var cfg ServerCfg
		if err := json.Unmarshal(raw, &cfg); err != nil {
			return nil, errString("data tidak valid")
		}
		if typ == "server.create" {
			return m.create(cfg)
		}
		return m.sync(cfg)
	case "server.delete":
		var r serverReq
		if json.Unmarshal(raw, &r) != nil || !reUUID.MatchString(r.ServerID) {
			return nil, errString("data tidak valid")
		}
		return m.remove(r.ServerID)
	}

	var req struct {
		ServerID string   `json:"serverId"`
		Action   string   `json:"action"`
		Text     string   `json:"text"`
		Path     string   `json:"path"`
		To       string   `json:"to"`
		Paths    []string `json:"paths"`
		Content  string   `json:"content"`
		Data     string   `json:"data"`
		Offset   int64    `json:"offset"`
		Last     bool     `json:"last"`
		JobID    string   `json:"jobId"`
	}
	if err := json.Unmarshal(raw, &req); err != nil {
		return nil, errString("data tidak valid")
	}
	s := m.get(req.ServerID)
	if s == nil {
		return nil, rpcErr{"not_found", "server tidak ditemukan di node"}
	}
	switch typ {
	case "server.power":
		if err := s.Power(req.Action); err != nil {
			return nil, err
		}
		return map[string]any{"ok": true}, nil
	case "server.command":
		if err := s.Command(req.Text); err != nil {
			return nil, err
		}
		return map[string]any{"ok": true}, nil
	}

	// ---- file manager ----
	fs := s.fs()
	switch typ {
	case "fs.list":
		entries, err := fs.List(req.Path)
		if err != nil {
			return nil, fsErr(err)
		}
		return map[string]any{"entries": entries}, nil
	case "fs.read":
		b, bin, err := fs.Read(req.Path, maxEditBytes)
		if err != nil {
			return nil, fsErr(err)
		}
		if bin || !utf8.Valid(b) {
			out := map[string]any{"binary": true, "content": ""}
			if raw, rerr := fs.ReadRaw(req.Path, maxEditBytes); rerr == nil {
				out["data"] = base64.StdEncoding.EncodeToString(raw)
			}
			return out, nil
		}
		return map[string]any{"binary": false, "content": string(b), "size": len(b)}, nil
	case "fs.write":
		if len(req.Content) > maxWriteBytes {
			return nil, fsErr(files.ErrTooLarge)
		}
		if err := fs.Write(req.Path, []byte(req.Content)); err != nil {
			return nil, fsErr(err)
		}
		return map[string]any{"ok": true}, nil
	case "fs.mkdir":
		if err := fs.Mkdir(req.Path); err != nil {
			return nil, fsErr(err)
		}
		return map[string]any{"ok": true}, nil
	case "fs.delete":
		if err := fs.Delete(req.Path); err != nil {
			return nil, fsErr(err)
		}
		return map[string]any{"ok": true}, nil
	case "fs.rename":
		if err := fs.Rename(req.Path, req.To); err != nil {
			return nil, fsErr(err)
		}
		return map[string]any{"ok": true}, nil
	case "fs.archive":
		if err := fs.Compress(req.Paths, req.To); err != nil {
			return nil, fsErr(err)
		}
		return map[string]any{"ok": true}, nil
	case "fs.extract":
		j, err := startExtract(s.id, fs, req.Path, req.To)
		if err != nil {
			return nil, err
		}
		return map[string]any{"ok": true, "jobId": j, "state": "running"}, nil
	case "fs.job":
		return jobStatus(req.JobID, s.id)
	case "fs.jobCancel":
		if err := cancelJob(req.JobID, s.id); err != nil {
			return nil, err
		}
		return map[string]any{"ok": true}, nil
	case "fs.upload":
		b, err := base64.StdEncoding.DecodeString(req.Data)
		if err != nil || len(b) > 4<<20 {
			return nil, errString("potongan unggahan tidak valid")
		}
		limit := s.config().UploadLimitMb * 1024 * 1024
		if err := fs.WriteChunk(req.Path, req.Offset, b, req.Last, limit); err != nil {
			return nil, fsErr(err)
		}
		return map[string]any{"ok": true}, nil
	}
	return nil, rpcErr{"unknown_request", "jenis permintaan tidak dikenal: " + typ}
}
