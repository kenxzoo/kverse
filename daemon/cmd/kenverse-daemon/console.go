package main

import (
	"bytes"
	"errors"
	"net"
	"strings"
	"sync"
	"time"
)

const (
	ringMax = 500
	maxLine = 4096
)

// Console menampung keluaran container (ring buffer) dan menulis ke stdin-nya.
type Console struct {
	mu      sync.Mutex
	ring    []string
	partial []byte
	stdin   net.Conn
	onLine  func(string)
}

// NewConsole membuat console; onLine dipanggil untuk setiap baris utuh.
func NewConsole(onLine func(string)) *Console { return &Console{onLine: onLine} }

// Feed memasukkan potongan keluaran mentah.
func (c *Console) Feed(b []byte) {
	var lines []string
	c.mu.Lock()
	c.partial = append(c.partial, b...)
	for {
		i := bytes.IndexByte(c.partial, '\n')
		if i < 0 {
			break
		}
		line := strings.TrimRight(string(c.partial[:i]), "\r")
		c.partial = c.partial[i+1:]
		if len(line) > maxLine {
			line = line[:maxLine]
		}
		lines = append(lines, line)
	}
	if len(c.partial) > maxLine*4 {
		lines = append(lines, string(c.partial[:maxLine]))
		c.partial = nil
	}
	if len(c.partial) == 0 {
		c.partial = nil
	}
	for _, l := range lines {
		c.ring = append(c.ring, l)
	}
	if len(c.ring) > ringMax {
		c.ring = append([]string(nil), c.ring[len(c.ring)-ringMax:]...)
	}
	c.mu.Unlock()
	if c.onLine != nil {
		for _, l := range lines {
			c.onLine(l)
		}
	}
}

// History mengembalikan salinan baris terakhir.
func (c *Console) History() []string {
	c.mu.Lock()
	defer c.mu.Unlock()
	return append([]string(nil), c.ring...)
}

// SetStdin mengganti koneksi stdin (nil saat container berhenti).
func (c *Console) SetStdin(conn net.Conn) {
	c.mu.Lock()
	c.stdin = conn
	c.mu.Unlock()
}

// WriteLine mengirim satu baris perintah ke stdin container.
func (c *Console) WriteLine(s string) error {
	c.mu.Lock()
	conn := c.stdin
	c.mu.Unlock()
	if conn == nil {
		return errors.New("server tidak sedang berjalan")
	}
	_ = conn.SetWriteDeadline(time.Now().Add(5 * time.Second))
	_, err := conn.Write([]byte(s + "\n"))
	return err
}

// Info menulis pesan sistem berwarna ke console.
func (c *Console) Info(msg string) {
	c.Feed([]byte("\x1b[1;36m[kenverse]\x1b[0m " + msg + "\r\n"))
}
