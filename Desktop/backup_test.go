package main

import (
	"bytes"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
	"math/rand"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

type tester struct {
	t   *testing.T
	st  *store
	web *httptest.Server
	ph  phone
	dir string
}

func start(t *testing.T) *tester {
	dir := t.TempDir()
	st, err := openStore(filepath.Join(dir, "data"), filepath.Join(dir, "Videos"))
	if err != nil {
		t.Fatal(err)
	}
	x := &tester{t: t, st: st, dir: dir, ph: st.invite()}
	mux := http.NewServeMux()
	mux.Handle("/v1/{id}/{op}", &lan{st: st})
	x.web = httptest.NewServer(mux)
	t.Cleanup(x.web.Close)
	return x
}

func (x *tester) raw(op, query string, box []byte) (int, []byte) {
	r, err := http.Post(x.web.URL+"/v1/"+x.ph.ID+"/"+op+query, "", bytes.NewReader(box))
	if err != nil {
		x.t.Fatal(err)
	}
	defer r.Body.Close()
	b, _ := io.ReadAll(r.Body)
	return r.StatusCode, b
}

func (x *tester) send(op, file string, n int, body []byte) map[string]any {
	x.t.Helper()
	purpose, query := op, ""
	if op == "piece" {
		purpose, query = fmt.Sprintf("piece %s %d", file, n), fmt.Sprintf("?f=%s&i=%d", file, n)
	}
	box, _ := seal(x.ph.Key, body, requestPurpose(purpose))
	code, answer := x.raw(op, query, box)
	if code != 200 {
		x.t.Fatalf("%s: %d", op, code)
	}
	plain, err := open(x.ph.Key, answer, replyPurpose(purpose, box))
	if err != nil {
		x.t.Fatal(err)
	}
	out := map[string]any{}
	_ = json.Unmarshal(plain, &out)
	return out
}

func (x *tester) ask(op string, v any) map[string]any {
	x.t.Helper()
	b, _ := json.Marshal(v)
	return x.send(op, "", 0, b)
}

func sum(b []byte) string { h := sha256.Sum256(b); return hex.EncodeToString(h[:]) }
func video(n int, seed int64) []byte {
	b := make([]byte, n)
	rand.New(rand.NewSource(seed)).Read(b)
	return b
}

var filmed = time.Date(2026, 3, 9, 14, 0, 0, 0, time.Local)

func (x *tester) copy(name string, data []byte, skip map[int]bool) (string, map[string]any) {
	id := sum([]byte(name + sum(data)))
	x.ask("begin", fileInfo{id, name, int64(len(data)), float64(filmed.Unix())})
	for i := 0; i*pieceSize < len(data); i++ {
		if !skip[i] {
			x.send("piece", id, i, data[i*pieceSize:min(len(data), (i+1)*pieceSize)])
		}
	}
	return id, x.ask("finish", map[string]any{"id": id, "bytes": len(data), "sha256": sum(data)})
}

func TestSavesAndVerifies(t *testing.T) {
	x := start(t)
	if a := x.ask("hello", map[string]any{"device": "Test iPhone"}); a["folder"] != true || a["free"].(float64) <= 0 {
		t.Fatal(a)
	}
	if p := x.st.snapshot().Phones; len(p) != 1 || p[0].Name != "Test iPhone" {
		t.Fatal(p)
	}
	data := video(pieceSize*2+12345, 1)
	id, a := x.copy("IMG_0001.MOV", data, nil)
	if a["state"] != "here" {
		t.Fatal(a)
	}
	path := filepath.Join(x.dir, "Videos", "2026-03", "IMG_0001.MOV")
	got, err := os.ReadFile(path)
	if err != nil || !bytes.Equal(got, data) {
		t.Fatal("not the same bytes", err)
	}
	if i, _ := os.Stat(path); !i.ModTime().Equal(filmed) {
		t.Fatal("date", i.ModTime())
	}
	if s := x.ask("check", map[string]any{"ids": []string{id, sum(nil)}})["states"].(map[string]any); s[id] != "here" || len(s) != 1 {
		t.Fatal(s)
	}
	// Another video with the same name keeps both.
	if _, a := x.copy("IMG_0001.MOV", video(5000, 2), nil); a["state"] != "here" {
		t.Fatal(a)
	}
	if again, _ := os.ReadFile(path); !bytes.Equal(again, data) {
		t.Fatal("the first video was replaced")
	}
	if _, err := os.Stat(filepath.Join(x.dir, "Videos", "2026-03", "IMG_0001 (2).MOV")); err != nil {
		t.Fatal(err)
	}
	// The same video under another identity is not kept twice.
	if _, a := x.copy("copy.MOV", data, nil); a["state"] != "here" {
		t.Fatal(a)
	}
	if _, err := os.Stat(filepath.Join(x.dir, "Videos", "2026-03", "copy.MOV")); err == nil {
		t.Fatal("kept twice")
	}
	// A video that was taken away is known, but never called safe.
	_ = os.Remove(path)
	if s := x.ask("check", map[string]any{"ids": []string{id}})["states"].(map[string]any); s[id] != "moved" {
		t.Fatal(s)
	}
	left, _ := os.ReadDir(filepath.Join(x.dir, "Videos", ".incoming"))
	if len(left) != 0 {
		t.Fatal("left behind", left)
	}
}

func TestGoesOnAfterARestart(t *testing.T) {
	x := start(t)
	data := video(pieceSize*3+7, 3)
	id := sum([]byte("a"))
	f := fileInfo{id, "long.mov", int64(len(data)), 0}
	x.ask("begin", f)
	x.send("piece", id, 0, data[:pieceSize])
	x.send("piece", id, 2, data[2*pieceSize:3*pieceSize])
	if a := x.ask("finish", map[string]any{"id": id, "bytes": len(data), "sha256": sum(data)}); a["error"] != "restart" {
		t.Fatal("finished with pieces missing", a)
	}
	x.ask("hello", map[string]any{"device": "x"})
	again, err := openStore(filepath.Join(x.dir, "data"), "unused")
	if err != nil {
		t.Fatal(err)
	}
	// The running program is replaced by a new one that reads the same notes.
	x.st.mu.Lock()
	x.st.busy, x.st.s = again.busy, again.s
	x.st.mu.Unlock()
	if a := x.ask("begin", f); fmt.Sprint(a["have"]) != "[0 2]" {
		t.Fatal(a)
	}
	x.send("piece", id, 1, data[pieceSize:2*pieceSize])
	x.send("piece", id, 3, data[3*pieceSize:])
	if a := x.ask("finish", map[string]any{"id": id, "bytes": len(data), "sha256": sum(data)}); a["state"] != "here" {
		t.Fatal(a)
	}
}

func TestWrongBytesAreNeverCalledSaved(t *testing.T) {
	x := start(t)
	data := video(9000, 4)
	id := sum([]byte("b"))
	x.ask("begin", fileInfo{id, "x.mov", 9000, 0})
	x.send("piece", id, 0, data)
	if a := x.ask("finish", map[string]any{"id": id, "bytes": 9000, "sha256": sum([]byte("other"))}); a["error"] != "restart" {
		t.Fatal(a)
	}
	if a := x.ask("begin", fileInfo{id, "x.mov", 9000, 0}); len(a["have"].([]any)) != 0 {
		t.Fatal("kept the wrong pieces", a)
	}
	x.send("piece", id, 0, data)
	if a := x.ask("finish", map[string]any{"id": id, "bytes": 9000, "sha256": sum(data)}); a["state"] != "here" {
		t.Fatal(a)
	}
}

func TestStrangersGetNothing(t *testing.T) {
	x := start(t)
	box, _ := seal(random(32), []byte("{}"), requestPurpose("hello"))
	if c, _ := x.raw("hello", "", box); c != 404 {
		t.Fatal("wrong key", c)
	}
	good, _ := seal(x.ph.Key, []byte("{}"), requestPurpose("hello"))
	if c, _ := x.raw("check", "", good); c != 404 {
		t.Fatal("a message for one thing was taken for another", c)
	}
	if c, b := x.raw("hello", "", good); c != 200 || strings.Contains(string(b), "name") {
		t.Fatal("readable answer", c)
	}
	ph := x.ph
	x.st.invite()
	x.ph = ph
	x.ask("hello", map[string]any{}) // paired by now, so a newer code doesn't end it
	old := x.st.invite()
	x.st.invite()
	if _, ok := x.st.key(old.ID); ok {
		t.Fatal("an older code still works")
	}
	// A video can't be put outside its folder.
	if _, a := x.copy(`..\..\../../evil.mov`, video(100, 5), nil); a["state"] != "here" {
		t.Fatal(a)
	}
	if e, _ := filepath.Glob(filepath.Join(x.dir, "Videos", "2026-03", "*evil.mov")); len(e) != 1 {
		t.Fatal(e)
	}
	if a := x.ask("begin", fileInfo{"../../x", "x", 1, 0}); a["error"] == nil {
		t.Fatal("took a bad id")
	}
}

func TestFolderThatIsGone(t *testing.T) {
	x := start(t)
	_ = x.st.change(func(s *settings) { s.Folder = filepath.Join(x.dir, "unplugged", "Videos") })
	if a := x.ask("begin", fileInfo{sum(nil), "x.mov", 1, 0}); a["error"] != "folder" {
		t.Fatal(a)
	}
	if a := x.ask("hello", map[string]any{}); a["folder"] != false {
		t.Fatal(a)
	}
	_ = x.st.change(func(s *settings) { s.Folder = filepath.Join(x.dir, "Videos") })
	if a := x.ask("begin", fileInfo{sum(nil), "x.mov", 1 << 60, 0}); a["error"] != "full" {
		t.Fatal(a)
	}
}

func TestNames(t *testing.T) {
	for in, want := range map[string]string{"IMG_1.MOV": "IMG_1.MOV", "a/b:c.mp4": "a_b_c.mp4", "CON.mov": "_CON.mov", "": "Video", "...": "Video", "අපේ ගමන.mov": "අපේ ගමන.mov", "x. .mov": "x. .mov"} {
		if got := cleanName(in); got != want {
			t.Errorf("%q: %q, want %q", in, got, want)
		}
	}
}

func TestPageIsPrivate(t *testing.T) {
	x := start(t)
	p := &page{st: x.st, lan: &lan{st: x.st}, port: 47801, token: "secret", quit: make(chan struct{})}
	try := func(host, token string) int {
		r := httptest.NewRequest("POST", "http://"+host+"/api/pair", strings.NewReader("{}"))
		r.Header.Set("X-Token", token)
		w := httptest.NewRecorder()
		p.handler().ServeHTTP(w, r)
		return w.Code
	}
	if c := try("127.0.0.1:47801", "secret"); c != 200 {
		t.Fatal(c)
	}
	if c := try("127.0.0.1:47801", ""); c != 403 {
		t.Fatal(c)
	}
	if c := try("evil.example:47801", "secret"); c != 404 {
		t.Fatal(c)
	}
}
