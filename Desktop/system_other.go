//go:build !windows

package main

import (
	"errors"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"syscall"
)

// Used by the tests on Macs and Linux. The program is made for Windows.
const canInstall = false

func runsFromInstalledPlace() bool { return true }
func install(bool) error           { return nil }
func uninstall()                   {}
func setAutostart(bool) error      { return nil }
func autostart() bool              { return false }
func firewallIsOpen() bool         { return true }
func allowThroughFirewall()        {}
func pickFolder(string) string     { return "" }
func hide(string)                  {}
func keepAwake(func() bool)        {}
func stopOthers()                  {}
func ask(string, string) bool      { return false }
func tell(title, text string)      { logf("%s: %s", title, text) }

func dataFolder() string {
	d, _ := os.UserConfigDir()
	return filepath.Join(d, "PhotoWise Backup")
}

func defaultFolder() string {
	h, _ := os.UserHomeDir()
	return filepath.Join(h, "PhotoWise")
}

func openInSystem(what string) {
	c := "xdg-open"
	if runtime.GOOS == "darwin" {
		c = "open"
	}
	_ = exec.Command(c, what).Start()
}

func freeSpace(path string) (int64, bool) {
	var s syscall.Statfs_t
	if syscall.Statfs(path, &s) != nil {
		return 0, false
	}
	return int64(s.Bavail) * int64(s.Bsize), true
}

func isDiskFull(err error) bool { return errors.Is(err, syscall.ENOSPC) }
