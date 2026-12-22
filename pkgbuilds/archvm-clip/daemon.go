package main

import (
	"bufio"
	"context"
	"crypto/sha256"
	"errors"
	"fmt"
	"io"
	"os"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"time"
)

// Config of one side (host or guest).
type Config struct {
	Role        string // "host" or "guest": used in messages
	Clip        Clipboard
	Dir         string // where received files go (created 0700)
	MaxFile     int64  // largest file in bytes, both directions
	Quota       int64  // most bytes of files accepted per daemon run (0 = unlimited)
	AcceptFiles bool
	Notify      func(title, body string)
	Logf        func(format string, a ...any)
	PollEvery   time.Duration
	AckTimeout  time.Duration
}

// Daemon runs the protocol on one side. Clipboard text is synchronised only while the toggle is on, in both directions.
type Daemon struct {
	c    Config
	sync atomic.Bool

	peerMax atomic.Int64 // the peer's file limit from its hello (0 = unknown)

	mu       sync.Mutex // guards conn, pending, lastSeen, received
	conn     io.Writer
	pending  map[[32]byte]chan ack
	lastSeen [32]byte
	received int64

	wmu sync.Mutex // serialises frame writes
}

type ack struct {
	ok  bool
	msg string
}

func NewDaemon(c Config) *Daemon {
	if c.PollEvery == 0 {
		c.PollEvery = 500 * time.Millisecond
	}
	if c.AckTimeout == 0 {
		c.AckTimeout = 120 * time.Second
	}
	if c.Notify == nil {
		c.Notify = func(string, string) {}
	}
	if c.Logf == nil {
		c.Logf = func(string, ...any) {}
	}
	return &Daemon{c: c, pending: map[[32]byte]chan ack{}}
}

func (d *Daemon) Sync() bool { return d.sync.Load() }

// SetSync switches text synchronisation. Switching on remembers the clipboard as it is now: text that was already there is
// not sent, only changes after the switch are.
func (d *Daemon) SetSync(on bool) {
	if on && !d.sync.Load() {
		if t, err := d.c.Clip.Get(); err == nil {
			d.mu.Lock()
			d.lastSeen = sha256.Sum256([]byte(t))
			d.mu.Unlock()
		}
	}
	d.sync.Store(on)
}

func (d *Daemon) Connected() bool {
	d.mu.Lock()
	defer d.mu.Unlock()
	return d.conn != nil
}

func (d *Daemon) write(w io.Writer, typ byte, payload []byte) error {
	b, err := EncodeFrame(typ, payload)
	if err != nil {
		return err
	}
	d.wmu.Lock()
	defer d.wmu.Unlock()
	_, err = w.Write(b)
	return err
}

// Run keeps a session alive: dial, serve until the stream ends, wait, dial again, until ctx is done.
func (d *Daemon) Run(ctx context.Context, dial func() (io.ReadWriteCloser, error)) {
	wait := time.Second
	for ctx.Err() == nil {
		conn, err := dial()
		if err != nil {
			d.c.Logf("waiting for the channel: %v", err)
		} else {
			d.c.Logf("channel open")
			err = d.Serve(ctx, conn)
			conn.Close()
			d.c.Logf("channel closed: %v", err)
		}
		select {
		case <-ctx.Done():
		case <-time.After(wait):
		}
	}
}

// Serve runs one session on conn until read fails or ctx ends.
func (d *Daemon) Serve(ctx context.Context, conn io.ReadWriter) error {
	d.mu.Lock()
	d.conn = conn
	d.mu.Unlock()
	d.peerMax.Store(0)
	defer func() {
		d.mu.Lock()
		d.conn = nil
		for k, ch := range d.pending {
			close(ch)
			delete(d.pending, k)
		}
		d.mu.Unlock()
	}()
	sctx, cancel := context.WithCancel(ctx)
	defer cancel()
	// hello and polling run beside the reader: a peer that is not reading yet must not stall our reading (and vice versa)
	go func() {
		if err := d.write(conn, TypeHello, []byte(fmt.Sprintf("archvm-clip/1 max-file=%d", d.c.MaxFile))); err != nil {
			d.c.Logf("cannot send hello: %v", err)
			cancel()
			return
		}
		d.poll(sctx, conn)
	}()
	if c, ok := conn.(io.Closer); ok {
		go func() { <-sctx.Done(); c.Close() }()
	}
	br := bufio.NewReaderSize(conn, 1<<16)
	for {
		f, err := ReadFrame(br, d.c.MaxFile)
		if errors.Is(err, ErrBadFrame) {
			d.c.Logf("rejected: %v", err)
			var bf *BadFrame
			if errors.As(err, &bf) && bf.HaveSum && bf.Type == TypeFile {
				d.reply(conn, bf.Sum, false, fmt.Sprintf("file over the size limit of the receiving side (%d bytes)", d.c.MaxFile))
			}
			continue
		}
		if err != nil {
			return err
		}
		d.handle(conn, f)
	}
}

func (d *Daemon) handle(w io.Writer, f Frame) {
	switch f.Type {
	case TypeHello:
		d.c.Logf("peer: %q", f.Payload)
		if i := strings.Index(string(f.Payload), " max-file="); i >= 0 {
			if n, err := strconv.ParseInt(string(f.Payload)[i+10:], 10, 64); err == nil && n > 0 {
				d.peerMax.Store(n)
			}
		}
	case TypeText:
		d.recvText(f)
	case TypeFile:
		d.recvFile(w, f)
	case TypeAck:
		if len(f.Payload) < 33 {
			d.c.Logf("rejected: short ack")
			return
		}
		var k [32]byte
		copy(k[:], f.Payload[1:33])
		d.mu.Lock()
		ch := d.pending[k]
		delete(d.pending, k)
		d.mu.Unlock()
		if ch != nil {
			ch <- ack{ok: f.Payload[0] == 0, msg: string(f.Payload[33:])}
		}
	}
}

func (d *Daemon) recvText(f Frame) {
	if !d.sync.Load() {
		d.c.Logf("text from the peer dropped: sync is off")
		return
	}
	s := string(f.Payload)
	if !validText(s) {
		d.c.Logf("rejected: text is not valid UTF-8 text")
		return
	}
	sum := sha256.Sum256(f.Payload)
	d.mu.Lock()
	same := sum == d.lastSeen
	d.lastSeen = sum
	d.mu.Unlock()
	if same {
		return
	}
	if err := d.c.Clip.Set(s); err != nil {
		d.c.Logf("cannot set the clipboard: %v", err)
		return
	}
	d.c.Notify("archvm-clip", fmt.Sprintf("Clipboard text received (%d bytes)", len(f.Payload)))
}

func (d *Daemon) reply(w io.Writer, sum [32]byte, ok bool, msg string) {
	p := make([]byte, 0, 33+len(msg))
	if ok {
		p = append(p, 0)
	} else {
		p = append(p, 1)
	}
	p = append(p, sum[:]...)
	if len(msg) > 900 {
		msg = msg[:900]
	}
	p = append(p, msg...)
	if err := d.write(w, TypeAck, p); err != nil {
		d.c.Logf("cannot send ack: %v", err)
	}
}

func (d *Daemon) recvFile(w io.Writer, f Frame) {
	name, data, err := ParseFilePayload(f.Payload)
	switch {
	case err != nil:
		d.c.Logf("rejected: %v", err)
		d.reply(w, f.Sum, false, err.Error())
		return
	case !d.c.AcceptFiles:
		d.c.Logf("file %q refused: file receiving is off", SanitizeName(name))
		d.reply(w, f.Sum, false, "the receiving side does not accept files")
		return
	case int64(len(data)) > d.c.MaxFile:
		d.reply(w, f.Sum, false, "file over the size limit")
		return
	}
	d.mu.Lock()
	over := d.c.Quota > 0 && d.received+int64(len(data)) > d.c.Quota
	if !over {
		d.received += int64(len(data))
	}
	d.mu.Unlock()
	if over {
		d.c.Logf("file %q refused: quota of %d bytes reached", SanitizeName(name), d.c.Quota)
		d.reply(w, f.Sum, false, "receive quota used up")
		return
	}
	stored, err := StoreFile(d.c.Dir, name, data)
	if err != nil {
		d.c.Logf("cannot store %q: %v", SanitizeName(name), err)
		d.reply(w, f.Sum, false, "cannot store the file")
		return
	}
	d.c.Notify("archvm-clip", fmt.Sprintf("File received: %s (%d bytes, sha256 %x) in %s", stored, len(data), sha256.Sum256(data), d.c.Dir))
	d.c.Logf("stored %s (%d bytes)", stored, len(data))
	d.reply(w, f.Sum, true, stored)
}

// poll sends changes of the local clipboard while sync is on.
func (d *Daemon) poll(ctx context.Context, w io.Writer) {
	t := time.NewTicker(d.c.PollEvery)
	defer t.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-t.C:
		}
		if !d.sync.Load() {
			continue
		}
		s, err := d.c.Clip.Get()
		if err != nil || s == "" {
			continue
		}
		sum := sha256.Sum256([]byte(s))
		d.mu.Lock()
		same := sum == d.lastSeen
		d.lastSeen = sum
		d.mu.Unlock()
		if same {
			continue
		}
		if !validText(s) {
			d.c.Notify("archvm-clip", "Clipboard text not sent: too large or not text")
			continue
		}
		if err := d.write(w, TypeText, []byte(s)); err != nil {
			d.c.Logf("cannot send text: %v", err)
			return
		}
		d.c.Notify("archvm-clip", fmt.Sprintf("Clipboard text sent (%d bytes)", len(s)))
	}
}

// SendFile sends a regular file and waits for the peer's answer.
func (d *Daemon) SendFile(path string) (string, error) {
	f, err := os.Open(path)
	if err != nil {
		return "", err
	}
	defer f.Close()
	fi, err := f.Stat()
	if err != nil {
		return "", err
	}
	if !fi.Mode().IsRegular() {
		return "", errors.New("not a regular file")
	}
	if fi.Size() > d.c.MaxFile {
		return "", fmt.Errorf("file is %d bytes, the limit is %d", fi.Size(), d.c.MaxFile)
	}
	if pm := d.peerMax.Load(); pm > 0 && fi.Size() > pm {
		return "", fmt.Errorf("file is %d bytes, the other side accepts at most %d", fi.Size(), pm)
	}
	data, err := io.ReadAll(io.LimitReader(f, d.c.MaxFile+1))
	if err != nil {
		return "", err
	}
	if int64(len(data)) > d.c.MaxFile {
		return "", errors.New("file grew over the limit while reading")
	}
	payload := MakeFilePayload(baseName(path), data)
	frame, _ := EncodeFrame(TypeFile, payload)
	var sum [32]byte
	copy(sum[:], frame[12:44])
	ch := make(chan ack, 1)
	d.mu.Lock()
	w := d.conn
	if w == nil {
		d.mu.Unlock()
		return "", errors.New("the channel to the peer is not open")
	}
	d.pending[sum] = ch
	d.mu.Unlock()
	d.wmu.Lock()
	_, err = w.Write(frame)
	d.wmu.Unlock()
	if err != nil {
		d.mu.Lock()
		delete(d.pending, sum)
		d.mu.Unlock()
		return "", err
	}
	select {
	case a, ok := <-ch:
		if !ok {
			return "", errors.New("channel closed before the peer answered")
		}
		if !a.ok {
			d.c.Notify("archvm-clip", fmt.Sprintf("File not delivered: %s", a.msg))
			return "", fmt.Errorf("peer refused: %s", a.msg)
		}
		d.c.Notify("archvm-clip", fmt.Sprintf("File sent: %s (%d bytes, sha256 %x)", a.msg, len(data), sha256.Sum256(data)))
		return fmt.Sprintf("%s %d %x", a.msg, len(data), sha256.Sum256(data)), nil
	case <-time.After(d.c.AckTimeout):
		d.mu.Lock()
		delete(d.pending, sum)
		d.mu.Unlock()
		return "", errors.New("no answer from the peer")
	}
}

func baseName(p string) string {
	for i := len(p) - 1; i >= 0; i-- {
		if p[i] == '/' {
			return p[i+1:]
		}
	}
	return p
}
