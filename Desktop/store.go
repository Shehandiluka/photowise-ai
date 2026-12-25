package main

import (
	"bufio"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"
)

const pieceSize = 8 << 20

type phone struct {
	ID    string    `json:"id"`
	Key   []byte    `json:"key"`
	Name  string    `json:"name"`
	Added time.Time `json:"added"`
	Seen  time.Time `json:"seen"`
}

type saved struct {
	Path   string    `json:"path"`
	Bytes  int64     `json:"bytes"`
	SHA256 string    `json:"sha256"`
	At     time.Time `json:"at"`
}

type settings struct {
	Port   int              `json:"port"`
	Folder string           `json:"folder"`
	Lang   string           `json:"lang"`
	Phones []phone          `json:"phones"`
	Files  map[string]saved `json:"files"`
}

// store keeps what the program knows, and puts arriving videos on the disk.
type store struct {
	mu      sync.Mutex
	path    string
	s       settings
	pending *phone
	busy    map[string]*arrival
}

// arrival is a video that is still on its way.
type arrival struct {
	mu       sync.Mutex
	file     fileInfo
	part     string
	have     map[int]bool
	checking chan struct{}
	err      string
}

type fileInfo struct {
	ID      string  `json:"id"`
	Name    string  `json:"name"`
	Bytes   int64   `json:"bytes"`
	Created float64 `json:"created"`
}

type problem string

func (p problem) Error() string { return string(p) }

const (
	problemFull    = problem("full")    // the disk has no room
	problemFolder  = problem("folder")  // the folder is gone, such as an unplugged disk
	problemRestart = problem("restart") // what arrived is not what was sent, so start this video again
)

func openStore(dir, defaultFolder string) (*store, error) {
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return nil, err
	}
	st := &store{path: filepath.Join(dir, "state.json"), busy: map[string]*arrival{}}
	st.s = settings{Port: 47800, Folder: defaultFolder, Lang: "en"}
	data, err := os.ReadFile(st.path)
	if err == nil {
		if json.Unmarshal(data, &st.s) != nil {
			// Kept aside, never thrown away. The videos themselves are untouched.
			_ = os.Rename(st.path, st.path+".damaged")
		}
	} else if !errors.Is(err, os.ErrNotExist) {
		return nil, err
	}
	if st.s.Files == nil {
		st.s.Files = map[string]saved{}
	}
	return st, nil
}

// save writes a new file and swaps it in, so a power cut never leaves half of one. Call with the lock held.
func (st *store) save() error {
	data, err := json.Marshal(st.s)
	if err != nil {
		return err
	}
	f, err := os.OpenFile(st.path+".new", os.O_CREATE|os.O_TRUNC|os.O_WRONLY, 0o600)
	if err != nil {
		return err
	}
	_, err = f.Write(data)
	if err == nil {
		err = f.Sync()
	}
	if e := f.Close(); err == nil {
		err = e
	}
	if err != nil {
		return err
	}
	return os.Rename(st.path+".new", st.path)
}

func (st *store) change(f func(*settings)) error {
	st.mu.Lock()
	defer st.mu.Unlock()
	f(&st.s)
	return st.save()
}

func (st *store) snapshot() settings {
	st.mu.Lock()
	defer st.mu.Unlock()
	c := st.s
	c.Phones = append([]phone{}, st.s.Phones...)
	c.Files = nil
	return c
}

// invite makes the key for one more phone. It counts only once that phone has used it, and only the newest one works.
func (st *store) invite() phone {
	st.mu.Lock()
	defer st.mu.Unlock()
	st.pending = &phone{ID: hex.EncodeToString(random(8)), Key: random(32), Added: time.Now()}
	return *st.pending
}

func (st *store) key(id string) ([]byte, bool) {
	st.mu.Lock()
	defer st.mu.Unlock()
	for _, p := range st.s.Phones {
		if p.ID == id {
			return p.Key, true
		}
	}
	if p := st.pending; p != nil && p.ID == id && time.Since(p.Added) < 15*time.Minute {
		return p.Key, true
	}
	return nil, false
}

// greeted is called when a phone has proven its key.
func (st *store) greeted(id, name string) {
	st.mu.Lock()
	defer st.mu.Unlock()
	if p := st.pending; p != nil && p.ID == id {
		p.Added = time.Now()
		st.s.Phones = append(st.s.Phones, *p)
		st.pending = nil
	}
	for i := range st.s.Phones {
		if st.s.Phones[i].ID == id {
			if name != "" {
				st.s.Phones[i].Name = short(name, 60)
			}
			st.s.Phones[i].Seen = time.Now()
		}
	}
	_ = st.save()
}

// state tells where a video is: "here" when the saved file is in its place, "moved" when it was saved and is no longer there.
func (st *store) state(id string) string {
	st.mu.Lock()
	f, ok := st.s.Files[id]
	st.mu.Unlock()
	if !ok {
		return ""
	}
	if i, err := os.Stat(f.Path); err == nil && i.Size() == f.Bytes {
		return "here"
	}
	return "moved"
}

func (st *store) incoming() (string, error) {
	st.mu.Lock()
	folder := st.s.Folder
	st.mu.Unlock()
	// Only the last part of the path may be created. A missing disk must not turn into a folder somewhere else.
	if _, err := os.Stat(filepath.Dir(folder)); err != nil {
		return "", problemFolder
	}
	in := filepath.Join(folder, ".incoming")
	if err := os.MkdirAll(in, 0o755); err != nil {
		return "", problemFolder
	}
	hide(in)
	return in, nil
}

func validID(id string) bool {
	if len(id) != 64 {
		return false
	}
	_, err := hex.DecodeString(id)
	return err == nil
}

// begin gets ready for a video and says which pieces are here already.
func (st *store) begin(f fileInfo) (have []int, err error) {
	if !validID(f.ID) {
		return nil, problem("bad request")
	}
	in, err := st.incoming()
	if err != nil {
		return nil, err
	}
	st.mu.Lock()
	a := st.busy[f.ID]
	if a == nil || a.part != filepath.Join(in, f.ID+".part") {
		a = &arrival{part: filepath.Join(in, f.ID+".part"), have: map[int]bool{}}
		a.load()
		st.busy[f.ID] = a
	}
	st.mu.Unlock()
	a.mu.Lock()
	defer a.mu.Unlock()
	a.file = f
	for i := range a.have {
		have = append(have, i)
	}
	sort.Ints(have)
	left := f.Bytes - int64(len(have))*pieceSize
	if free, ok := freeSpace(in); ok && left > 0 && free < left+(200<<20) {
		return nil, problemFull
	}
	return have, nil
}

// load reads the list of pieces that arrived before the program or the computer was restarted.
func (a *arrival) load() {
	if _, err := os.Stat(a.part); err != nil {
		_ = os.Remove(a.part + ".list")
		return
	}
	l, err := os.Open(a.part + ".list")
	if err != nil {
		return
	}
	defer l.Close()
	for s := bufio.NewScanner(l); s.Scan(); {
		if n, err := strconv.Atoi(s.Text()); err == nil {
			a.have[n] = true
		}
	}
}

func (st *store) arrival(id string) *arrival {
	st.mu.Lock()
	defer st.mu.Unlock()
	return st.busy[id]
}

func (st *store) piece(id string, n int, data []byte) error {
	a := st.arrival(id)
	if a == nil || n < 0 || n > 1<<20 || len(data) == 0 || len(data) > pieceSize {
		return problemRestart
	}
	a.mu.Lock()
	defer a.mu.Unlock()
	if a.checking != nil {
		return nil
	}
	f, err := os.OpenFile(a.part, os.O_CREATE|os.O_WRONLY, 0o644)
	if err != nil {
		return diskProblem(err)
	}
	_, err = f.WriteAt(data, int64(n)*pieceSize)
	if e := f.Close(); err == nil {
		err = e
	}
	if err != nil {
		return diskProblem(err)
	}
	l, err := os.OpenFile(a.part+".list", os.O_CREATE|os.O_APPEND|os.O_WRONLY, 0o644)
	if err != nil {
		return diskProblem(err)
	}
	_, err = fmt.Fprintln(l, n)
	if e := l.Close(); err == nil {
		err = e
	}
	if err != nil {
		return diskProblem(err)
	}
	a.have[n] = true
	return nil
}

func diskProblem(err error) error {
	if isDiskFull(err) {
		return problemFull
	}
	logf("disk: %v", err)
	return problemFolder
}

// finish reads the whole file back from the disk and compares it with what the phone sent. Only then does it get its name.
// Big files take a while, so it answers "checking" after a few seconds and the phone asks again.
func (st *store) finish(id string, bytes int64, sum string, wait time.Duration) (string, error) {
	if s := st.state(id); s == "here" {
		return s, nil
	}
	a := st.arrival(id)
	if a == nil {
		return "", problemRestart
	}
	a.mu.Lock()
	if a.checking == nil {
		pieces := int((bytes + pieceSize - 1) / pieceSize)
		for i := 0; i < pieces; i++ {
			if !a.have[i] {
				a.mu.Unlock()
				return "", problemRestart
			}
		}
		a.checking, a.err = make(chan struct{}), ""
		go st.check(a, bytes, sum)
	}
	done := a.checking
	a.mu.Unlock()
	select {
	case <-done:
	case <-time.After(wait):
		return "checking", nil
	}
	a.mu.Lock()
	defer a.mu.Unlock()
	if a.err != "" {
		return "", problem(a.err)
	}
	return "here", nil
}

func (st *store) check(a *arrival, bytes int64, sum string) {
	err := st.settle(a, bytes, sum)
	a.mu.Lock()
	if err != nil {
		logf("%s: %v", a.file.Name, err)
		a.err = err.Error()
	}
	close(a.checking)
	a.mu.Unlock()
	// Gone from the list either way: saved, or to be sent again from the start.
	st.mu.Lock()
	if st.busy[a.file.ID] == a {
		delete(st.busy, a.file.ID)
	}
	st.mu.Unlock()
}

func (st *store) settle(a *arrival, bytes int64, sum string) error {
	forget := func() {
		_ = os.Remove(a.part)
		_ = os.Remove(a.part + ".list")
	}
	f, err := os.OpenFile(a.part, os.O_RDWR, 0o644)
	if err != nil {
		return problemRestart
	}
	h := sha256.New()
	n := int64(0)
	if err = f.Sync(); err == nil {
		n, err = io.CopyBuffer(h, f, make([]byte, 1<<20))
	}
	if e := f.Close(); err == nil {
		err = e
	}
	if err != nil {
		return diskProblem(err)
	}
	if n != bytes || !strings.EqualFold(hex.EncodeToString(h.Sum(nil)), sum) {
		forget()
		return problemRestart
	}
	sum = strings.ToLower(sum)
	when := time.Now()
	if a.file.Created > 0 {
		when = time.Unix(int64(a.file.Created), 0)
	}
	st.mu.Lock()
	defer st.mu.Unlock()
	// The same video from another phone, or from this one after a restore.
	for _, s := range st.s.Files {
		if s.SHA256 == sum && s.Bytes == bytes {
			if i, err := os.Stat(s.Path); err == nil && i.Size() == bytes {
				forget()
				st.s.Files[a.file.ID] = s
				return st.save()
			}
		}
	}
	dir := filepath.Join(st.s.Folder, when.Format("2006-01"))
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return diskProblem(err)
	}
	_ = os.Chtimes(a.part, when, when)
	path, err := moveWithoutReplacing(a.part, dir, cleanName(a.file.Name))
	if err != nil {
		return diskProblem(err)
	}
	_ = os.Remove(a.part + ".list")
	st.s.Files[a.file.ID] = saved{Path: path, Bytes: bytes, SHA256: sum, At: time.Now()}
	return st.save()
}

// moveWithoutReplacing gives a file its name, adding a number when that name is taken. It never writes over anything.
func moveWithoutReplacing(from, dir, name string) (string, error) {
	ext := filepath.Ext(name)
	stem := strings.TrimSuffix(name, ext)
	for n := 1; n < 10000; n++ {
		to := filepath.Join(dir, name)
		if n > 1 {
			to = filepath.Join(dir, fmt.Sprintf("%s (%d)%s", stem, n, ext))
		}
		// Claims the name first, so two videos can't pick the same one.
		f, err := os.OpenFile(to, os.O_CREATE|os.O_EXCL|os.O_WRONLY, 0o644)
		if errors.Is(err, os.ErrExist) {
			continue
		}
		if err != nil {
			return "", err
		}
		_ = f.Close()
		if err := os.Rename(from, to); err != nil {
			_ = os.Remove(to)
			return "", err
		}
		return to, nil
	}
	return "", errors.New("no free name")
}

// cleanName keeps a name to what Windows accepts and never lets it lead to another folder.
func cleanName(name string) string {
	name = strings.Map(func(r rune) rune {
		if r < 32 || r == 127 || strings.ContainsRune(`<>:"/\|?*`, r) {
			return '_'
		}
		return r
	}, name)
	name = strings.Trim(name, ". ")
	ext := filepath.Ext(name)
	stem := short(strings.TrimSuffix(name, ext), 120)
	base := strings.ToUpper(strings.SplitN(stem, ".", 2)[0])
	switch {
	case stem == "":
		stem = "Video"
	case base == "CON" || base == "PRN" || base == "AUX" || base == "NUL" || len(base) == 4 && (strings.HasPrefix(base, "COM") || strings.HasPrefix(base, "LPT")):
		stem = "_" + stem
	}
	return stem + short(ext, 12)
}

func short(s string, n int) string {
	r := []rune(s)
	if len(r) > n {
		r = r[:n]
	}
	return string(r)
}

type listed struct {
	Name   string    `json:"name"`
	Bytes  int64     `json:"bytes"`
	At     time.Time `json:"at"`
	IsHere bool      `json:"here"`
}

func (st *store) recent(n int) (list []listed, count int, bytes int64) {
	st.mu.Lock()
	all := make([]saved, 0, len(st.s.Files))
	seen := map[string]bool{}
	for _, f := range st.s.Files {
		if !seen[f.Path] {
			seen[f.Path] = true
			all = append(all, f)
			bytes += f.Bytes
		}
	}
	st.mu.Unlock()
	sort.Slice(all, func(i, j int) bool { return all[i].At.After(all[j].At) })
	for i := 0; i < len(all) && i < n; i++ {
		_, err := os.Stat(all[i].Path)
		list = append(list, listed{filepath.Base(all[i].Path), all[i].Bytes, all[i].At, err == nil})
	}
	return list, len(all), bytes
}
