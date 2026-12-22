// archvm-clip: clipboard text and files between an archvm guest and its QEMU host over one virtio-serial port
// (docs/archvm/PLAN.md A6). Host and guest run the same binary.
//
//	archvm-clip guest [options]            guest daemon (desktop session, XDG autostart)
//	archvm-clip host --socket PATH [opts]  host daemon: connects to the unix socket of QEMU's chardev for the port
//	archvm-clip on|off|toggle|status|genmon [--ctl PATH]     control a running daemon
//	archvm-clip send FILE... [--ctl PATH]                    send files to the other side
package main

import (
	"bufio"
	"context"
	"errors"
	"flag"
	"fmt"
	"io"
	"net"
	"os"
	"os/exec"
	"os/signal"
	"path/filepath"
	"strings"
	"syscall"
	"time"
)

const portName = "org.archvm.clip.0"

// findPort returns the device node of the virtio-serial port named portName: /sys/class/virtio-ports/vportNpM/name, then
// /dev/vportNpM (no symlink in between, the SELinux label of the node is what the policy knows).
func findPort() (string, error) {
	ents, _ := filepath.Glob("/sys/class/virtio-ports/*/name")
	for _, e := range ents {
		if b, err := os.ReadFile(e); err == nil && strings.TrimSpace(string(b)) == portName {
			return "/dev/" + filepath.Base(filepath.Dir(e)), nil
		}
	}
	return "", errors.New("no virtio-serial port " + portName + " (start QEMU with -device virtserialport,name=" + portName + ")")
}

func main() {
	if len(os.Args) < 2 {
		usage()
	}
	cmd, args := os.Args[1], os.Args[2:]
	switch cmd {
	case "guest", "host":
		os.Exit(runDaemon(cmd, args))
	case "on", "off", "toggle", "status", "genmon", "send":
		os.Exit(runClient(cmd, args))
	case "version", "-V", "--version":
		fmt.Println("archvm-clip 1.0 (protocol 1)")
	default:
		usage()
	}
}

func usage() {
	fmt.Fprintln(os.Stderr, `usage: archvm-clip guest [--dev PATH] [--ctl PATH] [--dir DIR] [--max-file MiB] [--quota MiB] [--clip BACKEND] [--no-files]
       archvm-clip host --socket PATH [--ctl PATH] [--dir DIR] [--max-file MiB] [--quota MiB] [--clip BACKEND] [--sync] [--notify] [--no-files]
       archvm-clip on|off|toggle|status|genmon [--ctl PATH]
       archvm-clip send [--ctl PATH] FILE...
  BACKEND: auto (default), xclip, xsel, wl, file:PATH, none     text sync is off until switched on (on, toggle, --sync)`)
	os.Exit(2)
}

func runtimeDir() string {
	if d := os.Getenv("XDG_RUNTIME_DIR"); d != "" {
		return d
	}
	return os.TempDir()
}

func defaultCtl(role string) string {
	if p := os.Getenv("ARCHVM_CLIP_CTL"); p != "" {
		return p
	}
	return filepath.Join(runtimeDir(), "archvm-clip-"+role+".sock")
}

func runDaemon(role string, args []string) int {
	fs := flag.NewFlagSet(role, flag.ExitOnError)
	dev := fs.String("dev", "", "guest: port device (default: found by name "+portName+")")
	sock := fs.String("socket", "", "host: unix socket of the QEMU chardev (-chardev socket,...,server=on,wait=off)")
	ctl := fs.String("ctl", "", "control socket (default: host <socket>.ctl, guest $XDG_RUNTIME_DIR/archvm-clip-guest.sock)")
	home, _ := os.UserHomeDir()
	defDir := filepath.Join(home, "Downloads", "from-host")
	if role == "host" {
		defDir = filepath.Join(home, "archvm-from-guest")
	}
	dir := fs.String("dir", defDir, "directory for received files")
	maxMiB := fs.Int64("max-file", 64, "largest file in MiB, both directions")
	quotaMiB := fs.Int64("quota", 512, "most MiB of files received per run (0 = unlimited)")
	clip := fs.String("clip", "auto", "clipboard backend: auto, xclip, xsel, wl, file:PATH, none")
	syncOn := fs.Bool("sync", false, "start with text sync on")
	notify := fs.Bool("notify", role == "guest", "show desktop notifications (notify-send)")
	noFiles := fs.Bool("no-files", false, "refuse files from the peer")
	fs.Parse(args)
	if fs.NArg() != 0 || *maxMiB < 1 || *maxMiB > 1000 {
		usage()
	}
	if role == "host" && *sock == "" {
		fmt.Fprintln(os.Stderr, "host: --socket is required")
		return 2
	}
	if *ctl == "" {
		if role == "host" {
			*ctl = *sock + ".ctl"
		} else {
			*ctl = defaultCtl("guest")
		}
	}
	cb, err := OpenClipboard(*clip)
	if err != nil {
		fmt.Fprintln(os.Stderr, "archvm-clip:", err)
		return 1
	}
	logf := func(f string, a ...any) { fmt.Fprintf(os.Stderr, "archvm-clip %s: %s\n", role, fmt.Sprintf(f, a...)) }
	d := NewDaemon(Config{
		Role: role, Clip: cb, Dir: *dir, MaxFile: *maxMiB << 20, Quota: *quotaMiB << 20, AcceptFiles: !*noFiles, Logf: logf,
		Notify: func(t, b string) {
			if role == "host" {
				fmt.Printf("%s: %s\n", t, b)
			}
			if *notify {
				if p, err := exec.LookPath("notify-send"); err == nil {
					exec.Command(p, "-a", "archvm-clip", "-t", "5000", t, b).Run()
				}
			}
		},
	})
	if *syncOn {
		d.SetSync(true)
	}
	logf("clipboard backend %s, files to %s (max %d MiB), sync %v, control %s", cb.Name(), *dir, *maxMiB, d.Sync(), *ctl)
	ctx, cancel := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer cancel()
	ln, err := listenCtl(*ctl)
	if err != nil {
		fmt.Fprintln(os.Stderr, "archvm-clip:", err)
		return 1
	}
	defer os.Remove(*ctl)
	go serveCtl(ctx, ln, d)
	var dial func() (io.ReadWriteCloser, error)
	if role == "host" {
		dial = func() (io.ReadWriteCloser, error) { return net.DialTimeout("unix", *sock, 3*time.Second) }
	} else {
		dial = func() (io.ReadWriteCloser, error) {
			p := *dev
			if p == "" {
				var err error
				if p, err = findPort(); err != nil {
					return nil, err
				}
			}
			return os.OpenFile(p, os.O_RDWR, 0)
		}
	}
	d.Run(ctx, dial)
	ln.Close()
	return 0
}

func listenCtl(path string) (net.Listener, error) {
	if err := os.MkdirAll(filepath.Dir(path), 0o700); err != nil {
		return nil, err
	}
	if fi, err := os.Lstat(path); err == nil {
		if fi.Mode()&os.ModeSocket == 0 {
			return nil, fmt.Errorf("%s exists and is not a socket", path)
		}
		if c, err := net.DialTimeout("unix", path, time.Second); err == nil {
			c.Close()
			return nil, fmt.Errorf("another archvm-clip daemon already listens on %s", path)
		}
		os.Remove(path)
	}
	old := syscall.Umask(0o077)
	ln, err := net.Listen("unix", path)
	syscall.Umask(old)
	return ln, err
}

func serveCtl(ctx context.Context, ln net.Listener, d *Daemon) {
	go func() { <-ctx.Done(); ln.Close() }()
	for {
		c, err := ln.Accept()
		if err != nil {
			return
		}
		go func() {
			defer c.Close()
			c.SetReadDeadline(time.Now().Add(10 * time.Second))
			line, err := bufio.NewReaderSize(c, 4096+1).ReadString('\n')
			if err != nil {
				return
			}
			c.SetReadDeadline(time.Time{})
			fmt.Fprintln(c, d.control(strings.TrimRight(line, "\r\n")))
		}()
	}
}

// control executes one command line of the control socket and returns the one-line reply.
func (d *Daemon) control(line string) string {
	cmd, arg, _ := strings.Cut(line, " ")
	state := func() string {
		s := "off"
		if d.Sync() {
			s = "on"
		}
		c := "no"
		if d.Connected() {
			c = "yes"
		}
		return "sync=" + s + " connected=" + c
	}
	switch cmd {
	case "on", "off", "toggle":
		d.SetSync(cmd == "on" || (cmd == "toggle" && !d.Sync()))
		d.c.Notify("archvm-clip", "Clipboard sync "+map[bool]string{true: "ON", false: "OFF"}[d.Sync()])
		return "OK " + state()
	case "status":
		return "OK " + state()
	case "send":
		if !filepath.IsAbs(arg) {
			return "ERR path must be absolute"
		}
		r, err := d.SendFile(arg)
		if err != nil {
			return "ERR " + strings.ReplaceAll(err.Error(), "\n", " ")
		}
		return "OK " + r
	}
	return "ERR unknown command"
}

func runClient(cmd string, args []string) int {
	fs := flag.NewFlagSet(cmd, flag.ExitOnError)
	ctl := fs.String("ctl", defaultCtl("guest"), "control socket of the daemon (host: SOCKET.ctl)")
	fs.Parse(args)
	ask := func(line string) (string, error) {
		c, err := net.DialTimeout("unix", *ctl, 3*time.Second)
		if err != nil {
			return "", err
		}
		defer c.Close()
		c.SetDeadline(time.Now().Add(10 * time.Minute))
		fmt.Fprintln(c, line)
		r, err := bufio.NewReader(c).ReadString('\n')
		if err != nil && r == "" {
			return "", errors.New("no answer")
		}
		return strings.TrimRight(r, "\n"), nil
	}
	switch cmd {
	case "genmon":
		r, err := ask("status")
		txt, tip := "Clip: n/a", "archvm-clip daemon not running"
		if err == nil && strings.HasPrefix(r, "OK ") {
			tip = r[3:]
			txt = "Clip: off"
			if strings.Contains(r, "sync=on") {
				txt = "Clip: ON"
			}
			if strings.Contains(r, "connected=no") {
				txt += " (no host)"
			}
		}
		self, _ := os.Executable()
		fmt.Printf("<txt>%s</txt>\n<txtclick>%s toggle --ctl %s</txtclick>\n<tool>%s</tool>\n", txt, self, *ctl, tip)
		return 0
	case "send":
		if fs.NArg() == 0 {
			usage()
		}
		rc := 0
		for _, f := range fs.Args() {
			abs, err := filepath.Abs(f)
			if err == nil {
				var r string
				if r, err = ask("send " + abs); err == nil && !strings.HasPrefix(r, "OK ") {
					err = errors.New(strings.TrimPrefix(r, "ERR "))
				} else if err == nil {
					fmt.Printf("sent %s: %s\n", f, r[3:])
				}
			}
			if err != nil {
				fmt.Fprintf(os.Stderr, "archvm-clip: %s: %v\n", f, err)
				rc = 1
			}
		}
		return rc
	}
	r, err := ask(cmd)
	if err != nil {
		fmt.Fprintln(os.Stderr, "archvm-clip:", err)
		return 1
	}
	fmt.Println(r)
	if !strings.HasPrefix(r, "OK ") {
		return 1
	}
	return 0
}
