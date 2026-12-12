// Paket docker: klien Docker Engine API lewat unix socket (hanya stdlib).
package docker

import (
	"bufio"
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/url"
	"strings"
	"time"
)

// Client berbicara ke Docker Engine.
type Client struct {
	sock string
	hc   *http.Client
}

// APIError adalah error dari Docker Engine.
type APIError struct {
	Status  int
	Message string
}

func (e *APIError) Error() string { return fmt.Sprintf("docker %d: %s", e.Status, e.Message) }

// IsNotFound true bila error 404 dari Docker.
func IsNotFound(err error) bool {
	var ae *APIError
	return errors.As(err, &ae) && ae.Status == http.StatusNotFound
}

// New membuat klien untuk socket tertentu.
func New(sock string) *Client {
	tr := &http.Transport{
		DialContext: func(ctx context.Context, _, _ string) (net.Conn, error) {
			var d net.Dialer
			return d.DialContext(ctx, "unix", sock)
		},
		MaxIdleConns:    4,
		IdleConnTimeout: 30 * time.Second,
	}
	return &Client{sock: sock, hc: &http.Client{Transport: tr}}
}

func (c *Client) request(ctx context.Context, method, path string, body any) (*http.Response, error) {
	var rd io.Reader
	if body != nil {
		b, err := json.Marshal(body)
		if err != nil {
			return nil, err
		}
		rd = bytes.NewReader(b)
	}
	req, err := http.NewRequestWithContext(ctx, method, "http://docker"+path, rd)
	if err != nil {
		return nil, err
	}
	if body != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	return c.hc.Do(req)
}

func (c *Client) call(ctx context.Context, method, path string, body any, out any) error {
	resp, err := c.request(ctx, method, path, body)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	data, _ := io.ReadAll(io.LimitReader(resp.Body, 8<<20))
	if resp.StatusCode >= 400 {
		var e struct {
			Message string `json:"message"`
		}
		_ = json.Unmarshal(data, &e)
		msg := e.Message
		if msg == "" {
			msg = strings.TrimSpace(string(data))
		}
		return &APIError{Status: resp.StatusCode, Message: msg}
	}
	if out != nil && len(data) > 0 {
		return json.Unmarshal(data, out)
	}
	return nil
}

// VersionInfo hasil GET /version.
type VersionInfo struct {
	Version    string `json:"Version"`
	APIVersion string `json:"ApiVersion"`
	OS         string `json:"Os"`
	Arch       string `json:"Arch"`
}

// Version mengambil versi Docker.
func (c *Client) Version(ctx context.Context) (*VersionInfo, error) {
	var v VersionInfo
	if err := c.call(ctx, "GET", "/version", nil, &v); err != nil {
		return nil, err
	}
	return &v, nil
}

// ImageExists memeriksa image lokal.
func (c *Client) ImageExists(ctx context.Context, image string) (bool, error) {
	err := c.call(ctx, "GET", "/images/"+image+"/json", nil, nil)
	if err == nil {
		return true, nil
	}
	if IsNotFound(err) {
		return false, nil
	}
	return false, err
}

// PullImage menarik image; progress dilaporkan lewat callback (boleh nil).
func (c *Client) PullImage(ctx context.Context, image string, progress func(string)) error {
	resp, err := c.request(ctx, "POST", "/images/create?fromImage="+url.QueryEscape(image), nil)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode >= 400 {
		b, _ := io.ReadAll(io.LimitReader(resp.Body, 4096))
		return &APIError{Status: resp.StatusCode, Message: strings.TrimSpace(string(b))}
	}
	dec := json.NewDecoder(resp.Body)
	last := ""
	for {
		var m struct {
			Status string `json:"status"`
			Error  string `json:"error"`
		}
		if err := dec.Decode(&m); err != nil {
			if err == io.EOF {
				return nil
			}
			return err
		}
		if m.Error != "" {
			return errors.New(m.Error)
		}
		if progress != nil && m.Status != "" && m.Status != last && !strings.HasPrefix(m.Status, "Downloading") && !strings.HasPrefix(m.Status, "Extracting") {
			last = m.Status
			progress(m.Status)
		}
	}
}

// NetworkEnsure membuat network bridge bila belum ada.
func (c *Client) NetworkEnsure(ctx context.Context, name string, labels map[string]string) error {
	err := c.call(ctx, "GET", "/networks/"+name, nil, nil)
	if err == nil {
		return nil
	}
	if !IsNotFound(err) {
		return err
	}
	body := map[string]any{"Name": name, "Driver": "bridge", "Labels": labels}
	return c.call(ctx, "POST", "/networks/create", body, nil)
}

// NetworkRemove menghapus network (abaikan bila tidak ada).
func (c *Client) NetworkRemove(ctx context.Context, name string) error {
	err := c.call(ctx, "DELETE", "/networks/"+name, nil, nil)
	if err != nil && !IsNotFound(err) {
		return err
	}
	return nil
}

// Create membuat container dan mengembalikan ID.
func (c *Client) Create(ctx context.Context, name string, spec any) (string, error) {
	var out struct {
		ID string `json:"Id"`
	}
	if err := c.call(ctx, "POST", "/containers/create?name="+url.QueryEscape(name), spec, &out); err != nil {
		return "", err
	}
	return out.ID, nil
}

// Start menjalankan container.
func (c *Client) Start(ctx context.Context, id string) error {
	return c.call(ctx, "POST", "/containers/"+id+"/start", nil, nil)
}

// Kill mengirim sinyal ke container.
func (c *Client) Kill(ctx context.Context, id, signal string) error {
	return c.call(ctx, "POST", "/containers/"+id+"/kill?signal="+url.QueryEscape(signal), nil, nil)
}

// Remove menghapus container (paksa) beserta volume anonimnya.
func (c *Client) Remove(ctx context.Context, id string) error {
	err := c.call(ctx, "DELETE", "/containers/"+id+"?force=1&v=1", nil, nil)
	if err != nil && !IsNotFound(err) {
		return err
	}
	return nil
}

// InspectInfo ringkasan state container.
type InspectInfo struct {
	ID    string `json:"Id"`
	State struct {
		Running   bool   `json:"Running"`
		Status    string `json:"Status"`
		ExitCode  int    `json:"ExitCode"`
		OOMKilled bool   `json:"OOMKilled"`
	} `json:"State"`
}

// Inspect membaca state container.
func (c *Client) Inspect(ctx context.Context, id string) (*InspectInfo, error) {
	var v InspectInfo
	if err := c.call(ctx, "GET", "/containers/"+id+"/json", nil, &v); err != nil {
		return nil, err
	}
	return &v, nil
}

// ListItem satu entri daftar container.
type ListItem struct {
	ID     string            `json:"Id"`
	Names  []string          `json:"Names"`
	State  string            `json:"State"`
	Labels map[string]string `json:"Labels"`
}

// ListManaged mendaftar container berlabel kenverse.managed=1.
func (c *Client) ListManaged(ctx context.Context) ([]ListItem, error) {
	f := url.QueryEscape(`{"label":["kenverse.managed=1"]}`)
	var out []ListItem
	if err := c.call(ctx, "GET", "/containers/json?all=1&filters="+f, nil, &out); err != nil {
		return nil, err
	}
	return out, nil
}

// Wait menunggu container berhenti dan mengembalikan exit code.
func (c *Client) Wait(ctx context.Context, id string) (int, error) {
	var out struct {
		StatusCode int `json:"StatusCode"`
	}
	if err := c.call(ctx, "POST", "/containers/"+id+"/wait?condition=not-running", nil, &out); err != nil {
		return -1, err
	}
	return out.StatusCode, nil
}

// Logs mengambil N baris terakhir (container TTY -> output mentah).
func (c *Client) Logs(ctx context.Context, id string, tail int) ([]byte, error) {
	resp, err := c.request(ctx, "GET", fmt.Sprintf("/containers/%s/logs?stdout=1&stderr=1&tail=%d", id, tail), nil)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	if resp.StatusCode >= 400 {
		return nil, &APIError{Status: resp.StatusCode, Message: "logs gagal"}
	}
	return io.ReadAll(io.LimitReader(resp.Body, 1<<20))
}

// Attach membuka stream dua arah ke container (TTY: aliran mentah tanpa header mux).
func (c *Client) Attach(ctx context.Context, id string, stdin bool) (net.Conn, *bufio.Reader, error) {
	var d net.Dialer
	conn, err := d.DialContext(ctx, "unix", c.sock)
	if err != nil {
		return nil, nil, err
	}
	in := 0
	if stdin {
		in = 1
	}
	req := fmt.Sprintf("POST /containers/%s/attach?stream=1&stdin=%d&stdout=1&stderr=1 HTTP/1.1\r\nHost: docker\r\nUpgrade: tcp\r\nConnection: Upgrade\r\nContent-Length: 0\r\n\r\n", id, in)
	if _, err := conn.Write([]byte(req)); err != nil {
		conn.Close()
		return nil, nil, err
	}
	br := bufio.NewReader(conn)
	resp, err := http.ReadResponse(br, &http.Request{Method: "POST"})
	if err != nil {
		conn.Close()
		return nil, nil, err
	}
	if resp.StatusCode != http.StatusSwitchingProtocols && resp.StatusCode != http.StatusOK {
		conn.Close()
		return nil, nil, &APIError{Status: resp.StatusCode, Message: "attach ditolak"}
	}
	return conn, br, nil
}

// Stats potongan JSON statistik container yang dipakai.
type Stats struct {
	CPUStats    CPUStats `json:"cpu_stats"`
	PreCPUStats CPUStats `json:"precpu_stats"`
	MemoryStats struct {
		Usage uint64 `json:"usage"`
		Limit uint64 `json:"limit"`
		Stats struct {
			Cache        uint64 `json:"cache"`
			InactiveFile uint64 `json:"inactive_file"`
		} `json:"stats"`
	} `json:"memory_stats"`
	Networks map[string]struct {
		RxBytes uint64 `json:"rx_bytes"`
		TxBytes uint64 `json:"tx_bytes"`
	} `json:"networks"`
}

// CPUStats bagian cpu_stats.
type CPUStats struct {
	CPUUsage struct {
		TotalUsage uint64 `json:"total_usage"`
	} `json:"cpu_usage"`
	SystemUsage uint64 `json:"system_cpu_usage"`
	OnlineCPUs  uint32 `json:"online_cpus"`
}

// StreamStats membaca stream statistik sampai ctx dibatalkan atau container berhenti.
func (c *Client) StreamStats(ctx context.Context, id string, fn func(*Stats)) error {
	resp, err := c.request(ctx, "GET", "/containers/"+id+"/stats?stream=true", nil)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode >= 400 {
		return &APIError{Status: resp.StatusCode, Message: "stats gagal"}
	}
	dec := json.NewDecoder(resp.Body)
	for {
		var s Stats
		if err := dec.Decode(&s); err != nil {
			if err == io.EOF {
				return nil
			}
			return err
		}
		fn(&s)
	}
}
