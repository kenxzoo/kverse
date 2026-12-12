// Paket ws: klien WebSocket minimal (RFC 6455) tanpa dependensi eksternal.
package ws

import (
	"bufio"
	"crypto/rand"
	"crypto/sha1"
	"crypto/tls"
	"encoding/base64"
	"encoding/binary"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/url"
	"strings"
	"sync"
	"time"
)

const guid = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"

// Opcode frame.
const (
	OpText   = 1
	OpBinary = 2
	OpClose  = 8
	OpPing   = 9
	OpPong   = 10
)

// Conn adalah satu koneksi WebSocket.
type Conn struct {
	c      net.Conn
	br     *bufio.Reader
	wmu    sync.Mutex
	client bool
	maxMsg int64
	idle   time.Duration
}

// AcceptKey menghitung nilai Sec-WebSocket-Accept.
func AcceptKey(key string) string {
	h := sha1.Sum([]byte(key + guid))
	return base64.StdEncoding.EncodeToString(h[:])
}

// NewConn membungkus koneksi yang handshake-nya sudah selesai.
func NewConn(nc net.Conn, br *bufio.Reader, client bool) *Conn {
	return &Conn{c: nc, br: br, client: client, maxMsg: 16 << 20}
}

// SetIdleTimeout membatasi lama menunggu data (setiap frame, termasuk pong, mereset).
func (c *Conn) SetIdleTimeout(d time.Duration) { c.idle = d }

// HandshakeError dikembalikan bila server menolak upgrade (mis. 401).
type HandshakeError struct{ Status int }

func (e *HandshakeError) Error() string {
	return fmt.Sprintf("ws: handshake ditolak (HTTP %d)", e.Status)
}

// Dial membuka koneksi keluar. Header tambahan tidak boleh mengandung CR/LF.
func Dial(rawURL string, header http.Header, timeout time.Duration, insecure bool) (*Conn, error) {
	u, err := url.Parse(rawURL)
	if err != nil {
		return nil, err
	}
	secure := u.Scheme == "wss"
	if !secure && u.Scheme != "ws" {
		return nil, errors.New("ws: skema harus ws/wss")
	}
	host := u.Host
	if u.Port() == "" {
		if secure {
			host = net.JoinHostPort(u.Hostname(), "443")
		} else {
			host = net.JoinHostPort(u.Hostname(), "80")
		}
	}
	d := net.Dialer{Timeout: timeout}
	var nc net.Conn
	if secure {
		nc, err = tls.DialWithDialer(&d, "tcp", host, &tls.Config{ServerName: u.Hostname(), InsecureSkipVerify: insecure})
	} else {
		nc, err = d.Dial("tcp", host)
	}
	if err != nil {
		return nil, err
	}

	var kb [16]byte
	if _, err := rand.Read(kb[:]); err != nil {
		nc.Close()
		return nil, err
	}
	key := base64.StdEncoding.EncodeToString(kb[:])
	var sb strings.Builder
	fmt.Fprintf(&sb, "GET %s HTTP/1.1\r\nHost: %s\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: %s\r\nSec-WebSocket-Version: 13\r\n", u.RequestURI(), u.Host, key)
	for k, vs := range header {
		for _, v := range vs {
			if strings.ContainsAny(k+v, "\r\n") {
				nc.Close()
				return nil, errors.New("ws: header tidak valid")
			}
			fmt.Fprintf(&sb, "%s: %s\r\n", k, v)
		}
	}
	sb.WriteString("\r\n")

	_ = nc.SetDeadline(time.Now().Add(timeout))
	if _, err := nc.Write([]byte(sb.String())); err != nil {
		nc.Close()
		return nil, err
	}
	br := bufio.NewReader(nc)
	resp, err := http.ReadResponse(br, &http.Request{Method: "GET"})
	if err != nil {
		nc.Close()
		return nil, err
	}
	if resp.StatusCode != http.StatusSwitchingProtocols {
		nc.Close()
		return nil, &HandshakeError{Status: resp.StatusCode}
	}
	if resp.Header.Get("Sec-WebSocket-Accept") != AcceptKey(key) {
		nc.Close()
		return nil, errors.New("ws: Sec-WebSocket-Accept tidak cocok")
	}
	_ = nc.SetDeadline(time.Time{})
	return NewConn(nc, br, true), nil
}

func (c *Conn) readFrame() (fin bool, opcode int, payload []byte, err error) {
	if c.idle > 0 {
		_ = c.c.SetReadDeadline(time.Now().Add(c.idle))
	}
	var h [2]byte
	if _, err = io.ReadFull(c.br, h[:]); err != nil {
		return
	}
	fin = h[0]&0x80 != 0
	if h[0]&0x70 != 0 {
		err = errors.New("ws: bit RSV tidak didukung")
		return
	}
	opcode = int(h[0] & 0x0f)
	masked := h[1]&0x80 != 0
	n := int64(h[1] & 0x7f)
	if n == 126 {
		var b [2]byte
		if _, err = io.ReadFull(c.br, b[:]); err != nil {
			return
		}
		n = int64(binary.BigEndian.Uint16(b[:]))
	} else if n == 127 {
		var b [8]byte
		if _, err = io.ReadFull(c.br, b[:]); err != nil {
			return
		}
		u := binary.BigEndian.Uint64(b[:])
		if u > 1<<40 {
			err = errors.New("ws: frame terlalu besar")
			return
		}
		n = int64(u)
	}
	if n > c.maxMsg {
		err = errors.New("ws: frame melebihi batas")
		return
	}
	if opcode >= 8 && (n > 125 || !fin) {
		err = errors.New("ws: frame kontrol tidak valid")
		return
	}
	var mask [4]byte
	if masked {
		if _, err = io.ReadFull(c.br, mask[:]); err != nil {
			return
		}
	}
	payload = make([]byte, n)
	if _, err = io.ReadFull(c.br, payload); err != nil {
		return
	}
	if masked {
		for i := range payload {
			payload[i] ^= mask[i%4]
		}
	}
	return
}

// ReadMessage membaca satu pesan utuh (teks/biner). Ping dijawab otomatis.
func (c *Conn) ReadMessage() (int, []byte, error) {
	var msg []byte
	msgOp := 0
	for {
		fin, opcode, payload, err := c.readFrame()
		if err != nil {
			return 0, nil, err
		}
		switch opcode {
		case OpPing:
			_ = c.writeFrame(true, OpPong, payload)
			continue
		case OpPong:
			continue
		case OpClose:
			_ = c.writeFrame(true, OpClose, payload)
			return 0, nil, io.EOF
		case OpText, OpBinary:
			msgOp = opcode
			msg = append(msg[:0], payload...)
		case 0:
			if msgOp == 0 {
				return 0, nil, errors.New("ws: continuation tanpa awal")
			}
			msg = append(msg, payload...)
		default:
			return 0, nil, errors.New("ws: opcode tidak dikenal")
		}
		if int64(len(msg)) > c.maxMsg {
			return 0, nil, errors.New("ws: pesan melebihi batas")
		}
		if fin {
			return msgOp, msg, nil
		}
	}
}

func (c *Conn) writeFrame(fin bool, opcode int, payload []byte) error {
	c.wmu.Lock()
	defer c.wmu.Unlock()
	b0 := byte(opcode)
	if fin {
		b0 |= 0x80
	}
	n := len(payload)
	var maskBit byte
	if c.client {
		maskBit = 0x80
	}
	buf := make([]byte, 0, n+14)
	buf = append(buf, b0)
	switch {
	case n < 126:
		buf = append(buf, maskBit|byte(n))
	case n <= 0xffff:
		buf = append(buf, maskBit|126, byte(n>>8), byte(n))
	default:
		buf = append(buf, maskBit|127)
		var b [8]byte
		binary.BigEndian.PutUint64(b[:], uint64(n))
		buf = append(buf, b[:]...)
	}
	if c.client {
		var mask [4]byte
		if _, err := rand.Read(mask[:]); err != nil {
			return err
		}
		buf = append(buf, mask[:]...)
		for i := 0; i < n; i++ {
			buf = append(buf, payload[i]^mask[i%4])
		}
	} else {
		buf = append(buf, payload...)
	}
	_ = c.c.SetWriteDeadline(time.Now().Add(20 * time.Second))
	_, err := c.c.Write(buf)
	return err
}

// WriteText mengirim satu pesan teks.
func (c *Conn) WriteText(b []byte) error { return c.writeFrame(true, OpText, b) }

// Ping mengirim frame ping.
func (c *Conn) Ping() error { return c.writeFrame(true, OpPing, nil) }

// Close menutup koneksi (kirim frame close, tanpa menunggu balasan).
func (c *Conn) Close() error {
	_ = c.writeFrame(true, OpClose, []byte{0x03, 0xe8})
	return c.c.Close()
}
