// Wire protocol of archvm-clip (docs/archvm/PLAN.md A6). One byte stream (virtio-serial port on the guest side, a unix
// socket of QEMU on the host side) carries frames:
//
//	magic "AVCP" | version u8 (1) | type u8 | flags u16 (must be 0) | length u32 BE | sha256 [32] | payload [length]
//
// sha256 covers the type byte followed by the payload. Nothing in a frame is interpreted before the length is checked
// against the limit of its type and the hash is verified; unknown types, versions, flags, oversize lengths and wrong hashes
// are rejected, and the reader resynchronises on the next magic. The payload is never executed or used as a path.
package main

import (
	"bufio"
	"bytes"
	"crypto/sha256"
	"encoding/binary"
	"errors"
	"fmt"
	"io"
)

const (
	protoVersion = 1
	headerLen    = 4 + 1 + 1 + 2 + 4 + 32

	TypeHello = 1 // payload: ASCII "archvm-clip/1"
	TypeText  = 2 // payload: UTF-8 clipboard text
	TypeFile  = 3 // payload: u16 name length | name | data
	TypeAck   = 4 // payload: status u8 (0 ok) | sha256 of the acknowledged frame (32) | message (UTF-8)

	maxHello = 64
	maxAck   = 1024
	// MaxText is the largest clipboard text that is synchronised.
	MaxText = 1 << 20
)

var magic = []byte("AVCP")

// ErrBadFrame marks a frame that was rejected; the stream is still usable (the reader has resynchronised).
var ErrBadFrame = errors.New("bad frame")

// BadFrame is the concrete error of a rejected frame (errors.Is(err, ErrBadFrame) is true). Type and Sum come from a header that
// was well-formed except for its length, so the receiver can tell the sender that the frame was refused.
type BadFrame struct {
	Reason  string
	Type    byte
	Sum     [32]byte
	HaveSum bool
}

func (b *BadFrame) Error() string   { return "bad frame: " + b.Reason }
func (b *BadFrame) Is(t error) bool { return t == ErrBadFrame }

type Frame struct {
	Type    byte
	Payload []byte
	Sum     [32]byte
}

func frameSum(typ byte, payload []byte) [32]byte {
	h := sha256.New()
	h.Write([]byte{typ})
	h.Write(payload)
	var s [32]byte
	copy(s[:], h.Sum(nil))
	return s
}

// limitFor returns the largest payload accepted for a type, or -1 for an unknown type.
func limitFor(typ byte, maxFile int64) int64 {
	switch typ {
	case TypeHello:
		return maxHello
	case TypeText:
		return MaxText
	case TypeFile:
		return maxFile + 2 + 255
	case TypeAck:
		return maxAck
	}
	return -1
}

// EncodeFrame builds one frame. It refuses payloads that do not fit the u32 length.
func EncodeFrame(typ byte, payload []byte) ([]byte, error) {
	if int64(len(payload)) > 0xffffffff {
		return nil, errors.New("payload too large")
	}
	b := make([]byte, headerLen, headerLen+len(payload))
	copy(b, magic)
	b[4] = protoVersion
	b[5] = typ
	binary.BigEndian.PutUint32(b[8:], uint32(len(payload)))
	s := frameSum(typ, payload)
	copy(b[12:], s[:])
	return append(b, payload...), nil
}

// ReadFrame reads the next valid frame. A rejected frame returns an error wrapping ErrBadFrame (the reader is then positioned at
// the next magic or after the bad payload); any other error (EOF, I/O) ends the stream. maxFile limits TypeFile payloads.
func ReadFrame(br *bufio.Reader, maxFile int64) (Frame, error) {
	for {
		hdr, err := br.Peek(headerLen)
		if err != nil {
			if err == io.EOF && len(hdr) > 0 {
				err = io.ErrUnexpectedEOF
			}
			if err == io.EOF {
				return Frame{}, io.EOF
			}
			// fewer bytes than a header: if they do not even start like one, drop them quietly at EOF
			return Frame{}, err
		}
		if !bytes.Equal(hdr[:4], magic) {
			skipToMagic(br)
			return Frame{}, fmt.Errorf("%w: no magic", ErrBadFrame)
		}
		typ := hdr[5]
		flags := binary.BigEndian.Uint16(hdr[6:8])
		n := binary.BigEndian.Uint32(hdr[8:12])
		var want [32]byte
		copy(want[:], hdr[12:44])
		lim := limitFor(typ, maxFile)
		var bad string
		switch {
		case hdr[4] != protoVersion:
			bad = fmt.Sprintf("version %d", hdr[4])
		case flags != 0:
			bad = "flags set"
		case lim < 0:
			bad = fmt.Sprintf("unknown type %d", typ)
		case int64(n) > lim:
			bad = fmt.Sprintf("type %d length %d over the limit %d", typ, n, lim)
		}
		if bad != "" {
			bf := &BadFrame{Reason: bad}
			if hdr[4] == protoVersion && flags == 0 && lim >= 0 {
				bf.Type, bf.Sum, bf.HaveSum = typ, want, true // only the length was too big
			}
			br.Discard(1) // the next call skips to the next magic; returning first lets the caller answer without waiting for more data
			return Frame{}, bf
		}
		br.Discard(headerLen)
		payload := make([]byte, n)
		if _, err := io.ReadFull(br, payload); err != nil {
			if err == io.EOF {
				err = io.ErrUnexpectedEOF
			}
			return Frame{}, err
		}
		if frameSum(typ, payload) != want {
			return Frame{}, fmt.Errorf("%w: sha256 mismatch (type %d, %d bytes)", ErrBadFrame, typ, n)
		}
		return Frame{Type: typ, Payload: payload, Sum: want}, nil
	}
}

// skipToMagic discards buffered and incoming bytes until the reader is positioned at the next magic (or the stream ends).
func skipToMagic(br *bufio.Reader) {
	for {
		b, err := br.Peek(len(magic))
		if err != nil {
			// not enough bytes for a magic: drop what is there but keep a possible partial magic prefix
			if len(b) > 0 {
				br.Discard(len(b))
			}
			return
		}
		if bytes.Equal(b, magic) {
			return
		}
		br.Discard(1)
	}
}
