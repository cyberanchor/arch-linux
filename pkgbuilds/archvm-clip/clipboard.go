package main

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"strings"
	"sync"
	"time"
	"unicode/utf8"
)

// Clipboard is the text clipboard of one side. Programs are started with an argument vector, never through a shell.
type Clipboard interface {
	Get() (string, error) // "" when empty or not text
	Set(string) error
	Name() string
}

// validText reports whether s may travel as clipboard text: UTF-8 without NUL, within MaxText.
func validText(s string) bool {
	return len(s) <= MaxText && utf8.ValidString(s) && !strings.ContainsRune(s, 0)
}

// cmdClip drives xclip, xsel or wl-clipboard.
type cmdClip struct {
	name     string
	get, set []string
}

func (c *cmdClip) Name() string { return c.name }

func (c *cmdClip) Get() (string, error) {
	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
	defer cancel()
	var out bytes.Buffer
	cmd := exec.CommandContext(ctx, c.get[0], c.get[1:]...)
	cmd.Stdout = &limitWriter{w: &out, n: MaxText + 1}
	cmd.Stdin = nil
	if err := cmd.Run(); err != nil {
		if ee := (*exec.ExitError)(nil); errors.As(err, &ee) {
			return "", nil // empty clipboard or no text target: xclip/xsel/wl-paste exit 1
		}
		return "", err
	}
	return out.String(), nil
}

func (c *cmdClip) Set(s string) error {
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	cmd := exec.CommandContext(ctx, c.set[0], c.set[1:]...)
	cmd.Stdin = strings.NewReader(s)
	// stdout/stderr stay nil (/dev/null): xclip, xsel and wl-copy fork into the background to own the selection and must not
	// keep a pipe of ours open.
	return cmd.Run()
}

// limitWriter errors out instead of buffering without bound.
type limitWriter struct {
	w *bytes.Buffer
	n int
}

func (l *limitWriter) Write(p []byte) (int, error) {
	if len(p) > l.n {
		return 0, errors.New("clipboard output too large")
	}
	l.n -= len(p)
	return l.w.Write(p)
}

// fileClip keeps the clipboard in a file (headless tests, scripts): Get reads it, Set replaces it.
type fileClip struct {
	path string
	mu   sync.Mutex
}

func (f *fileClip) Name() string { return "file:" + f.path }
func (f *fileClip) Get() (string, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	b, err := os.ReadFile(f.path)
	if os.IsNotExist(err) {
		return "", nil
	}
	if len(b) > MaxText {
		return "", errors.New("clipboard file too large")
	}
	return string(b), err
}
func (f *fileClip) Set(s string) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	tmp := f.path + ".tmp"
	if err := os.WriteFile(tmp, []byte(s), 0o600); err != nil {
		return err
	}
	return os.Rename(tmp, f.path)
}

// noClip has no clipboard: files only.
type noClip struct{}

func (noClip) Name() string         { return "none" }
func (noClip) Get() (string, error) { return "", nil }
func (noClip) Set(string) error     { return nil }

// OpenClipboard picks a backend: auto (Wayland: wl-clipboard, X11: xclip, then xsel), xclip, xsel, wl, file:PATH, none.
func OpenClipboard(spec string) (Clipboard, error) {
	switch {
	case spec == "none":
		return noClip{}, nil
	case strings.HasPrefix(spec, "file:"):
		return &fileClip{path: spec[5:]}, nil
	case spec == "xclip":
		return xclipBackend()
	case spec == "xsel":
		return xselBackend()
	case spec == "wl":
		return wlBackend()
	case spec == "" || spec == "auto":
		if os.Getenv("WAYLAND_DISPLAY") != "" {
			if c, err := wlBackend(); err == nil {
				return c, nil
			}
		}
		if os.Getenv("DISPLAY") != "" {
			if c, err := xclipBackend(); err == nil {
				return c, nil
			}
			if c, err := xselBackend(); err == nil {
				return c, nil
			}
		}
		return nil, errors.New("no clipboard: need DISPLAY with xclip or xsel, or WAYLAND_DISPLAY with wl-clipboard (or --clip file:PATH, --clip none)")
	}
	return nil, fmt.Errorf("unknown clipboard backend %q", spec)
}

func look(p string) (string, error) { return exec.LookPath(p) }

func xclipBackend() (Clipboard, error) {
	p, err := look("xclip")
	if err != nil {
		return nil, err
	}
	return &cmdClip{name: "xclip", get: []string{p, "-selection", "clipboard", "-o", "-t", "UTF8_STRING"},
		set: []string{p, "-selection", "clipboard", "-i", "-t", "UTF8_STRING"}}, nil
}

func xselBackend() (Clipboard, error) {
	p, err := look("xsel")
	if err != nil {
		return nil, err
	}
	return &cmdClip{name: "xsel", get: []string{p, "--clipboard", "--output"}, set: []string{p, "--clipboard", "--input"}}, nil
}

func wlBackend() (Clipboard, error) {
	pp, err := look("wl-paste")
	if err != nil {
		return nil, err
	}
	cp, err := look("wl-copy")
	if err != nil {
		return nil, err
	}
	return &cmdClip{name: "wl-clipboard", get: []string{pp, "--no-newline", "--type", "text/plain"}, set: []string{cp, "--type", "text/plain;charset=utf-8"}}, nil
}
