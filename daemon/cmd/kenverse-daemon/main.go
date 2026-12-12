// kenverse-daemon: agen node yang terhubung KELUAR ke panel kenverse.
package main

import (
	"context"
	"flag"
	"fmt"
	"log"
	"os"
	"os/signal"
	"syscall"

	"kenverse/daemon/internal/config"
	"kenverse/daemon/internal/docker"
)

var version = "0.3.21"

func main() {
	cfgPath := flag.String("config", "/etc/kenverse/daemon.json", "lokasi file konfigurasi")
	showVersion := flag.Bool("version", false, "tampilkan versi lalu keluar")
	flag.Parse()
	if *showVersion {
		fmt.Println("kenverse-daemon", version)
		return
	}
	log.SetFlags(log.LstdFlags)
	log.SetPrefix("[kenverse-daemon] ")

	if st, err := os.Stat(*cfgPath); err == nil && st.Mode().Perm()&0o077 != 0 {
		log.Printf("peringatan: %s dapat dibaca user lain (jalankan: chmod 600)", *cfgPath)
	}
	cfg, err := config.Load(*cfgPath)
	if err != nil {
		log.Fatalf("gagal memuat konfigurasi: %v", err)
	}
	dk := docker.New(cfg.DockerSock)
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()

	mgr := NewManager(cfg, dk)
	panel := NewPanel(cfg, mgr)
	mgr.SetSender(panel)
	if err := mgr.Init(ctx); err != nil {
		log.Printf("peringatan: inisialisasi docker: %v (akan dicoba lagi saat terhubung ke panel)", err)
	}
	log.Printf("kenverse-daemon %s berjalan; panel: %s", version, cfg.PanelURL)
	panel.Run(ctx)
	log.Printf("berhenti")
}
