package cli

import (
	"strings"
	"testing"
)

// The ingest-token command is the door's admin surface: mint prints the token once, list never shows it,
// rotate replaces it, revoke stops it, and a bad service name is refused before touching the database.

func mintedToken(t *testing.T, out string) string {
	t.Helper()
	for _, line := range strings.Split(out, "\n") {
		line = strings.TrimSpace(line)
		if line == "" || strings.HasPrefix(line, "ingest-token:") {
			continue
		}
		return line
	}
	t.Fatalf("no token in output %q", out)
	return ""
}

func TestIngestTokenMintListRotateRevokeHappy(t *testing.T) {
	dir := t.TempDir()
	code, out, errOut := run(t, "ingest-token", "-data", dir, "-label", "the Glimmer box", "mint", "glimmer")
	if code != 0 {
		t.Fatalf("mint exit = %d (stderr %q)", code, errOut)
	}
	token := mintedToken(t, out)
	if len(token) < 32 || strings.Contains(errOut, token) {
		t.Fatalf("minted token looks wrong or leaked to stderr: %q", token)
	}

	code, out, errOut = run(t, "ingest-token", "-data", dir, "list")
	if code != 0 {
		t.Fatalf("list exit = %d (stderr %q)", code, errOut)
	}
	if !strings.Contains(out, "glimmer") || !strings.Contains(out, "active") {
		t.Errorf("list = %q", out)
	}
	if strings.Contains(out, token) {
		t.Errorf("list printed the token: %q", out)
	}

	code, out, errOut = run(t, "ingest-token", "-data", dir, "rotate", "glimmer")
	if code != 0 {
		t.Fatalf("rotate exit = %d (stderr %q)", code, errOut)
	}
	rotated := mintedToken(t, out)
	if rotated == token {
		t.Fatalf("rotate returned the same token")
	}

	code, out, _ = run(t, "ingest-token", "-data", dir, "revoke", "glimmer")
	if code != 0 || !strings.Contains(out, "revoked glimmer") {
		t.Fatalf("revoke exit = %d, out = %q", code, out)
	}
	code, out, _ = run(t, "ingest-token", "-data", dir, "list")
	if code != 0 || !strings.Contains(out, "revoked") {
		t.Fatalf("list after revoke = %q", out)
	}
}

func TestIngestTokenBad(t *testing.T) {
	dir := t.TempDir()
	tests := []struct {
		name string
		args []string
		code int
		want string
	}{
		{"no action", []string{"ingest-token", "-data", dir}, 2, "expected mint"},
		{"bad action", []string{"ingest-token", "-data", dir, "delete", "glimmer"}, 2, "expected mint"},
		{"missing service", []string{"ingest-token", "-data", dir, "mint"}, 2, "needs a service name"},
		{"unknown service", []string{"ingest-token", "-data", dir, "mint", "bogus"}, 2, "unknown service"},
		{"list with service", []string{"ingest-token", "-data", dir, "list", "glimmer"}, 2, "list takes no service"},
		{"extra argument", []string{"ingest-token", "-data", dir, "mint", "glimmer", "extra"}, 2, "unexpected argument"},
		{"rotate missing", []string{"ingest-token", "-data", dir, "rotate", "glimmer"}, 1, "has no token yet"},
		{"revoke missing", []string{"ingest-token", "-data", dir, "revoke", "glimmer"}, 1, "has no token"},
	}
	for _, tc := range tests {
		t.Run(tc.name, func(t *testing.T) {
			code, _, errOut := run(t, tc.args...)
			if code != tc.code {
				t.Fatalf("exit = %d, want %d (stderr %q)", code, tc.code, errOut)
			}
			if !strings.Contains(errOut, tc.want) {
				t.Errorf("stderr = %q, want %q", errOut, tc.want)
			}
		})
	}
}

func TestIngestTokenListEmptyAndDuplicateMint(t *testing.T) {
	dir := t.TempDir()
	code, out, _ := run(t, "ingest-token", "-data", dir, "list")
	if code != 0 || !strings.Contains(out, "no tokens minted") {
		t.Fatalf("empty list = %d %q", code, out)
	}
	var errOut string
	code, _, errOut = run(t, "ingest-token", "-data", dir, "mint", "harbor")
	if code != 0 {
		t.Fatalf("mint harbor exit = %d (stderr %q)", code, errOut)
	}
	code, _, errOut = run(t, "ingest-token", "-data", dir, "mint", "harbor")
	if code != 1 || !strings.Contains(errOut, "already has a token") {
		t.Fatalf("duplicate mint = %d %q", code, errOut)
	}
	// sad: an unwritable data dir fails cleanly without printing a token
	code, _, errOut = run(t, "ingest-token", "-data", "/dev/null/not-a-dir", "mint", "glimmer")
	if code != 1 || errOut == "" {
		t.Fatalf("bad data dir = %d %q", code, errOut)
	}
}
