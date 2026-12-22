package main

import (
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"unicode"
	"unicode/utf8"
)

// SanitizeName turns a file name received from the peer into a safe plain file name: no directory part (either separator),
// no control, format (bidi override) or invalid characters, no leading dot, at most 200 bytes, never empty.
func SanitizeName(s string) string {
	if i := strings.LastIndexAny(s, "/\\"); i >= 0 {
		s = s[i+1:]
	}
	var b strings.Builder
	for _, r := range s {
		switch {
		case r == utf8.RuneError, r == 0, unicode.IsControl(r), unicode.Is(unicode.Cf, r), unicode.Is(unicode.Zl, r), unicode.Is(unicode.Zp, r):
			b.WriteByte('_')
		default:
			b.WriteRune(r)
		}
	}
	s = strings.TrimRight(b.String(), " .")
	s = strings.TrimLeft(s, ". ")
	if len(s) > 200 {
		ext := filepath.Ext(s)
		if len(ext) > 20 {
			ext = ""
		}
		stem := s[:200-len(ext)]
		for !utf8.ValidString(stem) {
			stem = stem[:len(stem)-1]
		}
		s = stem + ext
	}
	if s == "" {
		s = "file"
	}
	return s
}

// ParseFilePayload splits a TypeFile payload.
func ParseFilePayload(p []byte) (name string, data []byte, err error) {
	if len(p) < 2 {
		return "", nil, errors.New("file frame too short")
	}
	n := int(p[0])<<8 | int(p[1])
	if n == 0 || n > 255 || 2+n > len(p) {
		return "", nil, errors.New("bad file name length")
	}
	return string(p[2 : 2+n]), p[2+n:], nil
}

// MakeFilePayload builds a TypeFile payload; names longer than 255 bytes are shortened.
func MakeFilePayload(name string, data []byte) []byte {
	name = SanitizeName(name)
	if len(name) > 255 {
		name = name[:255]
	}
	p := make([]byte, 0, 2+len(name)+len(data))
	p = append(p, byte(len(name)>>8), byte(len(name)))
	p = append(p, name...)
	return append(p, data...)
}

// StoreFile writes data into dir under a sanitised name without ever overwriting or following a link: O_EXCL|O_NOFOLLOW,
// mode 0600, name-1.ext, name-2.ext ... on a clash. It returns the name used.
func StoreFile(dir, rawName string, data []byte) (string, error) {
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return "", err
	}
	if fi, err := os.Lstat(dir); err != nil || !fi.IsDir() {
		return "", fmt.Errorf("%s is not a directory", dir)
	}
	name := SanitizeName(rawName)
	ext := filepath.Ext(name)
	stem := strings.TrimSuffix(name, ext)
	if stem == "" {
		stem, ext = name, ""
	}
	for i := 0; i < 1000; i++ {
		cand := name
		if i > 0 {
			cand = fmt.Sprintf("%s-%d%s", stem, i, ext)
		}
		f, err := os.OpenFile(filepath.Join(dir, cand), os.O_WRONLY|os.O_CREATE|os.O_EXCL|syscallNoFollow, 0o600)
		if os.IsExist(err) {
			continue
		}
		if err != nil {
			return "", err
		}
		_, werr := f.Write(data)
		cerr := f.Close()
		if werr != nil || cerr != nil {
			os.Remove(filepath.Join(dir, cand))
			return "", errors.Join(werr, cerr)
		}
		return cand, nil
	}
	return "", errors.New("too many files with that name")
}
