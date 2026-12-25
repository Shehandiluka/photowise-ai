package main

import (
	"crypto/subtle"
	_ "embed"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"net"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"sync"
	"time"

	qrcode "github.com/skip2/go-qrcode"
)

//go:embed page.html
var pageHTML string

// page is the program's own window: a page that only this computer can open.
type page struct {
	st    *store
	lan   *lan
	port  int
	token string
	quit  chan struct{}

	mu       sync.Mutex
	askedAt  time.Time
	starts   bool
	firewall bool
}

// windows remembers what Windows said, since asking starts another program each time.
func (p *page) windows(again bool) (starts, firewall bool) {
	p.mu.Lock()
	defer p.mu.Unlock()
	if again || time.Since(p.askedAt) > 20*time.Second {
		p.starts, p.firewall, p.askedAt = autostart(), firewallIsOpen(), time.Now()
	}
	return p.starts, p.firewall
}

func (p *page) handler() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /ping", func(w http.ResponseWriter, r *http.Request) { fmt.Fprint(w, "photowise") })
	mux.HandleFunc("GET /{$}", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		w.Header().Set("Content-Security-Policy", "default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; connect-src 'self'; img-src data:; frame-ancestors 'none'")
		fmt.Fprint(w, strings.Replace(pageHTML, "{{token}}", p.token, 1))
	})
	mux.HandleFunc("/api/{name}", p.api)
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		// Another site can point its own name at this computer. Only these two names are ours.
		if r.Host != fmt.Sprintf("127.0.0.1:%d", p.port) && r.Host != fmt.Sprintf("localhost:%d", p.port) {
			http.NotFound(w, r)
			return
		}
		w.Header().Set("Cache-Control", "no-store")
		w.Header().Set("X-Content-Type-Options", "nosniff")
		mux.ServeHTTP(w, r)
	})
}

func (p *page) api(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost || subtle.ConstantTimeCompare([]byte(r.Header.Get("X-Token")), []byte(p.token)) != 1 {
		http.Error(w, "no", http.StatusForbidden)
		return
	}
	var in struct {
		Value string `json:"value"`
		On    bool   `json:"on"`
	}
	_ = json.NewDecoder(http.MaxBytesReader(w, r.Body, 64<<10)).Decode(&in)
	fail := ""
	switch r.PathValue("name") {
	case "state":
	case "pair":
		link := pairLink(p.st.invite(), p.st.snapshot().Port)
		q, err := qrcode.New(link, qrcode.Low)
		if err != nil {
			fail = err.Error()
			break
		}
		reply(w, map[string]any{"qr": q.Bitmap(), "link": link})
		return
	case "lang":
		if in.Value == "en" || in.Value == "si" {
			_ = p.st.change(func(s *settings) { s.Lang = in.Value })
		}
	case "pick":
		if f := pickFolder(p.st.snapshot().Folder); f != "" {
			fail = p.setFolder(f)
		}
	case "folder":
		fail = p.setFolder(in.Value)
	case "open":
		f := p.st.snapshot().Folder
		_ = os.MkdirAll(f, 0o755)
		openInSystem(f)
	case "autostart":
		if err := setAutostart(in.On); err != nil {
			fail = err.Error()
		}
	case "firewall":
		allowThroughFirewall()
	case "forget":
		_ = p.st.change(func(s *settings) {
			keep := []phone{}
			for _, x := range s.Phones {
				if x.ID != in.Value {
					keep = append(keep, x)
				}
			}
			s.Phones = keep
		})
	case "remove":
		uninstall()
		time.AfterFunc(500*time.Millisecond, func() { close(p.quit) })
	case "quit":
		time.AfterFunc(300*time.Millisecond, func() { close(p.quit) })
	default:
		http.NotFound(w, r)
		return
	}
	s := p.state(r.PathValue("name") == "autostart")
	s["problem"] = fail
	reply(w, s)
}

func reply(w http.ResponseWriter, v any) {
	w.Header().Set("Content-Type", "application/json")
	_ = json.NewEncoder(w).Encode(v)
}

func (p *page) setFolder(f string) string {
	f = filepath.Clean(strings.TrimSpace(f))
	if !filepath.IsAbs(f) || f == filepath.Dir(f) {
		return "folder"
	}
	if err := os.MkdirAll(f, 0o755); err != nil {
		return "folder"
	}
	// Tried now, so a folder that can't be written to is found here and not tonight.
	t, err := os.CreateTemp(f, ".photowise-*")
	if err != nil {
		return "folder"
	}
	_ = t.Close()
	_ = os.Remove(t.Name())
	if err := p.st.change(func(s *settings) { s.Folder = f }); err != nil {
		return "folder"
	}
	return ""
}

func (p *page) state(again bool) map[string]any {
	s := p.st.snapshot()
	type shown struct {
		ID   string    `json:"id"`
		Name string    `json:"name"`
		Seen time.Time `json:"seen"`
	}
	phones := []shown{}
	for _, x := range s.Phones {
		phones = append(phones, shown{x.ID, x.Name, x.Seen})
	}
	recent, count, bytes := p.st.recent(12)
	if recent == nil {
		recent = []listed{}
	}
	_, err := p.st.incoming()
	free, _ := freeSpace(s.Folder)
	starts, firewall := p.windows(again)
	var now any
	if c := p.lan.now.Load(); c != nil && p.lan.isBusy() {
		now = c
	}
	return map[string]any{"computer": computerName(), "version": version, "lang": s.Lang, "folder": s.Folder, "folderOK": err == nil, "free": free, "phones": phones, "recent": recent,
		"count": count, "bytes": bytes, "now": now, "autostart": starts, "firewall": firewall, "installed": canInstall, "addresses": addresses()}
}

// pairLink is what the QR code holds. The key in it never travels over the network.
func pairLink(ph phone, port int) string {
	v := url.Values{"v": {"1"}, "i": {ph.ID}, "k": {base64.RawURLEncoding.EncodeToString(ph.Key)}, "a": {strings.Join(addresses(), ",")}, "p": {fmt.Sprint(port)}, "n": {short(computerName(), 40)}}
	return "photowise://pair?" + v.Encode()
}

// addresses lists where the phone may find this computer, the likeliest first.
func addresses() []string {
	first := ""
	// Nothing is sent. This only asks which of our own addresses would be used.
	if c, err := net.Dial("udp4", "192.0.2.1:9"); err == nil {
		first = c.LocalAddr().(*net.UDPAddr).IP.String()
		_ = c.Close()
	}
	list := []string{}
	all, _ := net.Interfaces()
	for _, i := range all {
		n := strings.ToLower(i.Name)
		if i.Flags&net.FlagUp == 0 || i.Flags&net.FlagLoopback != 0 || strings.Contains(n, "vethernet") || strings.Contains(n, "virtualbox") || strings.Contains(n, "vmware") || strings.Contains(n, "docker") {
			continue
		}
		as, _ := i.Addrs()
		for _, a := range as {
			if ip, ok := a.(*net.IPNet); ok && ip.IP.To4() != nil && ip.IP.IsPrivate() {
				list = append(list, ip.IP.String())
			}
		}
	}
	sort.SliceStable(list, func(a, b int) bool { return list[a] == first && list[b] != first })
	return list[:min(len(list), 4)]
}

func newToken() string { return hex.EncodeToString(random(24)) }
