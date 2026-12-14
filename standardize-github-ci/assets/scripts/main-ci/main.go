package main

import (
	"context"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"
	"os"
	"strconv"
	"strings"
	"time"
)

func main() {
	os.Exit(runCLI(context.Background(), os.Args[1:], os.Stdout, os.Stderr))
}

func runCLI(ctx context.Context, args []string, stdout, stderr io.Writer) int {
	if len(args) == 0 {
		_, _ = fmt.Fprintln(stderr, "usage: main-ci <classify|status|health> [flags]")
		return 2
	}
	switch args[0] {
	case "classify":
		return runClassifyCmd(ctx, args[1:], stdout, stderr)
	case "status":
		return runStatusCmd(ctx, args[1:], stdout, stderr)
	case "health":
		return runHealthCmd(ctx, args[1:], stdout, stderr)
	default:
		_, _ = fmt.Fprintf(stderr, "unknown subcommand %q (expected classify, status, or health)\n", args[0])
		return 2
	}
}

// ClassifyExecParams bundles CLI parameters for executeClassify.
type ClassifyExecParams struct {
	Event         string
	Ref           string
	HeadSHA       string
	ReleaseCommit string
}

func runClassifyCmd(ctx context.Context, args []string, stdout, stderr io.Writer) int {
	fs := flag.NewFlagSet("classify", flag.ContinueOnError)
	fs.SetOutput(stderr)
	repo := fs.String("repo", "", "owner/repo slug")
	event := fs.String("event", os.Getenv("GITHUB_EVENT_NAME"), "GitHub event name")
	ref := fs.String("ref", os.Getenv("GITHUB_REF"), "GitHub ref")
	headSHA := fs.String("head", os.Getenv("GITHUB_SHA"), "head commit SHA")
	releaseCommit := fs.String("release-commit", "", "optional immutable release commit SHA to verify")
	githubOutput := fs.String("github-output", os.Getenv("GITHUB_OUTPUT"), "path to GITHUB_OUTPUT file")
	if err := fs.Parse(args); err != nil {
		return 2
	}
	if fs.NArg() > 0 {
		_ = writeJSON(stdout, HealthReport{
			State:  HealthUnknown,
			Reason: fmt.Sprintf("unexpected positional arguments: %s", strings.Join(fs.Args(), " ")),
		})
		return 2
	}

	gh, err := newGHCLI(ctx, *repo, false)
	if err != nil {
		_, _ = fmt.Fprintf(stderr, "main-ci classify: %v\n", err)
		return 2
	}

	ancestry := fallbackAncestry(localGitAncestry(ctx), cachedCompareAncestry(ctx, gh))
	decision, err := executeClassify(ctx, gh, ClassifyExecParams{
		Event:         *event,
		Ref:           *ref,
		HeadSHA:       *headSHA,
		ReleaseCommit: *releaseCommit,
	}, ancestry)
	if err != nil {
		_, _ = fmt.Fprintf(stderr, "main-ci classify: %v\n", err)
		return 2
	}

	if err := writeJSON(stdout, decision); err != nil {
		_, _ = fmt.Fprintf(stderr, "main-ci classify: encode output: %v\n", err)
		return 2
	}
	if *githubOutput != "" {
		if err := appendGitHubOutputs(*githubOutput, map[string]string{
			"mode":          string(decision.Mode),
			"authoritative": fmt.Sprintf("%t", decision.Authoritative),
			"run_matrix":    fmt.Sprintf("%t", decision.RunMatrix),
			"checkout_sha":  decision.CheckoutSHA,
		}); err != nil {
			_, _ = fmt.Fprintf(stderr, "main-ci classify: write GITHUB_OUTPUT: %v\n", err)
			return 2
		}
	}
	return 0
}

func executeClassify(ctx context.Context, gh GitHubClient, params ClassifyExecParams, ancestry AncestryFunc) (ClassifyDecision, error) {
	in := ClassifyInput{
		Event:         params.Event,
		Ref:           params.Ref,
		HeadSHA:       params.HeadSHA,
		ReleaseCommit: params.ReleaseCommit,
		Ancestry:      ancestry,
	}

	// Non-empty release_commit (including whitespace) always enters strict
	// release-verify validation and requires the default branch.
	if params.ReleaseCommit != "" {
		if params.Event != "workflow_dispatch" || params.Ref != "refs/heads/"+defaultBranch {
			return EvaluateClassify(in)
		}
		target := strings.ToLower(params.ReleaseCommit)
		if !hex40Pattern.MatchString(target) {
			return ClassifyDecision{}, fmt.Errorf("release_commit %q must be a full 40-character lowercase hex SHA", params.ReleaseCommit)
		}
		mainSHA, ok, err := gh.GetRefSHA(ctx, defaultBranch)
		if err != nil {
			return ClassifyDecision{}, fmt.Errorf("read main ref: %w", err)
		}
		if !ok {
			return ClassifyDecision{}, errors.New("main branch ref not found")
		}
		isAnc, err := ancestry(target, mainSHA)
		if err != nil {
			return ClassifyDecision{}, fmt.Errorf("verify release_commit %s ancestry: %w", shortSHA(target), err)
		}
		in.ResolvedReleaseSHA = target
		in.ReleaseIsAncestorOfMain = isAnc
		return EvaluateClassify(in)
	}

	// Only push on main can take the docs-only shortcut; any auxiliary API error
	// fails closed to RunMatrix=true without aborting the workflow.
	if params.Event == "push" && params.Ref == "refs/heads/"+defaultBranch {
		var aheadSet map[string]bool
		aheadComplete := false
		verifiedSHA, hasVerified, err := gh.GetRefSHA(ctx, verifiedBranchName)
		if err != nil {
			in.VerifiedSHA = ""
		} else if hasVerified {
			in.VerifiedSHA = verifiedSHA
			isAnc, ancErr := ancestry(verifiedSHA, params.HeadSHA)
			if ancErr == nil && isAnc {
				in.VerifiedIsAncestorOfHead = true
				if strings.EqualFold(verifiedSHA, params.HeadSHA) {
					aheadSet = map[string]bool{}
					aheadComplete = true
				} else {
					cmp, cmpErr := gh.Compare(ctx, verifiedSHA, params.HeadSHA)
					if cmpErr == nil && (cmp.Status == "ahead" || cmp.Status == "identical") {
						in.DocsOnlySinceVerified = isDocsOnlyFiles(cmp.Files, cmp.Truncated, DefaultDocsGlobs)
						if !cmp.Truncated && len(cmp.Commits) == cmp.TotalCommits {
							aheadSet = make(map[string]bool, len(cmp.Commits))
							for _, c := range cmp.Commits {
								aheadSet[c] = true
							}
							aheadComplete = true
						}
					}
				}
			}
		}
		if incidents, incErr := gh.ListOpenIncidents(ctx, incidentLabel); incErr == nil {
			in.OpenIncidents = incidents
		} else {
			in.OpenIncidents = []IncidentSummary{{Number: 0, Title: "incident query failed"}}
		}
		runOpts := runListOptsForAnchor(in.VerifiedSHA, ancestry)
		runOpts.Checkpoint = in.VerifiedSHA
		if rawRuns, runsErr := gh.ListWorkflowRuns(ctx, mainCIWorkflowFile, runOpts); runsErr == nil {
			runs, hErr := hydrateAuthoritativeRuns(ctx, gh, rawRuns, in.VerifiedSHA, params.HeadSHA, aheadSet, aheadComplete, ancestry)
			if hErr != nil {
				in.RunsUnavailable = true
			} else {
				in.Runs = runs
			}
		} else {
			in.RunsUnavailable = true
		}
	}

	return EvaluateClassify(in)
}

func runStatusCmd(ctx context.Context, args []string, stdout, stderr io.Writer) int {
	fs := flag.NewFlagSet("status", flag.ContinueOnError)
	fs.SetOutput(stderr)
	repo := fs.String("repo", "", "owner/repo slug")
	event := fs.String("event", os.Getenv("GITHUB_EVENT_NAME"), "GitHub event name")
	ref := fs.String("ref", os.Getenv("GITHUB_REF"), "GitHub ref")
	releaseCommit := fs.String("release-commit", os.Getenv("RELEASE_COMMIT"), "dispatch release_commit input")
	mode := fs.String("mode", string(ModeContinuous), "execution mode")
	authoritative := fs.Bool("authoritative", true, "whether run may mutate trunk health")
	runMatrix := fs.Bool("run-matrix", true, "whether the configured lanes were scheduled")
	headSHA := fs.String("head", os.Getenv("GITHUB_SHA"), "head commit SHA")
	runID := fs.Int64("run-id", parseEnvInt64("GITHUB_RUN_ID"), "current GitHub Actions workflow run ID")
	runAttempt := fs.Int("run-attempt", parseEnvInt("GITHUB_RUN_ATTEMPT"), "current GitHub Actions workflow run attempt")
	runURL := fs.String("run-url", "", "GitHub Actions run URL")
	classifyResult := fs.String("classify-result", "success", "needs.classify.result")
	lanesJSON := fs.String("lanes-json", "", "JSON object mapping lane job name to conclusion")
	if err := fs.Parse(args); err != nil {
		return 2
	}
	if fs.NArg() > 0 {
		_ = writeJSON(stdout, HealthReport{
			State:  HealthUnknown,
			Reason: fmt.Sprintf("unexpected positional arguments: %s", strings.Join(fs.Args(), " ")),
		})
		return 2
	}

	lanes := make(map[string]string)
	if *lanesJSON != "" {
		if err := json.Unmarshal([]byte(*lanesJSON), &lanes); err != nil {
			_, _ = fmt.Fprintf(stderr, "main-ci status: decode --lanes-json: %v\n", err)
			return 2
		}
	}

	gh, err := newGHCLI(ctx, *repo, false)
	if err != nil {
		_, _ = fmt.Fprintf(stderr, "main-ci status: %v\n", err)
		return 2
	}

	ancestry := fallbackAncestry(localGitAncestry(ctx), cachedCompareAncestry(ctx, gh))
	if err := gh.checkPublication(ctx, *event, *ref, *headSHA, *runID, *runAttempt, *classifyResult, *runMatrix, lanes); err != nil {
		fmt.Fprintln(stderr, err)
		return 1
	}
	decision, err := executeStatus(ctx, gh, StatusExecParams{
		Event:             *event,
		Ref:               *ref,
		ReleaseCommit:     *releaseCommit,
		Mode:              ExecutionMode(*mode),
		Authoritative:     *authoritative,
		RunMatrix:         *runMatrix,
		HeadSHA:           *headSHA,
		CurrentRunID:      *runID,
		CurrentRunAttempt: *runAttempt,
		RunURL:            *runURL,
		ClassifyResult:    *classifyResult,
		LaneResults:       lanes,
	}, ancestry)
	if err != nil {
		_, _ = fmt.Fprintf(stderr, "main-ci status: %v\n", err)
		return 1
	}

	if err := writeJSON(stdout, decision); err != nil {
		_, _ = fmt.Fprintf(stderr, "main-ci status: encode output: %v\n", err)
		return 2
	}
	return 0
}

func parseEnvInt64(name string) int64 {
	v, err := strconv.ParseInt(strings.TrimSpace(os.Getenv(name)), 10, 64)
	if err != nil {
		return 0
	}
	return v
}

func parseEnvInt(name string) int {
	v, err := strconv.Atoi(strings.TrimSpace(os.Getenv(name)))
	if err != nil {
		return 0
	}
	return v
}

// StatusExecParams carries CLI inputs into executeStatus for unit testing.
type StatusExecParams struct {
	Event                   string
	Ref                     string
	ReleaseCommit           string
	Mode                    ExecutionMode
	Authoritative           bool
	RunMatrix               bool
	HeadSHA                 string
	CurrentRunID            int64
	CurrentRunAttempt       int
	CurrentRunCreatedAt     time.Time
	CurrentRunStartedAt     time.Time
	CurrentMinLaneStartedAt time.Time
	RunURL                  string
	ClassifyResult          string
	LaneResults             map[string]string
}

func hasAnyCanceledLane(lanes map[string]string) bool {
	for _, lane := range ValidationLanes {
		if lanes[lane] == conclusionCanceled {
			return true
		}
	}
	return false
}

func hasAnyFailedLane(lanes map[string]string) bool {
	for _, lane := range ValidationLanes {
		if isFailureConclusion(lanes[lane]) {
			return true
		}
	}
	return false
}

func (i IncidentSummary) valid() bool {
	return i.Number > 0 && i.Title == incidentTitle && hex40Pattern.MatchString(i.FailedSHA) && i.RunID > 0 && i.Attempt > 0
}

func executeStatus(ctx context.Context, gh GitHubClient, params StatusExecParams, ancestry AncestryFunc) (StatusDecision, error) {
	if !params.Authoritative || params.Mode != ModeContinuous ||
		((params.Event != "" || params.Ref != "" || params.ReleaseCommit != "") && !isAuthoritativeTrigger(params.Event, params.Ref, params.ReleaseCommit)) {
		return EvaluateStatus(StatusInput{
			Event:         params.Event,
			Ref:           params.Ref,
			ReleaseCommit: params.ReleaseCommit,
			Mode:          params.Mode,
			Authoritative: params.Authoritative,
		})
	}

	mainSHA, ok, err := gh.GetRefSHA(ctx, defaultBranch)
	if err != nil {
		return StatusDecision{}, fmt.Errorf("read main ref: %w", err)
	}
	if !ok {
		return StatusDecision{}, errors.New("main branch ref not found")
	}

	verifiedSHA, _, err := gh.GetRefSHA(ctx, verifiedBranchName)
	if err != nil {
		return StatusDecision{}, fmt.Errorf("read %s ref: %w", verifiedBranchName, err)
	}
	incidents, err := gh.ListOpenIncidents(ctx, incidentLabel)
	if err != nil {
		return StatusDecision{}, fmt.Errorf("list open incidents: %w", err)
	}

	if len(incidents) > 1 || (len(incidents) == 1 && !incidents[0].valid()) {
		return StatusDecision{}, errors.New("ambiguous or unrecognized incident")
	}
	// Query and hydrate workflow history whenever we are behind live main (to
	// guard against closing incidents over descendant failures AND to detect a
	// displaced live-main push needing automatic recovery dispatch), whenever an
	// open incident could be closed, or when a failure at ci/green needs
	// same-SHA ordering.
	var runs []WorkflowRun
	var rawAuthRuns []WorkflowRun
	var listRunsErr error
	runsUnavailable := false
	behindMain := !strings.EqualFold(params.HeadSHA, mainSHA)
	needHistory := behindMain || (len(incidents) > 0 && params.CurrentRunID > 0) ||
		(verifiedSHA != "" && strings.EqualFold(params.HeadSHA, verifiedSHA) && (params.ClassifyResult != "success" || hasAnyFailedLane(params.LaneResults)))
	effectiveAttempt := params.CurrentRunAttempt
	if effectiveAttempt <= 0 {
		effectiveAttempt = 1
	}

	if needHistory {
		var aheadSet map[string]bool
		aheadComplete := false
		if strings.EqualFold(params.HeadSHA, mainSHA) {
			aheadSet = map[string]bool{}
			aheadComplete = true
		} else if cmp, cmpErr := gh.Compare(ctx, params.HeadSHA, mainSHA); cmpErr == nil && (cmp.Status == "ahead" || cmp.Status == "identical") && !cmp.Truncated && len(cmp.Commits) == cmp.TotalCommits {
			aheadSet = make(map[string]bool, len(cmp.Commits))
			for _, c := range cmp.Commits {
				aheadSet[c] = true
			}
			aheadComplete = true
		}
		opts := runListOptsForAnchor(params.HeadSHA, ancestry)
		opts.Checkpoint = verifiedSHA
		rawRuns, runsErr := gh.ListWorkflowRuns(ctx, mainCIWorkflowFile, opts)
		if runsErr != nil {
			listRunsErr = runsErr
			runsUnavailable = true
		} else {
			for _, rr := range rawRuns {
				if authRun := rawToWorkflowRun(rr); authRun.Authoritative {
					rawAuthRuns = append(rawAuthRuns, authRun)
				}
			}
			if params.CurrentRunID > 0 {
				for _, rr := range rawRuns {
					gotAttempt := rr.RunAttempt
					if gotAttempt <= 0 {
						gotAttempt = 1
					}
					if rr.ID == params.CurrentRunID && gotAttempt == effectiveAttempt {
						if params.CurrentRunStartedAt.IsZero() && !rr.RunStartedAt.IsZero() {
							params.CurrentRunStartedAt = rr.RunStartedAt
						}
						if params.CurrentRunCreatedAt.IsZero() && !rr.CreatedAt.IsZero() {
							params.CurrentRunCreatedAt = rr.CreatedAt
						}
						break
					}
				}
				if effectiveAttempt > 1 && params.RunMatrix && params.ClassifyResult == "success" && !hasAnyFailedLane(params.LaneResults) {
					// Record lane freshness separately from workflow RunStartedAt
					// so partial or untimed retries cannot clear an intervening
					// failure from another run without manufacturing start times.
					attemptJobs, jobsErr := gh.ListRunJobs(ctx, params.CurrentRunID, effectiveAttempt)
					if jobsErr != nil {
						runsUnavailable = true
					} else if minStart, ok := minLaneStartedAt(indexJobsByName(attemptJobs)); ok {
						params.CurrentMinLaneStartedAt = minStart
					}
				}
			}
			if !runsUnavailable {
				hydrated, hErr := hydrateAuthoritativeRuns(ctx, gh, rawRuns, params.HeadSHA, mainSHA, aheadSet, aheadComplete, ancestry)
				if hErr != nil {
					runsUnavailable = true
				} else {
					runs = hydrated
				}
			}
		}
	}

	// Honor supersession observed during the history read, even if a
	// subsequent read at the write boundary lags behind that observation.
	if params.CurrentRunID > 0 && len(runsForSHA(rawAuthRuns, params.HeadSHA)) > 0 {
		current := assessCheckpoint(rawAuthRuns, params.HeadSHA)
		if !current.selected || current.run.ID != params.CurrentRunID || current.run.RunAttempt != effectiveAttempt {
			return StatusDecision{Action: StatusNoOp, Reason: "superseded during publication"}, nil
		}
	}
	decision, err := EvaluateStatus(StatusInput{
		Event:                   params.Event,
		Ref:                     params.Ref,
		ReleaseCommit:           params.ReleaseCommit,
		Mode:                    params.Mode,
		Authoritative:           params.Authoritative,
		RunMatrix:               params.RunMatrix,
		HeadSHA:                 params.HeadSHA,
		MainSHA:                 mainSHA,
		VerifiedSHA:             verifiedSHA,
		CurrentRunID:            params.CurrentRunID,
		CurrentRunAttempt:       effectiveAttempt,
		CurrentRunCreatedAt:     params.CurrentRunCreatedAt,
		CurrentRunStartedAt:     params.CurrentRunStartedAt,
		CurrentMinLaneStartedAt: params.CurrentMinLaneStartedAt,
		ClassifyResult:          params.ClassifyResult,
		LaneResults:             params.LaneResults,
		OpenIncidents:           incidents,
		Runs:                    runs,
		RunsUnavailable:         runsUnavailable,
		Ancestry:                ancestry,
	})
	if err != nil {
		return StatusDecision{}, err
	}

	if len(incidents) == 1 && (decision.CloseIncidents || decision.Action == StatusRecordFailure) {
		inc := incidents[0]
		covered, err := ancestry(inc.FailedSHA, params.HeadSHA)
		if err != nil {
			return StatusDecision{}, fmt.Errorf("verify incident coverage: %w", err)
		}
		if !covered {
			// An older result cannot replace a descendant's failure.
			decision.CloseIncidents = false
			if decision.Action == StatusRecordFailure {
				return StatusDecision{}, errors.New("failure does not cover existing incident")
			}
		}
	}
	switch decision.Action {
	case StatusNoOp:
	case StatusAdvanceAndClose:
		if decision.CreateVerified {
			if err := gh.CreateRef(ctx, verifiedBranchName, params.HeadSHA); err != nil {
				return StatusDecision{}, fmt.Errorf("create %s: %w", verifiedBranchName, err)
			}
		} else if decision.AdvanceVerified {
			nonFF, err := gh.UpdateRefFastForward(ctx, verifiedBranchName, params.HeadSHA)
			if err != nil {
				return StatusDecision{}, fmt.Errorf("advance %s: %w", verifiedBranchName, err)
			}
			if nonFF {
				// Re-check live ci/green: if a newer run beat us, treat as monotonic no-op.
				liveVerified, hasLive, liveErr := gh.GetRefSHA(ctx, verifiedBranchName)
				if liveErr != nil {
					return StatusDecision{}, fmt.Errorf("non-fast-forward updating %s and could not re-read ref: %w", verifiedBranchName, liveErr)
				}
				if !hasLive {
					return StatusDecision{}, fmt.Errorf("non-fast-forward updating %s and ref no longer exists", verifiedBranchName)
				}
				alreadyCovered, ancErr := ancestry(params.HeadSHA, liveVerified)
				if ancErr != nil || !alreadyCovered {
					return StatusDecision{}, fmt.Errorf("non-fast-forward updating %s to %s (live ref is %s)", verifiedBranchName, shortSHA(params.HeadSHA), shortSHA(liveVerified))
				}
				decision.Action = StatusNoOp
				decision.AdvanceVerified = false
				decision.CloseIncidents = false
				decision.Reason = fmt.Sprintf("ci/green already advanced to newer commit %s covering %s", shortSHA(liveVerified), shortSHA(params.HeadSHA))
			}
		}
		if decision.Action == StatusAdvanceAndClose {
			confirmed, ok, err := gh.GetRefSHA(ctx, verifiedBranchName)
			if err != nil || !ok || confirmed != params.HeadSHA {
				return StatusDecision{}, errors.New("verified ref readback failed")
			}
		}
		if decision.CloseIncidents {
			comment := formatRecoveryComment(params.HeadSHA, params.RunURL, decision.CreateVerified, decision.AdvanceVerified)
			for _, inc := range incidents {
				if err := gh.CloseIncident(ctx, inc.Number, comment); err != nil {
					return StatusDecision{}, fmt.Errorf("close incident #%d: %w", inc.Number, err)
				}
			}
		}
	case StatusRecordFailure:
		suspectLog := collectSuspectCommits(ctx, verifiedSHA, params.HeadSHA)
		body := formatFailureBody(params.CurrentRunID, effectiveAttempt, params.HeadSHA, verifiedSHA, decision.FailedLanes, params.RunURL, suspectLog)
		if len(incidents) == 0 {
			if _, err := gh.CreateIncident(ctx, incidentTitle, body, incidentLabel); err != nil {
				return StatusDecision{}, fmt.Errorf("create incident: %w", err)
			}
		} else {
			if err := gh.UpdateIncident(ctx, incidents[0].Number, body); err != nil {
				return StatusDecision{}, fmt.Errorf("update incident #%d: %w", incidents[0].Number, err)
			}
		}
	default:
		return StatusDecision{}, fmt.Errorf("unexpected status action %q", decision.Action)
	}

	// Automatic displaced-head recovery: evaluate displacement from the
	// authoritative workflow-run list independently of lane-level job hydration
	// so an unrelated job lookup error cannot silently suppress recovery of a
	// canceled live main head, while surfacing a run-list failure loudly.
	if redispatch && behindMain && params.ClassifyResult != conclusionCanceled && !hasAnyCanceledLane(params.LaneResults) {
		if listRunsErr != nil {
			return StatusDecision{}, fmt.Errorf("check displaced main-ci recovery for %s: %w", shortSHA(mainSHA), listRunsErr)
		}
		if needsDisplacedMainRecovery(rawAuthRuns, params.HeadSHA, mainSHA) {
			if err := gh.DispatchMainCI(ctx, defaultBranch); err != nil {
				return StatusDecision{}, fmt.Errorf("dispatch displaced main-ci recovery for %s: %w", shortSHA(mainSHA), err)
			}
			decision.DispatchedMainRecovery = true
		}
	}

	return decision, nil
}

func runHealthCmd(ctx context.Context, args []string, stdout, stderr io.Writer) int {
	fs := flag.NewFlagSet("health", flag.ContinueOnError)
	fs.SetOutput(stderr)
	repo := fs.String("repo", "", "owner/repo slug")
	guard := fs.Bool("guard", false, "check the integrated merge group against its live base")
	runID := fs.Int64("run", 0, "full verification dispatch ID for --exact")
	exact := fs.String("exact", "", "verify exact full-lane execution for this 40-char commit SHA (for release qualification)")
	grace := fs.Duration("grace", DefaultRegistrationGrace, "registration grace window for brand-new main commits")
	if err := fs.Parse(args); err != nil {
		return 2
	}
	if fs.NArg() > 0 {
		_ = writeJSON(stdout, HealthReport{
			State:  HealthUnknown,
			Reason: fmt.Sprintf("unexpected positional arguments: %s", strings.Join(fs.Args(), " ")),
		})
		return 2
	}

	exactSet, runSet := false, false
	fs.Visit(func(f *flag.Flag) {
		if f.Name == "run" {
			runSet = true
		}
		if f.Name == "exact" {
			exactSet = true
		}
	})

	if (runSet && (!exactSet || *runID <= 0)) || (*guard && exactSet) {
		_ = writeJSON(stdout, ExactReleaseReport{Reason: "--run requires --exact and a positive ID, --guard takes no release inputs"})
		return 2
	}
	if exactSet {
		// Reject blank or invalid --exact targets before touching ordinary
		// trunk health so an empty variable can never fall through to green/0.
		if strings.TrimSpace(*exact) == "" {
			_ = writeJSON(stdout, ExactReleaseReport{
				TargetSHA: "",
				Reason:    "exact target SHA must be a non-empty 40-character hex SHA",
			})
			return 1
		}
		gh, err := newGHCLI(ctx, *repo, true)
		if err != nil {
			_ = writeJSON(stdout, ExactReleaseReport{TargetSHA: *exact, Reason: err.Error()})
			return 2
		}
		var rep ExactReleaseReport
		if runSet {
			rep, err = gh.verifyDispatch(ctx, *exact, *runID)
		} else {
			rep, err = executeExactRelease(ctx, gh, *exact)
		}
		if err == nil && (rep.MainSHA != gh.profileSHA || !gh.stableTip(ctx)) {
			err = errors.New("default branch moved during release check")
		}
		if err != nil {
			_ = writeJSON(stdout, ExactReleaseReport{TargetSHA: *exact, Reason: err.Error()})
			return 2
		}
		if err := writeJSON(stdout, rep); err != nil {
			_, _ = fmt.Fprintf(stderr, "main-ci health: encode output: %v\n", err)
			return 2
		}
		if rep.Qualified {
			return 0
		}
		return 1
	}

	gh, err := newGHCLI(ctx, *repo, true)
	if err != nil {
		report := HealthReport{State: HealthUnknown, Reason: err.Error()}
		_ = writeJSON(stdout, report)
		return 2
	}

	report := executeHealth(ctx, gh, time.Now().UTC(), *grace)
	if report.MainSHA != gh.profileSHA || !gh.stableTip(ctx) {
		report = HealthReport{State: HealthUnknown, Reason: "cannot confirm stable default branch"}
	}
	if *guard {
		_ = writeJSON(stdout, report)
		if allowGroup(ctx, report) {
			return 0
		}
		return 1
	}
	if err := writeJSON(stdout, report); err != nil {
		_, _ = fmt.Fprintf(stderr, "main-ci health: encode output: %v\n", err)
		return 2
	}
	switch report.State {
	case HealthGreen, HealthPending:
		return 0
	case HealthRed:
		return 1
	case HealthUnknown:
		return 2
	default:
		return 2
	}
}

func executeHealth(ctx context.Context, gh GitHubClient, now time.Time, grace time.Duration) HealthReport {
	mainSHA, hasMain, err := gh.GetRefSHA(ctx, defaultBranch)
	if err != nil || !hasMain {
		reason := "main ref not found"
		if err != nil {
			reason = fmt.Sprintf("read main ref: %v", err)
		}
		return HealthReport{State: HealthUnknown, Reason: reason}
	}

	verifiedSHA, hasVerified, err := gh.GetRefSHA(ctx, verifiedBranchName)
	if err != nil {
		return HealthReport{State: HealthUnknown, MainSHA: mainSHA, Reason: fmt.Sprintf("read %s ref: %v", verifiedBranchName, err)}
	}
	if !hasVerified {
		verifiedSHA = ""
	}

	incidents, err := gh.ListOpenIncidents(ctx, incidentLabel)
	if err != nil {
		return HealthReport{State: HealthUnknown, MainSHA: mainSHA, VerifiedSHA: verifiedSHA, Reason: fmt.Sprintf("list open incidents: %v", err)}
	}

	ancestry := cachedCompareAncestry(ctx, gh)
	in := HealthInput{
		MainSHA:           mainSHA,
		VerifiedSHA:       verifiedSHA,
		OpenIncidents:     incidents,
		Ancestry:          ancestry,
		Now:               now,
		RegistrationGrace: grace,
	}

	var aheadSet map[string]bool
	aheadComplete := false
	if verifiedSHA != "" {
		if strings.EqualFold(verifiedSHA, mainSHA) {
			in.VerifiedIsAncestorOfMain = true
			in.UnverifiedCommits = 0
			aheadSet = map[string]bool{}
			aheadComplete = true
		} else {
			cmp, cmpErr := gh.Compare(ctx, verifiedSHA, mainSHA)
			if cmpErr != nil {
				return HealthReport{State: HealthUnknown, MainSHA: mainSHA, VerifiedSHA: verifiedSHA, Reason: fmt.Sprintf("compare %s...%s: %v", shortSHA(verifiedSHA), shortSHA(mainSHA), cmpErr)}
			}
			in.VerifiedIsAncestorOfMain = cmp.Status == "ahead" || cmp.Status == "identical"
			in.UnverifiedCommits = cmp.AheadBy
			if in.VerifiedIsAncestorOfMain {
				in.DocsOnlySinceVerified = isDocsOnlyFiles(cmp.Files, cmp.Truncated, DefaultDocsGlobs)
				if !cmp.Truncated && len(cmp.Commits) == cmp.TotalCommits {
					aheadSet = make(map[string]bool, len(cmp.Commits))
					for _, c := range cmp.Commits {
						aheadSet[c] = true
					}
					aheadComplete = true
				}
			}
		}
	} else {
		in.UnverifiedCommits = -1
	}

	opts := runListOptsForAnchor(verifiedSHA, ancestry)
	opts.Checkpoint = verifiedSHA
	rawRuns, err := gh.ListWorkflowRuns(ctx, mainCIWorkflowFile, opts)
	if err != nil {
		return HealthReport{State: HealthUnknown, MainSHA: mainSHA, VerifiedSHA: verifiedSHA, Reason: fmt.Sprintf("list workflow runs: %v", err)}
	}

	hydrated, err := hydrateAuthoritativeRuns(ctx, gh, rawRuns, verifiedSHA, mainSHA, aheadSet, aheadComplete, ancestry)
	if err != nil {
		return HealthReport{State: HealthUnknown, MainSHA: mainSHA, VerifiedSHA: verifiedSHA, Reason: err.Error()}
	}
	in.Runs = hydrated

	// Fetch main's commit timestamp only when no authoritative run has
	// registered for main yet (needed solely for the registration grace window).
	if len(incidents) == 0 && verifiedSHA != "" && len(runsForSHA(hydrated, mainSHA)) == 0 {
		commitTime, timeErr := gh.GetCommitTime(ctx, mainSHA)
		if timeErr != nil || commitTime.IsZero() {
			return HealthReport{State: HealthUnknown, MainSHA: mainSHA, VerifiedSHA: verifiedSHA, Reason: "cannot establish registration grace"}
		}
		in.MainHeadCommitTime = commitTime
	}

	return EvaluateHealth(in)
}

// hydrateAuthoritativeRuns filters raw runs to authoritative runs, hydrates
// job details for relevant completed attempts, and retrieves prior attempts of
// retried runs (run_attempt > 1) when the latest attempt has not already
// completed a healthy comprehensive pass.
func hydrateAuthoritativeRuns(
	ctx context.Context,
	gh GitHubClient,
	rawRuns []rawWorkflowRun,
	verifiedSHA, mainSHA string,
	aheadSet map[string]bool,
	aheadComplete bool,
	ancestry AncestryFunc,
) ([]WorkflowRun, error) {
	// Count authoritative runs per SHA so when multiple competing runs share a
	// SHA (for example an untimed initial failure or active retry alongside a
	// retried recovery run), a fresh retry still walks back to its initial
	// attempt to preserve initial-attempt creation-time recovery evidence.
	authCountBySHA := make(map[string]int)
	for _, rr := range rawRuns {
		if base := rawToWorkflowRun(rr); base.Authoritative {
			authCountBySHA[strings.ToLower(base.HeadSHA)]++
		}
	}

	var out []WorkflowRun
	for _, raw := range rawRuns {
		base := rawToWorkflowRun(raw)
		if !base.Authoritative {
			continue
		}
		relevant := shouldHydrateRun(base, verifiedSHA, mainSHA, aheadSet, aheadComplete, ancestry)
		if !relevant {
			out = append(out, base)
			continue
		}
		current := base
		if raw.Status == "completed" || isActiveStatus(raw.Status) {
			hydrated, err := hydrateRun(ctx, gh, raw)
			if err != nil {
				return nil, err
			}
			current = hydrated
		}
		out = append(out, current)

		// If this authoritative run was retried (RunAttempt > 1) and the latest
		// attempt cannot independently prove recovery against every competing
		// run on its SHA (either it is not a freshly executed comprehensive
		// pass, or competing authoritative runs exist on the same SHA), walk
		// backward through prior attempts until an independently sufficient
		// pass is retained.
		needInitialAttempt := authCountBySHA[strings.ToLower(current.HeadSHA)] > 1
		canStopAt := func(r WorkflowRun) bool {
			if !isFreshCompletedHealthyComprehensive(r) {
				return false
			}
			if needInitialAttempt && r.RunAttempt > 1 {
				return false
			}
			return true
		}
		if current.RunAttempt > 1 && !canStopAt(current) {
			for attempt := current.RunAttempt - 1; attempt >= 1; attempt-- {
				priorRaw, err := gh.GetWorkflowRunAttempt(ctx, raw.ID, attempt)
				if err != nil {
					return nil, fmt.Errorf("get workflow run %d attempt %d: %w", raw.ID, attempt, err)
				}
				if err := validatePriorAttempt(raw, priorRaw, attempt); err != nil {
					return nil, err
				}
				priorRun, err := hydrateRun(ctx, gh, priorRaw)
				if err != nil {
					return nil, err
				}
				out = append(out, priorRun)
				if canStopAt(priorRun) {
					break
				}
			}
		}
	}
	return out, nil
}

// validatePriorAttempt checks that a fetched prior-attempt record belongs to
// the same authoritative completed run and commit so incomplete or corrupted
// attempt payloads fail closed instead of silently masking an earlier failure.
func validatePriorAttempt(raw, priorRaw rawWorkflowRun, expectedAttempt int) error {
	if priorRaw.ID != raw.ID {
		return fmt.Errorf("prior attempt %d for run %d returned mismatched run ID %d", expectedAttempt, raw.ID, priorRaw.ID)
	}
	if priorRaw.RunAttempt != expectedAttempt {
		return fmt.Errorf("prior attempt %d for run %d returned mismatched run_attempt %d", expectedAttempt, raw.ID, priorRaw.RunAttempt)
	}
	if !strings.EqualFold(priorRaw.HeadSHA, raw.HeadSHA) {
		return fmt.Errorf("prior attempt %d for run %d returned mismatched head_sha %q (expected %q)", expectedAttempt, raw.ID, priorRaw.HeadSHA, raw.HeadSHA)
	}
	if priorRun := rawToWorkflowRun(priorRaw); !priorRun.Authoritative {
		return fmt.Errorf("prior attempt %d for run %d is not authoritative", expectedAttempt, raw.ID)
	}
	if priorRaw.Status != "completed" || priorRaw.Conclusion == "" {
		return fmt.Errorf("prior attempt %d for run %d is incomplete (status=%q conclusion=%q)", expectedAttempt, raw.ID, priorRaw.Status, priorRaw.Conclusion)
	}
	return nil
}

func isFreshCompletedHealthyComprehensive(r WorkflowRun) bool {
	if r.Status != "completed" ||
		r.Conclusion != "success" ||
		!r.ExecutedMatrix ||
		!r.MatrixAllSucceeded ||
		(r.ReportStatusConclusion != "" && r.ReportStatusConclusion != "success") {
		return false
	}
	if r.RunAttempt > 1 {
		return !r.RunStartedAt.IsZero() && !r.MinLaneStartedAt.IsZero() && !r.MinLaneStartedAt.Before(r.RunStartedAt)
	}
	return true
}

func shouldHydrateRun(
	run WorkflowRun,
	verifiedSHA, mainSHA string,
	aheadSet map[string]bool,
	aheadComplete bool,
	ancestry AncestryFunc,
) bool {
	if verifiedSHA == "" {
		return true
	}
	if strings.EqualFold(run.HeadSHA, verifiedSHA) || strings.EqualFold(run.HeadSHA, mainSHA) {
		return true
	}
	if aheadComplete {
		// When aheadSet is complete (including empty when main == ci/green),
		// any commit outside {verifiedSHA} U aheadSet is either a strict
		// ancestor of verifiedSHA (stale) or off main.
		return aheadSet[strings.ToLower(run.HeadSHA)]
	}
	isAfterOrAt, err := isAtOrAfterVerified(run.HeadSHA, verifiedSHA, ancestry)
	if err != nil {
		return true
	}
	return isAfterOrAt
}

// runListOptsForAnchor bounds workflow-run pagination structurally using commit
// ancestry rather than Git commit timestamps. Once an authoritative run at
// anchorSHA has been seen AND a subsequent older authoritative run is proven a
// strict ancestor of anchorSHA, pagination stops cleanly at the end of that page.
func runListOptsForAnchor(anchorSHA string, ancestry AncestryFunc) RunListOptions {
	anchor := strings.ToLower(strings.TrimSpace(anchorSHA))
	if !hex40Pattern.MatchString(anchor) {
		return RunListOptions{}
	}
	seenAnchor := false
	return RunListOptions{
		StopEarly: func(page []rawWorkflowRun, hasNext bool) (bool, error) {
			if !hasNext {
				return false, nil
			}
			checkedStrictAncestor := false
			for _, raw := range page {
				run := rawToWorkflowRun(raw)
				if !run.Authoritative {
					continue
				}
				if strings.EqualFold(run.HeadSHA, anchor) {
					seenAnchor = true
					continue
				}
				if seenAnchor && !checkedStrictAncestor {
					checkedStrictAncestor = true
					isStrictAnc, err := isStrictAncestor(run.HeadSHA, anchor, ancestry)
					if err == nil && isStrictAnc {
						return true, nil
					}
				}
			}
			return false, nil
		},
	}
}

func executeExactRelease(ctx context.Context, gh GitHubClient, targetSHA string) (ExactReleaseReport, error) {
	target := strings.ToLower(strings.TrimSpace(targetSHA))
	if !hex40Pattern.MatchString(target) {
		return ExactReleaseReport{
			TargetSHA: target,
			Reason:    fmt.Sprintf("target %q is not a 40-character hex SHA", targetSHA),
		}, nil
	}
	mainSHA, hasMain, err := gh.GetRefSHA(ctx, defaultBranch)
	if err != nil || !hasMain {
		return ExactReleaseReport{}, fmt.Errorf("read main ref: %w", err)
	}
	ancestry := cachedCompareAncestry(ctx, gh)
	isAnc, err := ancestry(target, mainSHA)
	if err != nil {
		return ExactReleaseReport{}, fmt.Errorf("check ancestry of %s: %w", shortSHA(target), err)
	}
	if !isAnc {
		return EvaluateExactRelease(ExactReleaseInput{
			TargetSHA:              target,
			MainSHA:                mainSHA,
			TargetIsAncestorOfMain: false,
		}), nil
	}

	// Select the current attempt before inspecting its conclusion. Never
	// search backwards for a success after a newer failure or cancellation.
	history, err := gh.ListWorkflowRuns(ctx, mainCIWorkflowFile, RunListOptions{HeadSHA: target})
	if err != nil {
		return ExactReleaseReport{}, fmt.Errorf("list workflow runs: %w", err)
	}
	var runs []WorkflowRun
	for _, raw := range history {
		r := rawToWorkflowRun(raw)
		if r.Authoritative && r.HeadSHA == target || r.IsReleaseVerify && r.VerifiedTargetSHA == target {
			runs = append(runs, r)
		}
	}
	checkpoint := assessCheckpoint(runs, target)
	var matching []WorkflowRun
	for _, raw := range history {
		r := rawToWorkflowRun(raw)
		if !(checkpoint.selected && checkpoint.run.ID == raw.ID && checkpoint.run.RunAttempt == r.RunAttempt) && !(r.IsReleaseVerify && r.VerifiedTargetSHA == target) {
			continue
		}
		hydrated, err := hydrateRun(ctx, gh, raw)
		if err != nil {
			return ExactReleaseReport{}, err
		}
		matching = append(matching, hydrated)
	}
	return EvaluateExactRelease(ExactReleaseInput{TargetSHA: target, MainSHA: mainSHA, TargetIsAncestorOfMain: true, Runs: matching}), nil
}

func collectSuspectCommits(ctx context.Context, verifiedSHA, headSHA string) string {
	var args []string
	if verifiedSHA != "" {
		args = []string{"log", "--oneline", "--max-count=30", verifiedSHA + ".." + headSHA}
	} else {
		args = []string{"log", "--oneline", "--max-count=10", headSHA}
	}
	out, err := runCmd(ctx, "git", args...)
	if err != nil {
		return "(unable to collect suspect commits)"
	}
	trimmed := strings.TrimSpace(out)
	if trimmed == "" {
		return "(no commits in range)"
	}
	return trimmed
}

func formatFailureBody(runID int64, attempt int, headSHA, verifiedSHA string, failedLanes []string, runURL, suspectLog string) string {
	verifiedLabel := verifiedSHA
	if verifiedLabel == "" {
		verifiedLabel = "(none yet)"
	}
	return fmt.Sprintf(
		"%s\n\nPost-merge `main-ci` failed on the default branch. Hold unrelated merges until a targeted fix-forward or revert restores `main-ci` green.\n\n"+
			"- **Failing SHA:** `%s`\n"+
			"- **Last verified (`ci/green`):** `%s`\n"+
			"- **Failed lane(s):** %s\n"+
			"- **Workflow run:** %s\n\n"+
			"### Suspect commits (`ci/green..HEAD`)\n\n```text\n%s\n```\n\n"+
			"_Automated CI incident. Follow the repository recovery procedure._\n",
		fmt.Sprintf(incidentMarker, headSHA, runID, attempt),
		headSHA,
		verifiedLabel,
		strings.Join(failedLanes, ", "),
		runURL,
		suspectLog,
	)
}

func formatRecoveryComment(headSHA, runURL string, created, advanced bool) string {
	refAction := "confirmed `ci/green`"
	switch {
	case created:
		refAction = "created `ci/green`"
	case advanced:
		refAction = "advanced `ci/green`"
	}
	return fmt.Sprintf(
		"Recovered: authoritative `main-ci` passed all configured lanes at `%s` and %s.\n\n- **Recovery run:** %s\n",
		headSHA,
		refAction,
		runURL,
	)
}

func appendGitHubOutputs(path string, outputs map[string]string) error {
	f, err := os.OpenFile(path, os.O_APPEND|os.O_CREATE|os.O_WRONLY, 0o600) //nolint:gosec // G703: writes strictly to caller-configured GITHUB_OUTPUT path
	if err != nil {
		return err
	}
	defer f.Close()
	for _, k := range []string{"mode", "authoritative", "run_matrix", "checkout_sha"} {
		if v, ok := outputs[k]; ok {
			if _, err := fmt.Fprintf(f, "%s=%s\n", k, v); err != nil {
				return err
			}
		}
	}
	return nil
}

func writeJSON(w io.Writer, v any) error {
	enc := json.NewEncoder(w)
	enc.SetIndent("", "  ")
	return enc.Encode(v)
}
