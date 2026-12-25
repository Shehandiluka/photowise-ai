package main

import (
	"encoding/json"
	"errors"
	"io"
	"net"
	"net/http"
	"os"
	"strconv"
	"sync/atomic"
	"time"
)

// lan is the side the phone talks to. It answers nobody who can't prove a key, and never hands out files.
type lan struct {
	st     *store
	active atomic.Int64 // when the last piece came in, as Unix seconds
	now    atomic.Pointer[current]
}

type current struct {
	Name  string `json:"name"`
	Bytes int64  `json:"bytes"`
	Done  int64  `json:"done"`
}

const largestList = 8 << 20

func (l *lan) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	id, op := r.PathValue("id"), r.PathValue("op")
	key, ok := l.st.key(id)
	if !ok || r.Method != http.MethodPost {
		http.NotFound(w, r)
		return
	}
	limit := int64(largestList)
	if op == "piece" {
		limit = pieceSize + 64
	}
	box, err := io.ReadAll(http.MaxBytesReader(w, r.Body, limit))
	if err != nil {
		http.Error(w, "too large or cut off", http.StatusBadRequest)
		return
	}
	purpose := op
	q := r.URL.Query()
	if op == "piece" {
		purpose += " " + q.Get("f") + " " + q.Get("i")
	}
	plain, err := open(key, box, requestPurpose(purpose))
	if err != nil {
		// The same answer as for an unknown phone.
		http.NotFound(w, r)
		return
	}
	answer, err := l.do(id, op, q.Get("f"), q.Get("i"), plain)
	if err != nil {
		var p problem
		if !errors.As(err, &p) {
			logf("%s: %v", op, err)
			p = "failed"
		}
		answer = map[string]any{"error": string(p)}
	}
	data, _ := json.Marshal(answer)
	reply, err := seal(key, data, replyPurpose(purpose, box))
	if err != nil {
		http.Error(w, "failed", http.StatusInternalServerError)
		return
	}
	w.Header().Set("Content-Type", "application/octet-stream")
	w.Header().Set("Content-Length", strconv.Itoa(len(reply)))
	_, _ = w.Write(reply)
}

func (l *lan) do(id, op, file, index string, body []byte) (any, error) {
	switch op {
	case "hello":
		var in struct {
			Device string `json:"device"`
		}
		if json.Unmarshal(body, &in) != nil {
			return nil, problem("bad request")
		}
		l.st.greeted(id, in.Device)
		_, err := l.st.incoming()
		free, _ := freeSpace(l.st.snapshot().Folder)
		return map[string]any{"name": computerName(), "free": free, "folder": err == nil, "piece": pieceSize, "version": version}, nil
	case "check":
		var in struct {
			IDs []string `json:"ids"`
		}
		if json.Unmarshal(body, &in) != nil {
			return nil, problem("bad request")
		}
		states := map[string]string{}
		for _, f := range in.IDs {
			if s := l.st.state(f); s != "" {
				states[f] = s
			}
		}
		return map[string]any{"states": states}, nil
	case "begin":
		var in fileInfo
		if json.Unmarshal(body, &in) != nil {
			return nil, problem("bad request")
		}
		if s := l.st.state(in.ID); s != "" {
			return map[string]any{"state": s, "have": []int{}}, nil
		}
		have, err := l.st.begin(in)
		if err != nil {
			return nil, err
		}
		if have == nil {
			have = []int{}
		}
		l.touch()
		l.now.Store(&current{in.Name, in.Bytes, min(in.Bytes, int64(len(have))*pieceSize)})
		return map[string]any{"state": "", "have": have}, nil
	case "piece":
		n, err := strconv.Atoi(index)
		if err != nil {
			return nil, problem("bad request")
		}
		if err := l.st.piece(file, n, body); err != nil {
			return nil, err
		}
		l.touch()
		if c := l.now.Load(); c != nil {
			l.now.Store(&current{c.Name, c.Bytes, min(c.Bytes, c.Done+int64(len(body)))})
		}
		return map[string]any{"ok": true}, nil
	case "finish":
		var in struct {
			ID     string `json:"id"`
			Bytes  int64  `json:"bytes"`
			SHA256 string `json:"sha256"`
		}
		if json.Unmarshal(body, &in) != nil || in.Bytes <= 0 || !validID(in.SHA256) {
			return nil, problem("bad request")
		}
		l.touch()
		s, err := l.st.finish(in.ID, in.Bytes, in.SHA256, 8*time.Second)
		if err != nil {
			return nil, err
		}
		if s == "here" {
			l.now.Store(nil)
		}
		return map[string]any{"state": s}, nil
	}
	return nil, problem("bad request")
}

func (l *lan) touch() { l.active.Store(time.Now().Unix()) }

func (l *lan) isBusy() bool { return time.Now().Unix()-l.active.Load() < 20 }

func (l *lan) serve(listener net.Listener) error {
	mux := http.NewServeMux()
	mux.Handle("/v1/{id}/{op}", l)
	s := &http.Server{Handler: mux, ReadHeaderTimeout: 10 * time.Second, ReadTimeout: 5 * time.Minute, WriteTimeout: 6 * time.Minute, IdleTimeout: 2 * time.Minute, MaxHeaderBytes: 16 << 10}
	return s.Serve(listener)
}

func computerName() string {
	n, err := os.Hostname()
	if err != nil || n == "" {
		return "Computer"
	}
	return n
}
