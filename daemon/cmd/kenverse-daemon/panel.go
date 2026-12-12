package main

import (
	"context"
	"encoding/json"
	"log"
	"math/rand"
	"net/http"
	"runtime"
	"sync"
	"time"

	"kenverse/daemon/internal/config"
	"kenverse/daemon/internal/ws"
)

type frame struct {
	ID   string          `json:"id,omitempty"`
	Type string          `json:"type"`
	Data json.RawMessage `json:"data,omitempty"`
}

// Panel mengelola koneksi WebSocket KELUAR ke panel (reconnect otomatis).
type Panel struct {
	cfg *config.Config
	mgr *Manager
	mu  sync.Mutex
	out chan []byte
	sem chan struct{}
}

// NewPanel membuat pengelola koneksi.
func NewPanel(cfg *config.Config, mgr *Manager) *Panel {
	return &Panel{cfg: cfg, mgr: mgr, sem: make(chan struct{}, 32)}
}

// Send mengantre event ke panel. droppable=true boleh dibuang bila antrean penuh.
func (p *Panel) Send(typ string, data any, droppable bool) {
	b, err := json.Marshal(map[string]any{"type": typ, "data": data})
	if err != nil {
		return
	}
	p.enqueue(b, droppable)
}

func (p *Panel) reply(id, typ string, data any) {
	b, err := json.Marshal(map[string]any{"id": id, "type": typ, "data": data})
	if err != nil {
		return
	}
	p.enqueue(b, false)
}

func (p *Panel) enqueue(b []byte, droppable bool) {
	p.mu.Lock()
	out := p.out
	p.mu.Unlock()
	if out == nil {
		return
	}
	if droppable {
		select {
		case out <- b:
		default:
		}
		return
	}
	select {
	case out <- b:
	case <-time.After(5 * time.Second):
	}
}

// Run terus mencoba terhubung (backoff 1s -> 30s + jitter) sampai ctx selesai.
func (p *Panel) Run(ctx context.Context) {
	backoff := time.Second
	for ctx.Err() == nil {
		started := time.Now()
		err := p.session(ctx)
		if ctx.Err() != nil {
			return
		}
		if err != nil {
			log.Printf("koneksi ke panel gagal/terputus: %v", err)
		}
		if time.Since(started) > 60*time.Second {
			backoff = time.Second
		}
		wait := backoff + time.Duration(rand.Int63n(int64(backoff/2)+1))
		select {
		case <-time.After(wait):
		case <-ctx.Done():
			return
		}
		backoff *= 2
		if backoff > 30*time.Second {
			backoff = 30 * time.Second
		}
	}
}

func (p *Panel) session(ctx context.Context) error {
	hdr := http.Header{}
	hdr.Set("Authorization", "Bearer "+p.cfg.Token)
	hdr.Set("User-Agent", "kenverse-daemon/"+version)
	conn, err := ws.Dial(p.cfg.WSURL(), hdr, 15*time.Second, p.cfg.InsecureSkipVerify)
	if err != nil {
		return err
	}
	conn.SetIdleTimeout(75 * time.Second)
	out := make(chan []byte, 1024)
	done := make(chan struct{})
	p.mu.Lock()
	p.out = out
	p.mu.Unlock()
	defer func() {
		p.mu.Lock()
		p.out = nil
		p.mu.Unlock()
		close(done)
		conn.Close()
	}()
	log.Printf("terhubung ke panel")

	go func() {
		t := time.NewTicker(25 * time.Second)
		defer t.Stop()
		for {
			select {
			case b := <-out:
				if err := conn.WriteText(b); err != nil {
					conn.Close()
					return
				}
			case <-t.C:
				if err := conn.Ping(); err != nil {
					conn.Close()
					return
				}
			case <-done:
				return
			case <-ctx.Done():
				conn.Close()
				return
			}
		}
	}()

	p.sendHello(ctx)
	for {
		op, data, err := conn.ReadMessage()
		if err != nil {
			return err
		}
		if op != ws.OpText {
			continue
		}
		var f frame
		if json.Unmarshal(data, &f) != nil {
			continue
		}
		p.dispatch(f)
	}
}

func (p *Panel) sendHello(ctx context.Context) {
	p.mgr.EnsureReady(ctx)
	dv := ""
	vctx, cancel := context.WithTimeout(ctx, 5*time.Second)
	defer cancel()
	if v, err := p.mgr.dk.Version(vctx); err == nil {
		dv = v.Version
	}
	p.Send("hello", map[string]any{"version": version, "os": runtime.GOOS, "arch": runtime.GOARCH, "dockerVersion": dv}, false)
	for _, st := range p.mgr.Statuses() {
		p.Send("server.status", st, false)
	}
}

func (p *Panel) dispatch(f frame) {
	if f.ID == "" {
		p.mgr.HandleEvent(f.Type, f.Data)
		return
	}
	p.sem <- struct{}{}
	go func() {
		defer func() { <-p.sem }()
		defer func() {
			if r := recover(); r != nil {
				log.Printf("panic saat memproses %s: %v", f.Type, r)
				p.reply(f.ID, "err", map[string]string{"message": "kesalahan internal daemon", "code": "internal"})
			}
		}()
		res, err := p.mgr.Handle(f.Type, f.Data)
		if err != nil {
			p.reply(f.ID, "err", map[string]string{"message": err.Error(), "code": errCode(err)})
			return
		}
		p.reply(f.ID, "res", res)
	}()
}
