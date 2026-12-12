package ws

import (
	"bufio"
	"net"
	"testing"
	"time"
)

func TestAcceptKey(t *testing.T) {
	// Contoh resmi RFC 6455 bagian 1.3
	got := AcceptKey("dGhlIHNhbXBsZSBub25jZQ==")
	want := "s3pPLMBiTxaQ9kYGzzhZRbK+xOo="
	if got != want {
		t.Fatalf("AcceptKey = %s, want %s", got, want)
	}
}

func TestRoundTrip(t *testing.T) {
	a, b := net.Pipe()
	defer a.Close()
	defer b.Close()
	cli := NewConn(a, bufio.NewReader(a), true)
	srv := NewConn(b, bufio.NewReader(b), false)
	srv.SetIdleTimeout(2 * time.Second)

	for _, size := range []int{0, 5, 125, 126, 70000} {
		msg := make([]byte, size)
		for i := range msg {
			msg[i] = byte('a' + i%26)
		}
		errc := make(chan error, 1)
		go func() { errc <- cli.WriteText(msg) }()
		op, data, err := srv.ReadMessage()
		if err != nil {
			t.Fatalf("size %d: %v", size, err)
		}
		if err := <-errc; err != nil {
			t.Fatal(err)
		}
		if op != OpText || string(data) != string(msg) {
			t.Fatalf("size %d: data tidak cocok", size)
		}
	}
}
