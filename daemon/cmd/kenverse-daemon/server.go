package main

import (
	"bufio"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"kenverse/daemon/internal/docker"
	"kenverse/daemon/internal/files"
)

// Alloc satu pasangan IP:port yang dialokasikan ke server.
type Alloc struct {
	IP   string `json:"ip"`
	Port int    `json:"port"`
}

// ServerCfg konfigurasi server yang dikirim panel.
type ServerCfg struct {
	ID            string            `json:"serverId"`
	ShortID       string            `json:"shortId"`
	Name          string            `json:"name"`
	Image         string            `json:"image"`
	Startup       string            `json:"startup"`
	StopType      string            `json:"stopType"`
	StopValue     string            `json:"stopValue"`
	DoneRegex     string            `json:"doneRegex"`
	Env           map[string]string `json:"env"`
	MemoryMb      int64             `json:"memoryMb"`
	SwapMb        int64             `json:"swapMb"`
	CPUPercent    int64             `json:"cpuPercent"`
	DiskMb        int64             `json:"diskMb"`
	PidsLimit     int64             `json:"pidsLimit"`
	Allocations   []Alloc           `json:"allocations"`
	Primary       Alloc             `json:"primary"`
	InstallImage  string            `json:"installImage"`
	InstallScript string            `json:"installScript"`
	Denylist      []string          `json:"denylist"`
	UploadLimitMb int64             `json:"uploadLimitMb"`
}

type persisted struct {
	Cfg       ServerCfg `json:"cfg"`
	Desired   bool      `json:"desired"`
	Installed bool      `json:"installed"`
}

var (
	reUUID   = regexp.MustCompile(`^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$`)
	reShort  = regexp.MustCompile(`^[0-9a-f]{8}$`)
	reEnvKey = regexp.MustCompile(`^[A-Z_][A-Z0-9_]{0,63}$`)
	reImage  = regexp.MustCompile(`^[a-zA-Z0-9][a-zA-Z0-9._/:@-]{0,254}$`)
	reTpl    = regexp.MustCompile(`\{\{[A-Z0-9_]+\}\}`)
	reSignal = regexp.MustCompile(`^SIG[A-Z0-9]{2,10}$`)
	reANSI   = regexp.MustCompile(`\x1b\[[0-9;?]*[a-zA-Z]`)
)

func validateCfg(c *ServerCfg) error {
	if !reUUID.MatchString(c.ID) {
		return errors.New("serverId tidak valid")
	}
	if !reShort.MatchString(c.ShortID) {
		return errors.New("shortId tidak valid")
	}
	if !reImage.MatchString(c.Image) {
		return errors.New("nama image tidak valid")
	}
	if c.InstallImage != "" && !reImage.MatchString(c.InstallImage) {
		return errors.New("image instalasi tidak valid")
	}
	// 0 = tanpa batas (seperti Pterodactyl). Swap -1 = swap tanpa batas, 0 = tanpa swap.
	if c.MemoryMb != 0 && (c.MemoryMb < 16 || c.MemoryMb > 4194304) {
		return errors.New("batas memori tidak valid")
	}
	if c.SwapMb < -1 || c.SwapMb > 4194304 {
		return errors.New("batas swap tidak valid")
	}
	if c.CPUPercent != 0 && (c.CPUPercent < 5 || c.CPUPercent > 6400) {
		return errors.New("batas CPU tidak valid")
	}
	if c.DiskMb < 0 {
		return errors.New("batas disk tidak valid")
	}
	if c.PidsLimit <= 0 {
		c.PidsLimit = 512
	}
	if len(c.Startup) == 0 || len(c.Startup) > 4096 {
		return errors.New("startup command tidak valid")
	}
	if c.StopType != "COMMAND" && c.StopType != "SIGNAL" {
		return errors.New("stopType tidak valid")
	}
	if len(c.InstallScript) > 65536 {
		return errors.New("skrip instalasi terlalu besar")
	}
	for k, v := range c.Env {
		if !reEnvKey.MatchString(k) {
			return fmt.Errorf("nama variabel env tidak valid: %q", k)
		}
		if len(v) > 4096 || strings.ContainsRune(v, 0) {
			return fmt.Errorf("nilai env %s tidak valid", k)
		}
	}
	if len(c.Allocations) == 0 {
		return errors.New("server butuh minimal satu alokasi port")
	}
	for _, a := range c.Allocations {
		if net.ParseIP(a.IP) == nil || a.Port < 1 || a.Port > 65535 {
			return errors.New("alokasi IP/port tidak valid")
		}
	}
	if net.ParseIP(c.Primary.IP) == nil || c.Primary.Port < 1 || c.Primary.Port > 65535 {
		return errors.New("alokasi utama tidak valid")
	}
	if c.DoneRegex != "" {
		if _, err := regexp.Compile(c.DoneRegex); err != nil {
			return errors.New("doneRegex tidak valid")
		}
	}
	if c.UploadLimitMb <= 0 {
		c.UploadLimitMb = 100
	}
	return nil
}

// Server mengelola satu server game/bot.
type Server struct {
	m   *Manager
	id  string
	dir string
	con *Console

	opMu sync.Mutex // serialisasi operasi power/instal

	mu          sync.Mutex
	cfg         ServerCfg
	doneRe      *regexp.Regexp
	status      string
	desired     bool
	installed   bool
	exited      chan struct{}
	cancelStats context.CancelFunc

	subscribed atomic.Bool
	diskBytes  atomic.Int64
}

func (s *Server) config() ServerCfg {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.cfg
}

func (s *Server) getStatus() string {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.status
}

func (s *Server) setStatus(st string) {
	s.mu.Lock()
	changed := s.status != st
	s.status = st
	s.mu.Unlock()
	if changed {
		s.m.send("server.status", map[string]any{"serverId": s.id, "status": st}, false)
	}
}

// setStatusIf mengubah status hanya bila status saat ini == from.
func (s *Server) setStatusIf(from, to string) {
	s.mu.Lock()
	ok := s.status == from
	if ok {
		s.status = to
	}
	s.mu.Unlock()
	if ok {
		s.m.send("server.status", map[string]any{"serverId": s.id, "status": to}, false)
	}
}

func (s *Server) setDesired(v bool) {
	s.mu.Lock()
	s.desired = v
	s.mu.Unlock()
	s.persist()
}

func (s *Server) persist() {
	s.mu.Lock()
	p := persisted{Cfg: s.cfg, Desired: s.desired, Installed: s.installed}
	s.mu.Unlock()
	b, err := json.MarshalIndent(p, "", "  ")
	if err != nil {
		return
	}
	path := filepath.Join(s.m.cfgDir(), s.id+".json")
	tmp := path + ".tmp"
	if os.WriteFile(tmp, b, 0o600) == nil {
		_ = os.Rename(tmp, path)
	}
}

func (s *Server) containerName() string { return "kv-" + s.cfg.ShortID }
func (s *Server) netName() string       { return "kv-" + s.cfg.ShortID }

func (s *Server) onLine(line string) {
	if s.subscribed.Load() {
		s.m.send("console.line", map[string]any{"serverId": s.id, "line": line}, true)
	}
	s.mu.Lock()
	re := s.doneRe
	st := s.status
	s.mu.Unlock()
	if re != nil && st == "STARTING" && re.MatchString(reANSI.ReplaceAllString(line, "")) {
		s.setStatusIf("STARTING", "RUNNING")
	}
}

func (s *Server) fs() *files.FS {
	cfg := s.config()
	return &files.FS{
		Root:            s.dir,
		Denylist:        cfg.Denylist,
		UID:             s.m.cfg.ContainerUID,
		GID:             s.m.cfg.ContainerGID,
		DiskUsed:        func() int64 { return s.diskBytes.Load() },
		DiskLimit:       cfg.DiskMb * 1024 * 1024,
		ExtractMaxFiles: s.m.cfg.ExtractMaxFiles,
		ExtractMaxBytes: s.m.cfg.ExtractMaxBytes,
	}
}

// ---------- konfigurasi container ----------

func convertStartup(s string) string {
	return reTpl.ReplaceAllStringFunc(s, func(m string) string {
		return `"$` + m[2:len(m)-2] + `"`
	})
}

func buildEnv(cfg ServerCfg) []string {
	m := map[string]string{}
	for k, v := range cfg.Env {
		m[k] = v
	}
	m["HOME"] = "/home/container"
	m["SERVER_MEMORY"] = strconv.FormatInt(cfg.MemoryMb, 10)
	m["SERVER_IP"] = "0.0.0.0"
	m["SERVER_PORT"] = strconv.Itoa(cfg.Primary.Port)
	keys := make([]string, 0, len(m))
	for k := range m {
		keys = append(keys, k)
	}
	sort.Strings(keys)
	out := make([]string, 0, len(keys))
	for _, k := range keys {
		out = append(out, k+"="+m[k])
	}
	return out
}

// cpuQuota mengubah persen CPU menjadi CpuQuota Docker (periode 100000 us). 0 = tanpa batas.
func cpuQuota(percent int64) int64 {
	if percent <= 0 {
		return 0
	}
	return percent * 1000
}

// swapLimit menghitung MemorySwap Docker. Docker: 0 = tanpa swap, -1 = swap tanpa batas.
// Bila RAM tanpa batas (0), swap terbatas tidak bisa dipasang di Docker, jadi hanya -1 yang diterapkan.
func swapLimit(memMb, swapMb int64) int64 {
	if swapMb < 0 {
		return -1
	}
	if memMb == 0 {
		return 0
	}
	return memMb*1024*1024 + swapMb*1024*1024
}

func (s *Server) hostConfig(cfg ServerCfg, bind string, run bool) map[string]any {
	mem := cfg.MemoryMb * 1024 * 1024
	memSwap := swapLimit(cfg.MemoryMb, cfg.SwapMb)
	hc := map[string]any{
		"Binds":         []string{s.dir + ":" + bind + ":rw"},
		"Memory":        mem,
		"MemorySwap":    memSwap,
		// CpuQuota seperti Pterodactyl: 100 = 1 core, 0 = tanpa batas. Tidak dibatasi jumlah core host.
		"CpuPeriod":    int64(100000),
		"CpuQuota":     cpuQuota(cfg.CPUPercent),
		"PidsLimit":     cfg.PidsLimit,
		"CapDrop":       []string{"ALL"},
		"SecurityOpt":   []string{"no-new-privileges:true"},
		"NetworkMode":   s.netName(),
		"RestartPolicy": map[string]any{"Name": "no"},
		"LogConfig":     map[string]any{"Type": "json-file", "Config": map[string]string{"max-size": "5m", "max-file": "1"}},
	}
	if run {
		hc["ReadonlyRootfs"] = true
		hc["Tmpfs"] = map[string]string{"/tmp": "rw,nosuid,size=128m"}
		bindings := map[string]any{}
		for _, a := range cfg.Allocations {
			for _, proto := range []string{"tcp", "udp"} {
				key := fmt.Sprintf("%d/%s", a.Port, proto)
				bindings[key] = []map[string]string{{"HostIp": a.IP, "HostPort": strconv.Itoa(a.Port)}}
			}
		}
		hc["PortBindings"] = bindings
	} else {
		// instalasi butuh beberapa capability (chown dsb.) tapi tidak port publik
		hc["CapAdd"] = []string{"CHOWN", "DAC_OVERRIDE", "FOWNER", "SETUID", "SETGID", "SETFCAP"}
	}
	return hc
}

func (s *Server) runSpec(cfg ServerCfg) map[string]any {
	exposed := map[string]any{}
	for _, a := range cfg.Allocations {
		exposed[fmt.Sprintf("%d/tcp", a.Port)] = struct{}{}
		exposed[fmt.Sprintf("%d/udp", a.Port)] = struct{}{}
	}
	return map[string]any{
		"Image":        cfg.Image,
		"Hostname":     cfg.ShortID,
		"User":         fmt.Sprintf("%d:%d", s.m.cfg.ContainerUID, s.m.cfg.ContainerGID),
		"Cmd":          []string{"/bin/sh", "-c", convertStartup(cfg.Startup)},
		"Env":          buildEnv(cfg),
		"WorkingDir":   "/home/container",
		"Tty":          true,
		"OpenStdin":    true,
		"StdinOnce":    false,
		"Labels":       map[string]string{"kenverse.managed": "1", "kenverse.server": s.id, "kenverse.role": "run"},
		"ExposedPorts": exposed,
		"HostConfig":   s.hostConfig(cfg, "/home/container", true),
	}
}

func (s *Server) ensureImage(ctx context.Context, image string) error {
	ok, err := s.m.dk.ImageExists(ctx, image)
	if err != nil {
		return err
	}
	if ok {
		return nil
	}
	s.con.Info("Menarik image " + image + " ...")
	if err := s.m.dk.PullImage(ctx, image, func(st string) { s.con.Info(st) }); err != nil {
		return fmt.Errorf("gagal menarik image: %w", err)
	}
	return nil
}

// ---------- siklus hidup ----------

func (s *Server) runContainer(ctx context.Context) error {
	cfg := s.config()
	dk := s.m.dk
	_ = dk.Remove(ctx, s.containerName())
	if err := os.MkdirAll(s.dir, 0o755); err != nil {
		return err
	}
	if err := s.ensureImage(ctx, cfg.Image); err != nil {
		return err
	}
	if err := dk.NetworkEnsure(ctx, s.netName(), map[string]string{"kenverse.managed": "1"}); err != nil {
		return err
	}
	cid, err := dk.Create(ctx, s.containerName(), s.runSpec(cfg))
	if err != nil {
		return err
	}
	conn, br, err := dk.Attach(ctx, cid, true)
	if err != nil {
		_ = dk.Remove(ctx, cid)
		return err
	}
	if err := dk.Start(ctx, cid); err != nil {
		conn.Close()
		_ = dk.Remove(ctx, cid)
		return err
	}
	s.watch(cid, conn, br)
	return nil
}

// watch memulai pembaca keluaran dan pemantau statistik untuk container yang berjalan.
func (s *Server) watch(cid string, conn net.Conn, br *bufio.Reader) {
	ch := make(chan struct{})
	sctx, cancel := context.WithCancel(s.m.ctx)
	s.mu.Lock()
	s.exited = ch
	s.cancelStats = cancel
	s.mu.Unlock()
	s.con.SetStdin(conn)
	go func() {
		buf := make([]byte, 8192)
		for {
			n, err := br.Read(buf)
			if n > 0 {
				s.con.Feed(buf[:n])
			}
			if err != nil {
				break
			}
		}
		conn.Close()
		s.con.SetStdin(nil)
		s.onExit(cid)
	}()
	go s.statsLoop(sctx, cid)
}

// adopt menyambung kembali ke container yang sudah berjalan (setelah daemon restart).
func (s *Server) adopt(ctx context.Context, cid string) {
	if raw, err := s.m.dk.Logs(ctx, cid, 200); err == nil {
		s.con.Feed(raw)
		s.con.Feed([]byte("\r\n"))
	}
	conn, br, err := s.m.dk.Attach(ctx, cid, true)
	if err != nil {
		s.con.Info("gagal menyambung ke container: " + err.Error())
		s.setStatus("ERROR")
		return
	}
	s.setStatus("RUNNING")
	s.mu.Lock()
	s.desired = true
	s.mu.Unlock()
	s.watch(cid, conn, br)
}

func (s *Server) onExit(cid string) {
	if s.m.ctx.Err() != nil {
		return
	}
	ctx, cancel := context.WithTimeout(s.m.ctx, 10*time.Second)
	defer cancel()
	msg := "Container berhenti"
	if info, err := s.m.dk.Inspect(ctx, cid); err == nil {
		if info.State.Running {
			// koneksi attach putus tetapi container masih hidup: sambung ulang
			time.Sleep(2 * time.Second)
			go s.adopt(s.m.ctx, cid)
			return
		}
		msg = fmt.Sprintf("Container berhenti (exit code %d)", info.State.ExitCode)
		if info.State.OOMKilled {
			msg += " — kehabisan memori (OOM)"
		}
	}
	s.con.Info(msg)
	s.mu.Lock()
	if s.cancelStats != nil {
		s.cancelStats()
		s.cancelStats = nil
	}
	ch := s.exited
	s.exited = nil
	s.mu.Unlock()
	if ch != nil {
		close(ch)
	}
	s.setDesired(false)
	s.setStatus("OFFLINE")
}

func (s *Server) startLocked() {
	switch s.getStatus() {
	case "RUNNING", "STARTING", "STOPPING":
		return
	}
	s.setStatus("STARTING")
	s.setDesired(true)
	ctx, cancel := context.WithTimeout(s.m.ctx, 10*time.Minute)
	defer cancel()
	if err := s.runContainer(ctx); err != nil {
		s.con.Info("Gagal menjalankan server: " + err.Error())
		s.setDesired(false)
		s.setStatus("OFFLINE")
		return
	}
	if s.config().DoneRegex == "" {
		s.setStatusIf("STARTING", "RUNNING")
	}
}

func (s *Server) stopLocked() {
	s.mu.Lock()
	ch := s.exited
	s.mu.Unlock()
	if ch == nil {
		if s.getStatus() != "OFFLINE" && s.getStatus() != "INSTALL_FAILED" {
			s.setStatus("OFFLINE")
		}
		return
	}
	s.setStatus("STOPPING")
	s.setDesired(false)
	cfg := s.config()
	ctx, cancel := context.WithTimeout(s.m.ctx, 15*time.Second)
	defer cancel()
	if cfg.StopType == "COMMAND" {
		if err := s.con.WriteLine(cfg.StopValue); err != nil {
			_ = s.m.dk.Kill(ctx, s.containerName(), "SIGTERM")
		}
	} else {
		sig := cfg.StopValue
		if !reSignal.MatchString(sig) {
			sig = "SIGTERM"
		}
		_ = s.m.dk.Kill(ctx, s.containerName(), sig)
	}
	select {
	case <-ch:
		return
	case <-time.After(30 * time.Second):
	}
	s.con.Info("Server tidak berhenti dalam 30 detik, dipaksa mati (SIGKILL)")
	s.killLocked()
}

func (s *Server) killLocked() {
	s.mu.Lock()
	ch := s.exited
	s.mu.Unlock()
	if ch == nil {
		return
	}
	ctx, cancel := context.WithTimeout(s.m.ctx, 10*time.Second)
	defer cancel()
	_ = s.m.dk.Kill(ctx, s.containerName(), "SIGKILL")
	select {
	case <-ch:
	case <-time.After(10 * time.Second):
	}
}

// Power menjalankan aksi start/stop/restart/kill di latar belakang.
func (s *Server) Power(action string) error {
	switch action {
	case "start", "stop", "restart", "kill":
	default:
		return errors.New("aksi tidak dikenal")
	}
	if !s.opMu.TryLock() {
		return errors.New("server sedang memproses perintah lain")
	}
	if st := s.getStatus(); st == "INSTALLING" {
		s.opMu.Unlock()
		return errors.New("server masih dalam proses instalasi")
	}
	go func() {
		defer s.opMu.Unlock()
		switch action {
		case "start":
			s.startLocked()
		case "stop":
			s.stopLocked()
		case "restart":
			s.stopLocked()
			s.startLocked()
		case "kill":
			s.killLocked()
		}
	}()
	return nil
}

// Command mengirim perintah ke console server.
func (s *Server) Command(text string) error {
	if len(text) == 0 || len(text) > 4096 || strings.ContainsAny(text, "\r\n\x00") {
		return errors.New("perintah tidak valid")
	}
	st := s.getStatus()
	if st != "RUNNING" && st != "STARTING" {
		return errors.New("server tidak sedang berjalan")
	}
	return s.con.WriteLine(text)
}

// ---------- instalasi ----------

func (s *Server) install() {
	s.opMu.Lock()
	defer s.opMu.Unlock()
	cfg := s.config()
	s.setStatus("INSTALLING")
	ok := s.doInstall(cfg)
	if ok {
		s.mu.Lock()
		s.installed = true
		s.mu.Unlock()
		s.persist()
		s.setStatus("OFFLINE")
	} else {
		s.setStatus("INSTALL_FAILED")
	}
	s.m.send("install.done", map[string]any{"serverId": s.id, "ok": ok}, false)
}

func (s *Server) doInstall(cfg ServerCfg) bool {
	ctx, cancel := context.WithTimeout(s.m.ctx, 20*time.Minute)
	defer cancel()
	uid, gid := s.m.cfg.ContainerUID, s.m.cfg.ContainerGID
	if err := os.MkdirAll(s.dir, 0o755); err != nil {
		s.con.Info("gagal membuat direktori: " + err.Error())
		return false
	}
	_ = os.Chown(s.dir, uid, gid)
	if cfg.InstallScript == "" || cfg.InstallImage == "" {
		return true
	}
	dk := s.m.dk
	name := s.containerName() + "-install"
	_ = dk.Remove(ctx, name)
	s.con.Info("Memulai instalasi ...")
	if err := s.ensureImage(ctx, cfg.InstallImage); err != nil {
		s.con.Info(err.Error())
		return false
	}
	if err := dk.NetworkEnsure(ctx, s.netName(), map[string]string{"kenverse.managed": "1"}); err != nil {
		s.con.Info("gagal membuat network: " + err.Error())
		return false
	}
	spec := map[string]any{
		"Image":      cfg.InstallImage,
		"Cmd":        []string{"/bin/sh", "-c", cfg.InstallScript},
		"Env":        buildEnv(cfg),
		"WorkingDir": "/mnt/server",
		"Tty":        true,
		"Labels":     map[string]string{"kenverse.managed": "1", "kenverse.server": s.id, "kenverse.role": "install"},
		"HostConfig": s.hostConfig(cfg, "/mnt/server", false),
	}
	cid, err := dk.Create(ctx, name, spec)
	if err != nil {
		s.con.Info("gagal membuat container instalasi: " + err.Error())
		return false
	}
	defer func() { _ = dk.Remove(context.Background(), cid) }()
	conn, br, err := dk.Attach(ctx, cid, false)
	if err != nil {
		s.con.Info("gagal attach: " + err.Error())
		return false
	}
	if err := dk.Start(ctx, cid); err != nil {
		conn.Close()
		s.con.Info("gagal memulai instalasi: " + err.Error())
		return false
	}
	readDone := make(chan struct{})
	go func() {
		defer close(readDone)
		buf := make([]byte, 8192)
		for {
			n, err := br.Read(buf)
			if n > 0 {
				s.con.Feed(buf[:n])
			}
			if err != nil {
				return
			}
		}
	}()
	code, err := dk.Wait(ctx, cid)
	select {
	case <-readDone:
	case <-time.After(5 * time.Second):
	}
	conn.Close()
	files.ChownTree(s.dir, uid, gid)
	if err != nil {
		s.con.Info("instalasi gagal: " + err.Error())
		return false
	}
	if code != 0 {
		s.con.Info(fmt.Sprintf("instalasi gagal (exit code %d)", code))
		return false
	}
	s.con.Info("Instalasi selesai.")
	return true
}

// ---------- statistik ----------

func (s *Server) statsLoop(ctx context.Context, cid string) {
	var lastSent time.Time
	_ = s.m.dk.StreamStats(ctx, cid, func(st *docker.Stats) {
		cpu := 0.0
		delta := float64(st.CPUStats.CPUUsage.TotalUsage) - float64(st.PreCPUStats.CPUUsage.TotalUsage)
		sysDelta := float64(st.CPUStats.SystemUsage) - float64(st.PreCPUStats.SystemUsage)
		online := float64(st.CPUStats.OnlineCPUs)
		if online == 0 {
			online = 1
		}
		if sysDelta > 0 && delta >= 0 {
			cpu = delta / sysDelta * online * 100
		}
		mem := st.MemoryStats.Usage
		sub := st.MemoryStats.Stats.InactiveFile
		if sub == 0 {
			sub = st.MemoryStats.Stats.Cache
		}
		if mem > sub {
			mem -= sub
		}
		var rx, tx uint64
		for _, n := range st.Networks {
			rx += n.RxBytes
			tx += n.TxBytes
		}
		interval := 15 * time.Second
		if s.subscribed.Load() {
			interval = 2 * time.Second
		}
		if time.Since(lastSent) >= interval {
			lastSent = time.Now()
			s.m.send("stats", map[string]any{
				"serverId": s.id, "cpu": cpu, "memBytes": mem, "memLimit": st.MemoryStats.Limit,
				"netRx": rx, "netTx": tx, "diskBytes": s.diskBytes.Load(),
			}, true)
		}
	})
}
