package main

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestSanitizeName(t *testing.T) {
	long := strings.Repeat("é", 300) + ".tar.gz"
	cases := map[string]string{
		"report.txt":       "report.txt",
		"../../etc/passwd": "passwd",
		"/etc/shadow":      "shadow",
		"a\\b\\c.txt":      "c.txt",
		"..":               "file",
		".":                "file",
		"":                 "file",
		".bashrc":          "bashrc",
		"...hidden":        "hidden",
		"x\x00y\nz":        "x_y_z",
		"evil‮gpj.exe":     "evil_gpj.exe",
		"trailing. . ":     "trailing",
		"dir/":             "file",
		"bad\xffutf8":      "bad_utf8",
		"con line":         "con_line",
	}
	for in, want := range cases {
		if got := SanitizeName(in); got != want {
			t.Errorf("SanitizeName(%q) = %q, want %q", in, got, want)
		}
	}
	g := SanitizeName(long)
	if len(g) > 200 || !strings.HasSuffix(g, ".gz") {
		t.Errorf("long name: %d bytes %q", len(g), g[len(g)-10:])
	}
}

func TestStoreNeverOverwrites(t *testing.T) {
	dir := filepath.Join(t.TempDir(), "from-host")
	var names []string
	for i := 0; i < 3; i++ {
		n, err := StoreFile(dir, "../x/a.txt", []byte{byte('0' + i)})
		if err != nil {
			t.Fatal(err)
		}
		names = append(names, n)
	}
	if strings.Join(names, ",") != "a.txt,a-1.txt,a-2.txt" {
		t.Fatalf("names %v", names)
	}
	if b, _ := os.ReadFile(filepath.Join(dir, "a.txt")); string(b) != "0" {
		t.Fatalf("first file overwritten: %q", b)
	}
	fi, _ := os.Stat(filepath.Join(dir, "a.txt"))
	if fi.Mode().Perm() != 0o600 {
		t.Fatalf("mode %v", fi.Mode())
	}
	if _, err := os.Stat(filepath.Join(filepath.Dir(dir), "x")); err == nil {
		t.Fatal("path traversal created a directory")
	}
}

func TestStoreDoesNotFollowSymlink(t *testing.T) {
	dir := t.TempDir()
	target := filepath.Join(t.TempDir(), "victim")
	os.WriteFile(target, []byte("keep"), 0o600)
	os.Symlink(target, filepath.Join(dir, "a.txt"))
	n, err := StoreFile(dir, "a.txt", []byte("new"))
	if err != nil || n == "a.txt" {
		t.Fatalf("stored over a symlink: %q %v", n, err)
	}
	if b, _ := os.ReadFile(target); string(b) != "keep" {
		t.Fatal("symlink target was written")
	}
}

func TestParseFilePayload(t *testing.T) {
	p := MakeFilePayload("n.bin", []byte{1, 2, 3})
	n, d, err := ParseFilePayload(p)
	if err != nil || n != "n.bin" || len(d) != 3 {
		t.Fatal(n, d, err)
	}
	for _, bad := range [][]byte{nil, {0}, {0, 0}, {0, 5, 'a'}, {1, 0}} {
		if _, _, err := ParseFilePayload(bad); err == nil {
			t.Errorf("accepted %v", bad)
		}
	}
}
