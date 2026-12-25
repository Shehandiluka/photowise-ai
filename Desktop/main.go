// PhotoWise Backup runs in the background on a computer and saves the large videos that PhotoWise on an iPhone sends over Wi-Fi.
package main

import (
	"flag"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"sync"
	"time"
)

var version = "1.0.0"

var logMu sync.Mutex
var logTo io.Writer = os.Stderr

func logf(format string, a ...any) {
	logMu.Lock()
	defer logMu.Unlock()
	fmt.Fprintf(logTo, time.Now().Format("2006-01-02 15:04:05 ")+format+"\n", a...)
}

func main() {
	background := flag.Bool("background", false, "start without opening the page")
	data := flag.String("data", dataFolder(), "where the program keeps its own notes")
	folder := flag.String("folder", defaultFolder(), "where videos go the first time")
	quiet := flag.Bool("quiet-install", false, "install without asking")
	installed := flag.Bool("installed", false, "run from here without installing")
	invite := flag.Bool("print-link", false, "print a pairing link, for tests")
	port := flag.Int("port", 0, "port to listen on, for tests")
	remove := flag.Bool("uninstall", false, "take the program off this computer")
	flag.Parse()

	if *remove {
		if canInstall && ask("PhotoWise Backup", "Remove PhotoWise Backup from this computer? The saved videos stay.\n\nPhotoWise Backup අයින් කරන්නද? Save කරපු videos එහෙමම තියෙනවා.") {
			stopOthers()
			uninstall()
		}
		return
	}

	if canInstall && !*installed && !runsFromInstalledPlace() {
		if err := install(*quiet); err != nil {
			tell("PhotoWise Backup", "Couldn't install: "+err.Error())
			os.Exit(1)
		}
		return
	}
	if l, err := openLog(*data); err == nil {
		logTo = l
		log.SetOutput(l)
	}
	st, err := openStore(*data, *folder)
	if err != nil {
		tell("PhotoWise Backup", "Couldn't open its folder: "+err.Error())
		os.Exit(1)
	}
	if *port != 0 {
		_ = st.change(func(s *settings) { s.Port = *port })
	}
	wanted := st.snapshot().Port
	// Started twice: the one that is running shows its page.
	if isRunning(wanted + 1) {
		if !*background {
			openInSystem(fmt.Sprintf("http://127.0.0.1:%d/", wanted+1))
		}
		return
	}
	phoneSide, own, got, err := listen(wanted)
	if err != nil {
		tell("PhotoWise Backup", "Couldn't open a connection: "+err.Error())
		os.Exit(1)
	}
	if got != wanted {
		_ = st.change(func(s *settings) { s.Port = got })
	}
	l := &lan{st: st}
	p := &page{st: st, lan: l, port: got + 1, token: newToken(), quit: make(chan struct{})}
	go func() { logf("phone side ended: %v", l.serve(phoneSide)) }()
	go func() {
		s := &http.Server{Handler: p.handler(), ReadHeaderTimeout: 10 * time.Second}
		logf("page ended: %v", s.Serve(own))
	}()
	go keepAwake(l.isBusy)
	logf("PhotoWise Backup %s, port %d", version, got)
	if *invite {
		fmt.Println(pairLink(st.invite(), got))
	}
	if !*background {
		openInSystem(fmt.Sprintf("http://127.0.0.1:%d/", got+1))
	}
	<-p.quit
}

// listen takes the usual port, or the next pair that is free.
func listen(port int) (phoneSide, own net.Listener, got int, err error) {
	for i := 0; i < 20; i += 2 {
		if phoneSide, err = net.Listen("tcp4", fmt.Sprintf(":%d", port+i)); err != nil {
			continue
		}
		if own, err = net.Listen("tcp4", fmt.Sprintf("127.0.0.1:%d", port+i+1)); err == nil {
			return phoneSide, own, port + i, nil
		}
		_ = phoneSide.Close()
	}
	return nil, nil, 0, err
}

func isRunning(port int) bool {
	c := http.Client{Timeout: 2 * time.Second}
	r, err := c.Get(fmt.Sprintf("http://127.0.0.1:%d/ping", port))
	if err != nil {
		return false
	}
	defer r.Body.Close()
	b, _ := io.ReadAll(io.LimitReader(r.Body, 20))
	return string(b) == "photowise"
}

// openLog starts over when the log grows past 1 MB.
func openLog(dir string) (io.Writer, error) {
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return nil, err
	}
	path := filepath.Join(dir, "log.txt")
	if i, err := os.Stat(path); err == nil && i.Size() > 1<<20 {
		_ = os.Rename(path, path+".old")
	}
	return os.OpenFile(path, os.O_CREATE|os.O_APPEND|os.O_WRONLY, 0o600)
}
