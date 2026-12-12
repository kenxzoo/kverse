package main

import (
	"context"
	"encoding/json"
	"log"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"kenverse/daemon/internal/config"
	"kenverse/daemon/internal/docker"
	"kenverse/daemon/internal/files"
)

// Sender mengirim event ke panel.
type Sender interface {
	Send(typ string, data any, droppable bool)
}

// Manager menyimpan semua server di node ini.
type Manager struct {
	cfg    *config.Config
	dk     *docker.Client
	ctx    context.Context
	mu     sync.RWMutex
	srv    map[string]*Server
	sender Sender
	ready  atomic.Bool
}

// NewManager membuat manager kosong.
func NewManager(cfg *config.Config, dk *docker.Client) *Manager {
	return &Manager{cfg: cfg, dk: dk, ctx: context.Background(), srv: map[string]*Server{}}
}

// SetSender mengatur pengirim event (panel).
func (m *Manager) SetSender(s Sender) { m.sender = s }

func (m *Manager) send(typ string, data any, droppable bool) {
	if m.sender != nil {
		m.sender.Send(typ, data, droppable)
	}
}

func (m *Manager) cfgDir() string { return filepath.Join(m.cfg.DataDir, "config") }

func (m *Manager) get(id string) *Server {
	m.mu.RLock()
	defer m.mu.RUnlock()
	return m.srv[id]
}

func (m *Manager) snapshot() []*Server {
	m.mu.RLock()
	defer m.mu.RUnlock()
	out := make([]*Server, 0, len(m.srv))
	for _, s := range m.srv {
		out = append(out, s)
	}
	return out
}

func (m *Manager) newServer(cfg ServerCfg) *Server {
	s := &Server{m: m, id: cfg.ID, cfg: cfg, status: "OFFLINE"}
	s.dir = filepath.Join(m.cfg.DataDir, "servers", cfg.ShortID)
	s.con = NewConsole(s.onLine)
	if cfg.DoneRegex != "" {
		if re, err := regexp.Compile(cfg.DoneRegex); err == nil {
			s.doneRe = re
		}
	}
	return s
}

// Init memuat server dari disk dan menyelaraskan dengan Docker. Aman dipanggil ulang.
func (m *Manager) Init(ctx context.Context) error {
	m.ctx = ctx
	if err := os.MkdirAll(m.cfgDir(), 0o700); err != nil {
		return err
	}
	if err := os.MkdirAll(filepath.Join(m.cfg.DataDir, "servers"), 0o755); err != nil {
		return err
	}
	entries, _ := os.ReadDir(m.cfgDir())
	for _, e := range entries {
		if e.IsDir() || !strings.HasSuffix(e.Name(), ".json") {
			continue
		}
		b, err := os.ReadFile(filepath.Join(m.cfgDir(), e.Name()))
		if err != nil {
			continue
		}
		var p persisted
		if json.Unmarshal(b, &p) != nil || validateCfg(&p.Cfg) != nil {
			log.Printf("melewati konfigurasi rusak: %s", e.Name())
			continue
		}
		m.mu.Lock()
		if _, ok := m.srv[p.Cfg.ID]; !ok {
			s := m.newServer(p.Cfg)
			s.desired = p.Desired
			s.installed = p.Installed
			m.srv[p.Cfg.ID] = s
		}
		m.mu.Unlock()
	}
	go m.diskLoop()
	return m.reconcile(ctx)
}

// EnsureReady mencoba rekonsiliasi lagi bila Docker belum siap saat Init.
func (m *Manager) EnsureReady(ctx context.Context) {
	if !m.ready.Load() {
		if err := m.reconcile(ctx); err != nil {
			log.Printf("docker belum siap: %v", err)
		}
	}
}

func (m *Manager) reconcile(ctx context.Context) error {
	rctx, cancel := context.WithTimeout(ctx, 20*time.Second)
	defer cancel()
	items, err := m.dk.ListManaged(rctx)
	if err != nil {
		return err
	}
	running := map[string]string{}
	for _, it := range items {
		if it.Labels["kenverse.role"] == "run" && it.State == "running" {
			running[it.Labels["kenverse.server"]] = it.ID
		}
	}
	for _, s := range m.snapshot() {
		s.mu.Lock()
		installed, desired := s.installed, s.desired
		s.mu.Unlock()
		if cid, ok := running[s.id]; ok {
			go s.adopt(ctx, cid)
		} else if !installed {
			go s.install()
		} else if desired {
			_ = s.Power("start")
		}
	}
	m.ready.Store(true)
	return nil
}

func (m *Manager) diskLoop() {
	t := time.NewTicker(60 * time.Second)
	defer t.Stop()
	for {
		for _, s := range m.snapshot() {
			s.diskBytes.Store(files.DirSize(s.dir))
		}
		select {
		case <-m.ctx.Done():
			return
		case <-t.C:
		}
	}
}

// Statuses daftar status semua server (dikirim saat terhubung).
func (m *Manager) Statuses() []map[string]any {
	var out []map[string]any
	for _, s := range m.snapshot() {
		out = append(out, map[string]any{"serverId": s.id, "status": s.getStatus()})
	}
	return out
}

func (m *Manager) create(cfg ServerCfg) (any, error) {
	if err := validateCfg(&cfg); err != nil {
		return nil, err
	}
	m.mu.Lock()
	for _, o := range m.srv {
		if o.id == cfg.ID || o.config().ShortID == cfg.ShortID {
			m.mu.Unlock()
			return nil, errString("server sudah ada di node ini")
		}
	}
	s := m.newServer(cfg)
	m.srv[cfg.ID] = s
	m.mu.Unlock()
	s.persist()
	go s.install()
	return map[string]any{"ok": true}, nil
}

func (m *Manager) sync(cfg ServerCfg) (any, error) {
	if err := validateCfg(&cfg); err != nil {
		return nil, err
	}
	s := m.get(cfg.ID)
	if s == nil {
		return nil, errString("server tidak ditemukan di node")
	}
	s.mu.Lock()
	cfg.ShortID = s.cfg.ShortID // shortId tidak boleh berubah
	s.cfg = cfg
	s.doneRe = nil
	if cfg.DoneRegex != "" {
		if re, err := regexp.Compile(cfg.DoneRegex); err == nil {
			s.doneRe = re
		}
	}
	s.mu.Unlock()
	s.persist()
	return map[string]any{"ok": true}, nil
}

func (m *Manager) remove(id string) (any, error) {
	s := m.get(id)
	if s == nil {
		return map[string]any{"ok": true}, nil
	}
	go func() {
		s.opMu.Lock()
		defer s.opMu.Unlock()
		s.killLocked()
		ctx, cancel := context.WithTimeout(context.Background(), 60*time.Second)
		defer cancel()
		_ = m.dk.Remove(ctx, s.containerName())
		_ = m.dk.Remove(ctx, s.containerName()+"-install")
		_ = m.dk.NetworkRemove(ctx, s.netName())
		_ = os.RemoveAll(s.dir)
		_ = os.Remove(filepath.Join(m.cfgDir(), s.id+".json"))
		m.mu.Lock()
		delete(m.srv, s.id)
		m.mu.Unlock()
		log.Printf("server %s dihapus", s.config().ShortID)
	}()
	return map[string]any{"ok": true}, nil
}

type errString string

func (e errString) Error() string { return string(e) }
