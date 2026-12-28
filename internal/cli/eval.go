package cli

import (
	"context"
	"flag"
	"fmt"
	"io"
	"strings"

	"github.com/AutumnsGrove/ink/internal/answerer"
	"github.com/AutumnsGrove/ink/internal/ask"
	"github.com/AutumnsGrove/ink/internal/embedder"
	"github.com/AutumnsGrove/ink/internal/embedjob"
	"github.com/AutumnsGrove/ink/internal/eval"
)

// evalFactory builds the evaluator's two models. Tests inject fakes so no test can reach a provider.
type evalFactory func(key, embedModel, answerModel string) (embedjob.Embedder, ask.Answerer)

func realEvalProviders(key, embedModel, answerModel string) (embedjob.Embedder, ask.Answerer) {
	return embedder.New(key, embedModel), answerer.New(key, answerModel)
}

// runEval is `ink eval` (S11, D117): the operator-run evaluation of ask your notes against the synthetic
// fixture corpus. It is the one command here that builds a throwaway meaning index and asks real
// questions through both models; it never runs in tests, `make check` or CI.
func runEval(ctx context.Context, args []string, stdout, stderr io.Writer) int {
	return runEvalWith(ctx, args, stdout, stderr, realEvalProviders)
}

func runEvalWith(ctx context.Context, args []string, stdout, stderr io.Writer, makeProviders evalFactory) int {
	fs := flag.NewFlagSet("eval", flag.ContinueOnError)
	fs.SetOutput(stderr)
	corpusDir := fs.String("corpus", "eval/corpus", "fixture corpus directory (notes/ + questions.json)")
	envPath := fs.String("env", defaultEnvPath(), "host .env file holding OPENROUTER_KEY (default INK_ENV_FILE, /run/ink/env or ./.env)")
	model := fs.String("model", "", "embedding model id (default "+embedder.DefaultModel+")")
	answerModel := fs.String("answer-model", "", "answer model id (default "+answerer.DefaultModel+")")
	if err := fs.Parse(args); err != nil {
		return 2
	}

	corpus, err := eval.LoadCorpus(*corpusDir)
	if err != nil {
		fmt.Fprintf(stderr, "ink: eval: %v\n", err)
		return 1
	}
	key, ok, keyErr := embeddingKey(*envPath)
	if keyErr != nil {
		fmt.Fprintf(stderr, "ink: eval: %v\n", keyErr)
		return 1
	}
	if !ok {
		fmt.Fprintf(stderr, "ink: eval: %s is empty or missing in %s or the environment; the eval calls real models and needs it\n",
			openRouterKeyName, *envPath)
		return 1
	}
	embedModel := strings.TrimSpace(*model)
	if embedModel == "" {
		embedModel = embedder.DefaultModel
	}
	ansModel := strings.TrimSpace(*answerModel)
	if ansModel == "" {
		ansModel = answerer.DefaultModel
	}
	emb, ans := makeProviders(key, embedModel, ansModel)
	st, idx, cleanup, indexErr := eval.BuildIndex(ctx, corpus, emb)
	if indexErr != nil {
		fmt.Fprintf(stderr, "ink: eval: %v\n", indexErr)
		return 1
	}
	defer cleanup()
	out, runErr := eval.Run(ctx, corpus, ask.NewService(st, emb, ans))
	if runErr != nil {
		fmt.Fprintf(stderr, "ink: eval: %v\n", runErr)
		return 1
	}
	eval.Report(stdout, out, ans.Model(), emb.Model(), idx)
	if !out.Pass() {
		return 1
	}
	return 0
}
