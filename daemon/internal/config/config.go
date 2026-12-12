// Paket config: memuat konfigurasi daemon dari file JSON.
package config

import (
	"encoding/json"
	"errors"
	"os"
	"strings"
)

// Config adalah isi /etc/kenverse/daemon.json. Token TIDAK boleh dicetak ke log.
type Config struct {
	PanelURL           string `json:"panelUrl"`
	Token              string `json:"token"`
	DataDir            string `json:"dataDir"`
	DockerSock         string `json:"dockerSock"`
	InsecureSkipVerify bool   `json:"insecureSkipVerify"`
	ContainerUID       int    `json:"containerUid"`
	ContainerGID       int    `json:"containerGid"`
	// Batas ekstraksi arsip per node (0 = default: 50000 file, 4 GiB).
	ExtractMaxFiles int   `json:"extractMaxFiles"`
	ExtractMaxBytes int64 `json:"extractMaxBytes"`
}

// Load membaca dan memvalidasi konfigurasi.
func Load(path string) (*Config, error) {
	b, err := os.ReadFile(path)
	if err != nil {
		return nil, err
	}
	var c Config
	if err := json.Unmarshal(b, &c); err != nil {
		return nil, err
	}
	if c.DataDir == "" {
		c.DataDir = "/var/lib/kenverse"
	}
	if c.DockerSock == "" {
		c.DockerSock = "/var/run/docker.sock"
	}
	if c.ContainerUID == 0 {
		c.ContainerUID = 1000
	}
	if c.ContainerGID == 0 {
		c.ContainerGID = 1000
	}
	if c.ExtractMaxFiles < 0 || c.ExtractMaxBytes < 0 {
		return nil, errors.New("extractMaxFiles dan extractMaxBytes tidak boleh negatif")
	}
	c.PanelURL = strings.TrimRight(strings.TrimSpace(c.PanelURL), "/")
	if !strings.HasPrefix(c.PanelURL, "https://") && !strings.HasPrefix(c.PanelURL, "http://") {
		return nil, errors.New("panelUrl harus diawali https:// (atau http:// untuk uji lokal)")
	}
	if !strings.Contains(c.Token, ".") || len(c.Token) < 20 {
		return nil, errors.New("token node tidak valid")
	}
	return &c, nil
}

// WSURL mengubah panelUrl menjadi alamat WebSocket node.
func (c *Config) WSURL() string {
	u := strings.Replace(c.PanelURL, "https://", "wss://", 1)
	u = strings.Replace(u, "http://", "ws://", 1)
	return u + "/ws/node"
}
