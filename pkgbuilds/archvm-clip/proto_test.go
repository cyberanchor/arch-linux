package main

import (
	"bufio"
	"bytes"
	"encoding/binary"
	"errors"
	"io"
	"testing"
)

const testMax = 1 << 20

func rd(b []byte) *bufio.Reader { return bufio.NewReader(bytes.NewReader(b)) }

func mustEnc(t *testing.T, typ byte, p []byte) []byte {
	t.Helper()
	b, err := EncodeFrame(typ, p)
	if err != nil {
		t.Fatal(err)
	}
	return b
}

func TestRoundTrip(t *testing.T) {
	for _, p := range [][]byte{{}, []byte("hello"), bytes.Repeat([]byte{0xff}, 70000)} {
		f, err := ReadFrame(rd(mustEnc(t, TypeText, p)), testMax)
		if err != nil || f.Type != TypeText || !bytes.Equal(f.Payload, p) {
			t.Fatalf("round trip %d bytes: %v", len(p), err)
		}
	}
}

func TestBadHash(t *testing.T) {
	b := mustEnc(t, TypeText, []byte("secret"))
	b[len(b)-1] ^= 1
	if _, err := ReadFrame(rd(b), testMax); !errors.Is(err, ErrBadFrame) {
		t.Fatalf("want ErrBadFrame, got %v", err)
	}
	b = mustEnc(t, TypeText, []byte("secret"))
	b[12] ^= 1 // hash itself
	if _, err := ReadFrame(rd(b), testMax); !errors.Is(err, ErrBadFrame) {
		t.Fatalf("want ErrBadFrame, got %v", err)
	}
	// the type is part of the hash: text relabelled as a file is rejected
	b = mustEnc(t, TypeText, []byte("\x00\x01aX"))
	b[5] = TypeFile
	if _, err := ReadFrame(rd(b), testMax); !errors.Is(err, ErrBadFrame) {
		t.Fatalf("relabelled type accepted: %v", err)
	}
}

func TestOversizeNotAllocated(t *testing.T) {
	// header claims 4 GiB of text; no payload follows. Must be rejected from the header alone.
	b := mustEnc(t, TypeText, nil)
	binary.BigEndian.PutUint32(b[8:], 0xffffffff)
	if _, err := ReadFrame(rd(b), testMax); !errors.Is(err, ErrBadFrame) {
		t.Fatalf("oversize text: %v", err)
	}
	b = mustEnc(t, TypeText, nil)
	binary.BigEndian.PutUint32(b[8:], MaxText+1)
	if _, err := ReadFrame(rd(b), testMax); !errors.Is(err, ErrBadFrame) {
		t.Fatalf("text over MaxText: %v", err)
	}
	b = mustEnc(t, TypeFile, nil)
	binary.BigEndian.PutUint32(b[8:], uint32(testMax+2+255+1))
	if _, err := ReadFrame(rd(b), testMax); !errors.Is(err, ErrBadFrame) {
		t.Fatalf("file over the cap: %v", err)
	}
}

func TestUnknownTypeVersionFlags(t *testing.T) {
	for name, mod := range map[string]func([]byte){
		"type 0":    func(b []byte) { b[5] = 0 },
		"type 9":    func(b []byte) { b[5] = 9 },
		"version 2": func(b []byte) { b[4] = 2 },
		"flags":     func(b []byte) { b[7] = 1 },
	} {
		b := mustEnc(t, TypeText, []byte("x"))
		mod(b)
		if _, err := ReadFrame(rd(b), testMax); !errors.Is(err, ErrBadFrame) {
			t.Errorf("%s accepted: %v", name, err)
		}
	}
}

func TestTruncated(t *testing.T) {
	b := mustEnc(t, TypeText, []byte("0123456789"))
	for _, n := range []int{1, 10, headerLen - 1, headerLen, headerLen + 5, len(b) - 1} {
		_, err := ReadFrame(rd(b[:n]), testMax)
		if err == nil || errors.Is(err, ErrBadFrame) && n >= headerLen {
			t.Errorf("truncated at %d: %v", n, err)
		}
	}
	if _, err := ReadFrame(rd(nil), testMax); err != io.EOF {
		t.Errorf("empty stream: %v", err)
	}
	if _, err := ReadFrame(rd(b[:headerLen+3]), testMax); err != io.ErrUnexpectedEOF {
		t.Errorf("truncated payload: %v", err)
	}
}

func TestResync(t *testing.T) {
	good := mustEnc(t, TypeText, []byte("after the noise"))
	bad := mustEnc(t, TypeText, []byte("x"))
	bad[5] = 77
	stream := append([]byte("garbage garbage garbage garbage garbage garbage AVC"), bad...)
	stream = append(stream, good...)
	br := rd(stream)
	var got []string
	for {
		f, err := ReadFrame(br, testMax)
		if errors.Is(err, ErrBadFrame) {
			continue
		}
		if err != nil {
			break
		}
		got = append(got, string(f.Payload))
	}
	if len(got) != 1 || got[0] != "after the noise" {
		t.Fatalf("resync: %q", got)
	}
}

func TestBadHashThenGood(t *testing.T) {
	bad := mustEnc(t, TypeText, []byte("one"))
	bad[len(bad)-1] ^= 0xff
	stream := append(bad, mustEnc(t, TypeText, []byte("two"))...)
	br := rd(stream)
	if _, err := ReadFrame(br, testMax); !errors.Is(err, ErrBadFrame) {
		t.Fatal(err)
	}
	f, err := ReadFrame(br, testMax)
	if err != nil || string(f.Payload) != "two" {
		t.Fatalf("after bad hash: %v %q", err, f.Payload)
	}
}

// fuzz-ish: random garbage and bit flips never panic and never yield a frame that does not verify
func TestMutations(t *testing.T) {
	base := mustEnc(t, TypeFile, MakeFilePayload("a.txt", []byte("data data data")))
	for i := 0; i < len(base)*8; i++ {
		b := append([]byte(nil), base...)
		b[i/8] ^= 1 << (i % 8)
		br := rd(b)
		for {
			f, err := ReadFrame(br, testMax)
			if err != nil && !errors.Is(err, ErrBadFrame) {
				break
			}
			if err == nil && frameSum(f.Type, f.Payload) != f.Sum {
				t.Fatalf("bit %d: unverified frame", i)
			}
		}
	}
}

func FuzzReadFrame(f *testing.F) {
	f.Add(mustEncF([]byte("hi")))
	f.Add([]byte("AVCP\x01\x02\x00\x00\xff\xff\xff\xff"))
	f.Fuzz(func(t *testing.T, b []byte) {
		br := rd(b)
		for i := 0; i < 1000; i++ {
			fr, err := ReadFrame(br, testMax)
			if err != nil && !errors.Is(err, ErrBadFrame) {
				return
			}
			if err == nil && frameSum(fr.Type, fr.Payload) != fr.Sum {
				t.Fatal("unverified frame")
			}
		}
	})
}

func mustEncF(p []byte) []byte { b, _ := EncodeFrame(TypeText, p); return b }
