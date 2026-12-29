package cli

import (
	"context"
	"errors"
	"flag"
	"fmt"
	"io"
	"strings"
	"time"

	"github.com/AutumnsGrove/ink/internal/ingest"
	"github.com/AutumnsGrove/ink/internal/store"
)

// runIngestToken is the one admin surface for the ingest door's hashed tokens (S12, D121, Harbor's
// shape): mint creates a service's token and prints it once, rotate replaces it, revoke stops it, and
// list shows state and last-seen without any secret. Tokens are stored as SHA-256 only; the plaintext
// belongs in the calling service's own config, never in Inky's .env, a doc or a log.
func runIngestToken(ctx context.Context, args []string, stdout, stderr io.Writer) int {
	fs := flag.NewFlagSet("ingest-token", flag.ContinueOnError)
	fs.SetOutput(stderr)
	dataDir := fs.String("data", dataDirFromEnv(), "data directory (default from INK_DATA_DIR or ./data)")
	label := fs.String("label", "", "optional note for the operator (never a secret)")
	if err := fs.Parse(args); err != nil {
		return 2
	}
	rest := fs.Args()
	if len(rest) == 0 {
		fmt.Fprintln(stderr, "ink: ingest-token: expected mint, rotate, revoke or list")
		return 2
	}
	action := rest[0]
	service := ""
	if len(rest) > 1 {
		service = rest[1]
	}
	if len(rest) > 2 {
		fmt.Fprintf(stderr, "ink: ingest-token: unexpected argument %q\n", rest[2])
		return 2
	}
	if action == "list" {
		if service != "" {
			fmt.Fprintf(stderr, "ink: ingest-token: list takes no service\n")
			return 2
		}
	} else {
		if service == "" {
			fmt.Fprintf(stderr, "ink: ingest-token: %s needs a service name\n", action)
			return 2
		}
		if !ingest.KnownService(service) {
			fmt.Fprintf(stderr, "ink: ingest-token: unknown service %q (known: %s)\n", service, strings.Join(ingest.Services(), ", "))
			return 2
		}
	}

	st, err := store.Open(ctx, *dataDir)
	if err != nil {
		fmt.Fprintf(stderr, "ink: ingest-token: %v\n", err)
		return 1
	}
	defer func() { _ = st.Close() }()

	switch action {
	case "list":
		rows, listErr := st.ListIngestTokens(ctx)
		if listErr != nil {
			fmt.Fprintf(stderr, "ink: ingest-token: %v\n", listErr)
			return 1
		}
		if len(rows) == 0 {
			fmt.Fprintln(stdout, "ingest-token: no tokens minted")
			return 0
		}
		for _, row := range rows {
			state := "active"
			if !row.Active() {
				state = "revoked"
			}
			seen := "never"
			if row.LastSeenAt != nil {
				seen = stamp(*row.LastSeenAt)
			}
			fmt.Fprintf(stdout, "%s\t%s\tcreated %s\tlast seen %s\n", row.Service, state, stamp(row.CreatedAt), seen)
		}
		return 0
	case "mint":
		token, mintErr := st.MintIngestToken(ctx, service, *label)
		if errors.Is(mintErr, store.ErrTokenExists) {
			fmt.Fprintf(stderr, "ink: ingest-token: %s already has a token; use rotate to replace it\n", service)
			return 1
		}
		if mintErr != nil {
			fmt.Fprintf(stderr, "ink: ingest-token: %v\n", mintErr)
			return 1
		}
		printMintedToken(stdout, "minted", service, token)
		return 0
	case "rotate":
		token, rotErr := st.RotateIngestToken(ctx, service)
		if errors.Is(rotErr, store.ErrTokenNotFound) {
			fmt.Fprintf(stderr, "ink: ingest-token: %s has no token yet; use mint\n", service)
			return 1
		}
		if rotErr != nil {
			fmt.Fprintf(stderr, "ink: ingest-token: %v\n", rotErr)
			return 1
		}
		printMintedToken(stdout, "rotated", service, token)
		return 0
	case "revoke":
		revokeErr := st.RevokeIngestToken(ctx, service)
		if errors.Is(revokeErr, store.ErrTokenNotFound) {
			fmt.Fprintf(stderr, "ink: ingest-token: %s has no token\n", service)
			return 1
		}
		if revokeErr != nil {
			fmt.Fprintf(stderr, "ink: ingest-token: %v\n", revokeErr)
			return 1
		}
		fmt.Fprintf(stdout, "ingest-token: revoked %s; requests with its token now get 401\n", service)
		return 0
	default:
		fmt.Fprintf(stderr, "ink: ingest-token: expected mint, rotate, revoke or list, got %q\n", action)
		return 2
	}
}

// printMintedToken writes a freshly minted token to stdout exactly once: the only time the plaintext
// exists anywhere readable.
func printMintedToken(stdout io.Writer, verb, service, token string) {
	fmt.Fprintf(stdout, "ingest-token: %s a token for %s. It is shown once and only its hash is stored:\n", verb, service)
	fmt.Fprintln(stdout, token)
	fmt.Fprintf(stdout, "ingest-token: put it in %s's own config (its .env), never in Inky's .env, a doc, a log or a commit\n", service)
}

// stamp formats a unix-ms stamp the way the CLI prints times (UTC, seconds).
func stamp(ms int64) string {
	return time.UnixMilli(ms).UTC().Format("2006-01-02 15:04 MST")
}
