package main

import (
	"bytes"
	"context"
	"crypto/sha256"
	"fmt"
	"net"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"
)

type side struct {
	d    *Daemon
	clip *fileClip
	dir  string
	mu   sync.Mutex
	note []string
}

func newSide(t *testing.T, role string, max int64) *side {
	s := &side{dir: filepath.Join(t.TempDir(), "recv"), clip: &fileClip{path: filepath.Join(t.TempDir(), "clip")}}
	s.d = NewDaemon(Config{Role: role, Clip: s.clip, Dir: s.dir, MaxFile: max, Quota: 1 << 20, AcceptFiles: true,
		PollEvery: 20 * time.Millisecond, AckTimeout: 3 * time.Second, Logf: t.Logf,
		Notify: func(a, b string) { s.mu.Lock(); s.note = append(s.note, b); s.mu.Unlock() }})
	return s
}

func (s *side) notes() string { s.mu.Lock(); defer s.mu.Unlock(); return strings.Join(s.note, "|") }

func pair(t *testing.T) (*side, *side, func()) {
	h, g := newSide(t, "host", 1<<20), newSide(t, "guest", 1<<20)
	a, b := net.Pipe()
	ctx, cancel := context.WithCancel(context.Background())
	go h.d.Serve(ctx, a)
	go g.d.Serve(ctx, b)
	for i := 0; i < 200 && !(h.d.Connected() && g.d.Connected()); i++ {
		time.Sleep(10 * time.Millisecond)
	}
	return h, g, func() { cancel(); a.Close(); b.Close() }
}

func waitFor(t *testing.T, what string, f func() bool) {
	t.Helper()
	for i := 0; i < 300; i++ {
		if f() {
			return
		}
		time.Sleep(10 * time.Millisecond)
	}
	t.Fatalf("timeout: %s", what)
}

func TestTextBothWays(t *testing.T) {
	h, g, stop := pair(t)
	defer stop()
	h.d.SetSync(true)
	g.d.SetSync(true)
	h.clip.Set("from host")
	waitFor(t, "guest clipboard", func() bool { s, _ := g.clip.Get(); return s == "from host" })
	g.clip.Set("from guest ü")
	waitFor(t, "host clipboard", func() bool { s, _ := h.clip.Get(); return s == "from guest ü" })
	time.Sleep(150 * time.Millisecond) // no ping-pong: values stay
	if s, _ := g.clip.Get(); s != "from guest ü" {
		t.Fatalf("echo changed the guest clipboard: %q", s)
	}
}

func TestToggleOffNoSync(t *testing.T) {
	h, g, stop := pair(t)
	defer stop()
	g.d.SetSync(true) // guest on, host off: nothing arrives at the host, host text is not sent
	h.clip.Set("host secret")
	g.clip.Set("guest text")
	time.Sleep(300 * time.Millisecond)
	if s, _ := h.clip.Get(); s != "host secret" {
		t.Fatalf("host clipboard changed while host sync is off: %q", s)
	}
	if s, _ := g.clip.Get(); s != "guest text" {
		t.Fatalf("guest clipboard changed: %q", s)
	}
	h.d.SetSync(true) // both on now; pre-existing content is not sent, only changes
	time.Sleep(200 * time.Millisecond)
	if s, _ := g.clip.Get(); s != "guest text" {
		t.Fatalf("pre-existing host text leaked on switch-on: %q", s)
	}
	h.clip.Set("after on")
	waitFor(t, "sync after on", func() bool { s, _ := g.clip.Get(); return s == "after on" })
	g.d.SetSync(false)
	h.clip.Set("after guest off")
	time.Sleep(300 * time.Millisecond)
	if s, _ := g.clip.Get(); s != "after on" {
		t.Fatalf("guest accepted text while off: %q", s)
	}
}

func TestFileBothWaysWithHash(t *testing.T) {
	h, g, stop := pair(t)
	defer stop()
	data := bytes.Repeat([]byte("tox backup \x00\xff"), 5000)
	src := filepath.Join(t.TempDir(), "backup.tox")
	os.WriteFile(src, data, 0o600)
	r, err := h.d.SendFile(src)
	if err != nil {
		t.Fatal(err)
	}
	want := sha256.Sum256(data)
	if !strings.Contains(r, "backup.tox") || !strings.Contains(r, fmt.Sprintf("%x", want)) {
		t.Fatal(r)
	}
	got, _ := os.ReadFile(filepath.Join(g.dir, "backup.tox"))
	if sha256.Sum256(got) != want {
		t.Fatal("content differs")
	}
	if !strings.Contains(g.notes(), "File received: backup.tox") || !strings.Contains(h.notes(), "File sent") {
		t.Fatalf("notifications: %q / %q", g.notes(), h.notes())
	}
	// and back, same name twice: never overwritten
	for i := 0; i < 2; i++ {
		if _, err := g.d.SendFile(src); err != nil {
			t.Fatal(err)
		}
	}
	for _, n := range []string{"backup.tox", "backup-1.tox"} {
		if _, err := os.Stat(filepath.Join(h.dir, n)); err != nil {
			t.Fatal(err)
		}
	}
}

func TestFileRefusals(t *testing.T) {
	h, g, stop := pair(t)
	defer stop()
	big := filepath.Join(t.TempDir(), "big")
	os.WriteFile(big, make([]byte, 1<<20+1), 0o600)
	if _, err := h.d.SendFile(big); err == nil || !strings.Contains(err.Error(), "limit") {
		t.Fatalf("oversize file sent: %v", err)
	}
	if _, err := h.d.SendFile(t.TempDir()); err == nil {
		t.Fatal("directory sent")
	}
	g.d.c.AcceptFiles = false
	small := filepath.Join(t.TempDir(), "s")
	os.WriteFile(small, []byte("x"), 0o600)
	if _, err := h.d.SendFile(small); err == nil || !strings.Contains(err.Error(), "refused") {
		t.Fatalf("no-files not honoured: %v", err)
	}
	if _, err := os.Stat(filepath.Join(g.dir, "s")); err == nil {
		t.Fatal("file stored although refused")
	}
	g.d.c.AcceptFiles = true
	g.d.c.Quota = 10
	if _, err := h.d.SendFile(small); err != nil {
		t.Fatal(err)
	}
	os.WriteFile(small, bytes.Repeat([]byte("y"), 20), 0o600)
	if _, err := h.d.SendFile(small); err == nil || !strings.Contains(err.Error(), "quota") {
		t.Fatalf("quota not enforced: %v", err)
	}
}

func TestHostileGuestFrames(t *testing.T) {
	// a hostile peer writes garbage, bad frames and a traversal name; the daemon survives and stores only inside Dir
	h := newSide(t, "host", 1<<20)
	h.d.SetSync(true)
	a, b := net.Pipe()
	go h.d.Serve(context.Background(), a)
	go func() { // drain what the daemon writes (hello, acks)
		buf := make([]byte, 4096)
		for {
			if _, err := b.Read(buf); err != nil {
				return
			}
		}
	}()
	evil, _ := EncodeFrame(TypeFile, append([]byte{0, 13}, append([]byte("../../evil.sh"), []byte("payload")...)...))
	badhash, _ := EncodeFrame(TypeText, []byte("tampered"))
	badhash[len(badhash)-1] ^= 1
	unk, _ := EncodeFrame(TypeText, []byte("x"))
	unk[5] = 200
	nul, _ := EncodeFrame(TypeText, []byte("a\x00b"))
	good, _ := EncodeFrame(TypeText, []byte("good"))
	for _, f := range [][]byte{[]byte("\x00\x01\x02 noise"), badhash, unk, nul, evil, good} {
		b.Write(f)
	}
	waitFor(t, "good text after attacks", func() bool { s, _ := h.clip.Get(); return s == "good" })
	if _, err := os.Stat(filepath.Join(h.dir, "evil.sh")); err != nil {
		ents, _ := os.ReadDir(h.dir)
		t.Fatalf("traversal name not neutralised inside dir: %v %v", err, ents)
	}
	if _, err := os.Stat(filepath.Join(h.dir, "..", "..", "evil.sh")); err == nil {
		t.Fatal("file escaped the directory")
	}
	if s, _ := h.clip.Get(); s == "tampered" || strings.Contains(s, "\x00") {
		t.Fatal("bad frame reached the clipboard")
	}
}

func TestControl(t *testing.T) {
	h, _, stop := pair(t)
	defer stop()
	if r := h.d.control("status"); r != "OK sync=off connected=yes" {
		t.Fatal(r)
	}
	if r := h.d.control("toggle"); r != "OK sync=on connected=yes" {
		t.Fatal(r)
	}
	if r := h.d.control("off"); !strings.Contains(r, "sync=off") {
		t.Fatal(r)
	}
	for _, bad := range []string{"send relative/path", "rm -rf /", "send", ""} {
		if r := h.d.control(bad); !strings.HasPrefix(r, "ERR") {
			t.Fatalf("%q -> %q", bad, r)
		}
	}
}

func TestNoChannel(t *testing.T) {
	s := newSide(t, "guest", 1<<20)
	f := filepath.Join(t.TempDir(), "f")
	os.WriteFile(f, []byte("x"), 0o600)
	if _, err := s.d.SendFile(f); err == nil || !strings.Contains(err.Error(), "not open") {
		t.Fatal(err)
	}
}

func TestPeerLimitKnownFromHello(t *testing.T) {
	h, g, stop := pair(t)
	defer stop()
	h.d.c.MaxFile = 1 << 30 // the host would send anything, the guest side says 1 MiB in its hello
	waitFor(t, "hello", func() bool { return h.d.peerMax.Load() == 1<<20 })
	f := filepath.Join(t.TempDir(), "f")
	os.WriteFile(f, make([]byte, 2<<20), 0o600)
	if _, err := h.d.SendFile(f); err == nil || !strings.Contains(err.Error(), "accepts at most") {
		t.Fatalf("sent over the peer limit: %v", err)
	}
	// without that knowledge the receiver still answers (no hang for the AckTimeout)
	h.d.peerMax.Store(0)
	_ = g
	start := time.Now()
	if _, err := h.d.SendFile(f); err == nil || !strings.Contains(err.Error(), "size limit") || time.Since(start) > 2*time.Second {
		t.Fatalf("oversize frame not answered: %v after %v", err, time.Since(start))
	}
}
