package main

import (
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
	"syscall"
	"time"
	"unsafe"
)

const (
	canInstall = true
	exeName    = "PhotoWise Backup.exe"
	ruleName   = "PhotoWise Backup"
	runKey     = `HKCU\Software\Microsoft\Windows\CurrentVersion\Run`
	removeKey  = `HKCU\Software\Microsoft\Windows\CurrentVersion\Uninstall\PhotoWise Backup`
)

var (
	user32   = syscall.NewLazyDLL("user32.dll")
	shell32  = syscall.NewLazyDLL("shell32.dll")
	kernel32 = syscall.NewLazyDLL("kernel32.dll")
	ole32    = syscall.NewLazyDLL("ole32.dll")
)

func wide(s string) *uint16 {
	p, _ := syscall.UTF16PtrFromString(strings.ReplaceAll(s, "\x00", ""))
	return p
}

func dataFolder() string    { return filepath.Join(os.Getenv("LOCALAPPDATA"), "PhotoWise Backup") }
func installedPath() string { return filepath.Join(dataFolder(), exeName) }

// defaultFolder asks Windows, since the Videos folder may have been moved to another disk or to OneDrive.
func defaultFolder() string {
	videos := [16]byte{0x1d, 0x9b, 0x98, 0x18, 0xb5, 0x99, 0x5b, 0x45, 0x84, 0x1c, 0xab, 0x7c, 0x74, 0xe4, 0xdd, 0xfc}
	var p *uint16
	r, _, _ := shell32.NewProc("SHGetKnownFolderPath").Call(uintptr(unsafe.Pointer(&videos)), 0, 0, uintptr(unsafe.Pointer(&p)))
	if r == 0 && p != nil {
		defer ole32.NewProc("CoTaskMemFree").Call(uintptr(unsafe.Pointer(p)))
		s := []uint16{}
		for q := p; *q != 0; q = (*uint16)(unsafe.Add(unsafe.Pointer(q), 2)) {
			s = append(s, *q)
		}
		return filepath.Join(syscall.UTF16ToString(s), "PhotoWise")
	}
	return filepath.Join(os.Getenv("USERPROFILE"), "Videos", "PhotoWise")
}

func runsFromInstalledPlace() bool {
	e, err := os.Executable()
	return err == nil && strings.EqualFold(filepath.Clean(e), filepath.Clean(installedPath()))
}

// run starts one of Windows' own tools without a black window.
func run(name string, args ...string) (string, error) {
	c := exec.Command(filepath.Join(os.Getenv("SystemRoot"), "System32", name), args...)
	c.SysProcAttr = &syscall.SysProcAttr{HideWindow: true, CreationFlags: 0x08000000}
	out, err := c.CombinedOutput()
	return string(out), err
}

func powershell(script string) (string, error) {
	return run(`WindowsPowerShell\v1.0\powershell.exe`, "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-STA", "-Command", "[Console]::OutputEncoding=[Text.Encoding]::UTF8;"+script)
}

func quoted(s string) string { return "'" + strings.ReplaceAll(s, "'", "''") + "'" }

func tell(title, message string) {
	user32.NewProc("MessageBoxW").Call(0, uintptr(unsafe.Pointer(wide(message))), uintptr(unsafe.Pointer(wide(title))), 0x40)
}

func ask(title, message string) bool {
	r, _, _ := user32.NewProc("MessageBoxW").Call(0, uintptr(unsafe.Pointer(wide(message))), uintptr(unsafe.Pointer(wide(title))), 0x4|0x40|0x10000)
	return r == 6
}

func install(quiet bool) error {
	if !quiet && !ask("PhotoWise Backup", "Install PhotoWise Backup on this computer?\n\nIt runs in the background, starts with Windows, and saves the large videos your iPhone sends over Wi-Fi.\n\n"+
		"PhotoWise Backup මේ computer එකට install කරන්නද?\n\nඒක Windows එක්ක background එකේ run වෙලා, iPhone එකෙන් Wi-Fi හරහා එවන ලොකු videos save කරනවා.") {
		return nil
	}
	from, err := os.Executable()
	if err != nil {
		return err
	}
	if err := os.MkdirAll(dataFolder(), 0o700); err != nil {
		return err
	}
	// An older version may be running from the same file.
	stopOthers()
	data, err := os.ReadFile(from)
	if err != nil {
		return err
	}
	for i := 0; ; i++ {
		if err = os.WriteFile(installedPath(), data, 0o755); err == nil {
			break
		}
		if i == 20 {
			return err
		}
		time.Sleep(250 * time.Millisecond)
	}
	if err := setAutostart(true); err != nil {
		return err
	}
	exe := installedPath()
	_, _ = powershell(`$s=New-Object -ComObject WScript.Shell;foreach($d in 'Programs','Desktop'){$l=$s.CreateShortcut((Join-Path ([Environment]::GetFolderPath($d)) 'PhotoWise Backup.lnk'));$l.TargetPath=` + quoted(exe) + `;$l.Save()}`)
	for _, v := range [][]string{{"DisplayName", "PhotoWise Backup"}, {"DisplayVersion", version}, {"Publisher", "Swift Labs"}, {"DisplayIcon", exe}, {"UninstallString", `"` + exe + `" --uninstall`}} {
		_, _ = run("reg.exe", "add", removeKey, "/v", v[0], "/t", "REG_SZ", "/d", v[1], "/f")
	}
	if !firewallIsOpen() {
		allowThroughFirewall()
		// Windows asks for permission, and the answer takes as long as it takes.
		for i := 0; i < 120 && !firewallIsOpen(); i++ {
			if quiet && i > 20 {
				break
			}
			time.Sleep(500 * time.Millisecond)
		}
	}
	args := []string{}
	if quiet {
		args = append(args, "--background")
	}
	return exec.Command(exe, args...).Start()
}

// uninstall takes the program off the computer. The videos stay where they are.
func uninstall() {
	_ = setAutostart(false)
	_, _ = powershell(`foreach($d in 'Programs','Desktop'){Remove-Item -ErrorAction SilentlyContinue (Join-Path ([Environment]::GetFolderPath($d)) 'PhotoWise Backup.lnk')}`)
	_, _ = run("reg.exe", "delete", removeKey, "/f")
	elevated(filepath.Join(os.Getenv("SystemRoot"), "System32", "netsh.exe"), `advfirewall firewall delete rule name="`+ruleName+`"`)
	// A program can't delete itself while it runs.
	c := exec.Command(filepath.Join(os.Getenv("SystemRoot"), "System32", "cmd.exe"))
	c.SysProcAttr = &syscall.SysProcAttr{HideWindow: true, CreationFlags: 0x08000000, CmdLine: `/c ping -n 5 127.0.0.1 >nul & del /q "` + installedPath() + `"`}
	_ = c.Start()
}

func stopOthers() {
	_, _ = run("taskkill.exe", "/IM", exeName, "/F", "/FI", fmt.Sprintf("PID ne %d", os.Getpid()))
}

func setAutostart(on bool) error {
	if !on {
		_, _ = run("reg.exe", "delete", runKey, "/v", ruleName, "/f")
		return nil
	}
	out, err := run("reg.exe", "add", runKey, "/v", ruleName, "/t", "REG_SZ", "/d", `"`+installedPath()+`" --background`, "/f")
	if err != nil {
		return errors.New(strings.TrimSpace(out))
	}
	return nil
}

func autostart() bool {
	_, err := run("reg.exe", "query", runKey, "/v", ruleName)
	return err == nil
}

func firewallIsOpen() bool {
	_, err := run("netsh.exe", "advfirewall", "firewall", "show", "rule", "name="+ruleName)
	return err == nil
}

// allowThroughFirewall lets devices on the same network reach this program, and nothing else. Windows asks the user first.
// Home networks are often set to "Public" in Windows, so the rule covers every profile but only the local network.
func allowThroughFirewall() {
	netsh := filepath.Join(os.Getenv("SystemRoot"), "System32", "netsh.exe")
	exe := installedPath()
	elevated(filepath.Join(os.Getenv("SystemRoot"), "System32", "cmd.exe"), `/c ""`+netsh+`" advfirewall firewall delete rule name=all program="`+exe+`" & "`+netsh+
		`" advfirewall firewall add rule name="`+ruleName+`" dir=in action=allow protocol=TCP profile=any remoteip=localsubnet program="`+exe+`""`)
}

func elevated(exe, args string) {
	shell32.NewProc("ShellExecuteW").Call(0, uintptr(unsafe.Pointer(wide("runas"))), uintptr(unsafe.Pointer(wide(exe))), uintptr(unsafe.Pointer(wide(args))), 0, 0)
}

func openInSystem(what string) {
	shell32.NewProc("ShellExecuteW").Call(0, uintptr(unsafe.Pointer(wide("open"))), uintptr(unsafe.Pointer(wide(what))), 0, 0, 1)
}

func pickFolder(now string) string {
	out, err := powershell(`Add-Type -AssemblyName System.Windows.Forms;$o=New-Object System.Windows.Forms.Form -Property @{TopMost=$true};$d=New-Object System.Windows.Forms.FolderBrowserDialog;$d.Description='PhotoWise Backup';$d.SelectedPath=` + quoted(now) + `;if($d.ShowDialog($o) -eq 'OK'){[Console]::Write($d.SelectedPath)}`)
	if err != nil {
		logf("folder dialog: %v %s", err, out)
		return ""
	}
	return strings.TrimSpace(out)
}

func hide(path string) {
	p, err := syscall.UTF16PtrFromString(path)
	if err != nil {
		return
	}
	if a, err := syscall.GetFileAttributes(p); err == nil && a&syscall.FILE_ATTRIBUTE_HIDDEN == 0 {
		_ = syscall.SetFileAttributes(p, a|syscall.FILE_ATTRIBUTE_HIDDEN)
	}
}

func freeSpace(path string) (int64, bool) {
	var free int64
	for ; ; path = filepath.Dir(path) {
		r, _, _ := kernel32.NewProc("GetDiskFreeSpaceExW").Call(uintptr(unsafe.Pointer(wide(path))), uintptr(unsafe.Pointer(&free)), 0, 0)
		if r != 0 {
			return free, true
		}
		if path == filepath.Dir(path) {
			return 0, false
		}
	}
}

func isDiskFull(err error) bool {
	return errors.Is(err, syscall.Errno(112)) || errors.Is(err, syscall.Errno(39))
}

// keepAwake stops Windows from going to sleep in the middle of a video.
func keepAwake(isBusy func() bool) {
	runtime.LockOSThread()
	set := kernel32.NewProc("SetThreadExecutionState")
	for was := false; ; time.Sleep(5 * time.Second) {
		if is := isBusy(); is != was {
			was = is
			if is {
				set.Call(0x80000000 | 0x1)
			} else {
				set.Call(0x80000000)
			}
		}
	}
}
