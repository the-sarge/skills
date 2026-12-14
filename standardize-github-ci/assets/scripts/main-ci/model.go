// Command main-ci evaluates and reports the repository's post-merge main-ci workflow
// state across three subcommands: classify, status, and health. All three share
// one commit-ancestry and recovery model so classification, incident reporting,
// and agent merge gates cannot drift in how they interpret stale failures,
// monotonic ci/green advancement, cancellation, or docs-only shortcuts.
package main

import (
	"errors"
	"fmt"
	"regexp"
	"slices"
	"sort"
	"strings"
	"time"
)

// ExecutionMode identifies why a main-ci.yml workflow run is executing.
type ExecutionMode string

const (
	ModeContinuous    ExecutionMode = "continuous"
	ModeReleaseVerify ExecutionMode = "release-verify"
	ModeDiagnostic    ExecutionMode = "diagnostic"
)

// HealthState is the four-state trunk health verdict returned by health.
type HealthState string

const (
	HealthGreen   HealthState = "green"
	HealthPending HealthState = "pending"
	HealthRed     HealthState = "red"
	HealthUnknown HealthState = "unknown"
)

// Each invocation evaluates one repository profile.
var ValidationLanes []string
var defaultBranch string

// DefaultRegistrationGrace is how long a brand-new commit on main may wait for
// GitHub Actions to register its workflow run before health reports unknown.
const DefaultRegistrationGrace = 2 * time.Minute

// conclusionCanceled is the literal GitHub Actions API conclusion string.
const conclusionCanceled = "cancelled" //nolint:misspell // GitHub Actions API uses British spelling

var hex40Pattern = regexp.MustCompile(`^[0-9a-f]{40}$`)

// AncestryFunc reports whether ancestor is an ancestor of descendant (true when
// ancestor == descendant). Returning an error causes callers to fail closed.
type AncestryFunc func(ancestor, descendant string) (bool, error)

// WorkflowRun describes one GitHub Actions run of main-ci.yml with its job
// execution facts.
type WorkflowRun struct {
	ID                     int64
	RunAttempt             int
	HeadSHA                string
	Status                 string // queued, in_progress, completed, waiting, requested, pending
	Conclusion             string // success, failure, canceled (API literal), timed_out, action_required, startup_failure, skipped, ""
	CreatedAt              time.Time
	RunStartedAt           time.Time
	MinLaneStartedAt       time.Time // earliest StartedAt across all successful validation lanes (separate from workflow RunStartedAt)
	URL                    string
	Authoritative          bool   // continuous main run (push on main, or workflow_dispatch on main without release_commit)
	DocsConfirmed          bool   // classifier and reporter passed, every configured lane explicitly skipped
	ExecutedMatrix         bool   // all configured validation lanes actually ran (not docs-only skipped)
	MatrixAllSucceeded     bool   // all configured validation lanes ran and concluded success
	AnyLaneFailed          bool   // classify or any validation lane concluded failure/timed_out/action_required/startup_failure
	ReportStatusConclusion string // conclusion of report-status job (empty if not yet completed or not applicable)
	IsReleaseVerify        bool   // workflow_dispatch on main with explicit release_commit
	VerifiedTargetSHA      string // exact checkout_sha validated by ExecutedMatrix (HeadSHA for continuous; resolved commit for release-verify)
}

// IncidentSummary describes an open ci:main-red GitHub issue.
type IncidentSummary struct {
	Number    int    `json:"number"`
	Title     string `json:"title"`
	URL       string `json:"url"`
	FailedSHA string `json:"failed_sha"`
	RunID     int64  `json:"run_id"`
	Attempt   int    `json:"attempt"`
}

// ClassifyInput holds all inputs needed by the classify job.
type ClassifyInput struct {
	Event                    string
	Ref                      string
	HeadSHA                  string
	ReleaseCommit            string
	ResolvedReleaseSHA       string
	ReleaseIsAncestorOfMain  bool
	VerifiedSHA              string
	VerifiedIsAncestorOfHead bool
	DocsOnlySinceVerified    bool
	Runs                     []WorkflowRun
	RunsUnavailable          bool
	OpenIncidents            []IncidentSummary
	Ancestry                 AncestryFunc
}

// ClassifyDecision is the authoritative classification output consumed by
// downstream main-ci.yml jobs.
type ClassifyDecision struct {
	Mode          ExecutionMode `json:"mode"`
	Authoritative bool          `json:"authoritative"`
	RunMatrix     bool          `json:"run_matrix"`
	CheckoutSHA   string        `json:"checkout_sha"`
	Reason        string        `json:"reason"`
}

// EvaluateClassify decides execution mode, whether trunk health may be mutated,
// which immutable SHA to check out, and whether the configured heavy lanes must run.
func EvaluateClassify(in ClassifyInput) (ClassifyDecision, error) {
	// Match GitHub Actions' exact `inputs.release_commit != ''` check: any
	// non-empty string (including whitespace) enters release-verify validation
	// and fails closed rather than silently falling through to continuous mode.
	if in.ReleaseCommit != "" {
		if in.Event != "workflow_dispatch" {
			return ClassifyDecision{}, fmt.Errorf("release_commit is only valid for workflow_dispatch, got %q", in.Event)
		}
		if in.Ref != "refs/heads/"+defaultBranch {
			return ClassifyDecision{}, fmt.Errorf("release_commit verification must run from the default branch, got %q", in.Ref)
		}
		target := strings.ToLower(in.ResolvedReleaseSHA)
		if !hex40Pattern.MatchString(target) {
			return ClassifyDecision{}, fmt.Errorf("resolved release commit %q is not a 40-character lowercase hex SHA", in.ResolvedReleaseSHA)
		}
		if !in.ReleaseIsAncestorOfMain {
			return ClassifyDecision{}, fmt.Errorf("release commit %s is not an ancestor of main", target)
		}
		return ClassifyDecision{
			Mode:          ModeReleaseVerify,
			Authoritative: false,
			RunMatrix:     true,
			CheckoutSHA:   target,
			Reason:        fmt.Sprintf("explicit release verification of immutable commit %s", shortSHA(target)),
		}, nil
	}

	head := strings.ToLower(strings.TrimSpace(in.HeadSHA))
	if !hex40Pattern.MatchString(head) {
		return ClassifyDecision{}, fmt.Errorf("head SHA %q is not a 40-character hex SHA", in.HeadSHA)
	}

	if in.Ref != "refs/heads/"+defaultBranch {
		return ClassifyDecision{
			Mode:          ModeDiagnostic,
			Authoritative: false,
			RunMatrix:     true,
			CheckoutSHA:   head,
			Reason:        fmt.Sprintf("diagnostic dispatch on %s", in.Ref),
		}, nil
	}

	if in.Event == "workflow_dispatch" {
		return ClassifyDecision{
			Mode:          ModeContinuous,
			Authoritative: true,
			RunMatrix:     true,
			CheckoutSHA:   head,
			Reason:        "manual authoritative run on main; executing full matrix",
		}, nil
	}

	if in.Event != "push" {
		return ClassifyDecision{
			Mode:          ModeDiagnostic,
			Authoritative: false,
			RunMatrix:     true,
			CheckoutSHA:   head,
			Reason:        fmt.Sprintf("unexpected event %q on main; running full matrix non-authoritatively", in.Event),
		}, nil
	}

	// Continuous push on main: docs-only shortcut is allowed only when ci/green
	// exists, is an ancestor of HEAD, no open incident or unresolved failure
	// exists, and the diff from ci/green..HEAD is strictly docs-only.
	if in.VerifiedSHA == "" {
		return ClassifyDecision{
			Mode:          ModeContinuous,
			Authoritative: true,
			RunMatrix:     true,
			CheckoutSHA:   head,
			Reason:        "no ci/green ref yet; running full matrix",
		}, nil
	}
	if !in.VerifiedIsAncestorOfHead {
		return ClassifyDecision{
			Mode:          ModeContinuous,
			Authoritative: true,
			RunMatrix:     true,
			CheckoutSHA:   head,
			Reason:        "ci/green is not an ancestor of HEAD; failing closed to full matrix",
		}, nil
	}
	if len(in.OpenIncidents) > 0 {
		return ClassifyDecision{
			Mode:          ModeContinuous,
			Authoritative: true,
			RunMatrix:     true,
			CheckoutSHA:   head,
			Reason:        fmt.Sprintf("open ci:main-red incident #%d; docs-only shortcut disabled", in.OpenIncidents[0].Number),
		}, nil
	}
	if in.RunsUnavailable {
		return ClassifyDecision{
			Mode:          ModeContinuous,
			Authoritative: true,
			RunMatrix:     true,
			CheckoutSHA:   head,
			Reason:        "workflow run history unavailable or truncated; failing closed to full matrix",
		}, nil
	}
	unresolved, err := findUnresolvedFailures(in.Runs, in.VerifiedSHA, head, in.Ancestry)
	if err != nil {
		return ClassifyDecision{
			Mode:          ModeContinuous,
			Authoritative: true,
			RunMatrix:     true,
			CheckoutSHA:   head,
			Reason:        fmt.Sprintf("cannot verify prior failures (%v); failing closed to full matrix", err),
		}, nil
	}
	if len(unresolved) > 0 {
		return ClassifyDecision{
			Mode:          ModeContinuous,
			Authoritative: true,
			RunMatrix:     true,
			CheckoutSHA:   head,
			Reason:        fmt.Sprintf("unresolved failure on run %d (%s); docs-only shortcut disabled", unresolved[0].ID, shortSHA(unresolved[0].HeadSHA)),
		}, nil
	}
	if in.DocsOnlySinceVerified {
		return ClassifyDecision{
			Mode:          ModeContinuous,
			Authoritative: true,
			RunMatrix:     false,
			CheckoutSHA:   head,
			Reason:        fmt.Sprintf("docs-only changes since verified commit %s; skipping heavy lanes", shortSHA(in.VerifiedSHA)),
		}, nil
	}
	return ClassifyDecision{
		Mode:          ModeContinuous,
		Authoritative: true,
		RunMatrix:     true,
		CheckoutSHA:   head,
		Reason:        fmt.Sprintf("non-documentation changes since verified commit %s; running full matrix", shortSHA(in.VerifiedSHA)),
	}, nil
}

// StatusAction describes the trunk-health mutation report-status should perform.
type StatusAction string

const (
	StatusNoOp            StatusAction = "noop"
	StatusAdvanceAndClose StatusAction = "advance-and-close"
	StatusRecordFailure   StatusAction = "record-failure"
)

// StatusInput holds all inputs needed by the report-status job.
type StatusInput struct {
	Event                   string
	Ref                     string
	ReleaseCommit           string
	Mode                    ExecutionMode
	Authoritative           bool
	RunMatrix               bool
	HeadSHA                 string
	MainSHA                 string
	VerifiedSHA             string
	CurrentRunID            int64
	CurrentRunAttempt       int
	CurrentRunCreatedAt     time.Time
	CurrentRunStartedAt     time.Time
	CurrentMinLaneStartedAt time.Time
	ClassifyResult          string
	LaneResults             map[string]string
	OpenIncidents           []IncidentSummary
	Runs                    []WorkflowRun
	RunsUnavailable         bool
	Ancestry                AncestryFunc
}

// StatusDecision describes the exact side effects report-status should apply.
type StatusDecision struct {
	Action                 StatusAction `json:"action"`
	CreateVerified         bool         `json:"create_verified"`
	AdvanceVerified        bool         `json:"advance_verified"`
	CloseIncidents         bool         `json:"close_incidents"`
	DispatchedMainRecovery bool         `json:"dispatched_main_recovery,omitempty"`
	FailedLanes            []string     `json:"failed_lanes,omitempty"`
	Reason                 string       `json:"reason"`
}

// isAuthoritativeTrigger checks exact case-sensitive event/ref/input admission
// for authoritative trunk-health mutations.
func isAuthoritativeTrigger(event, ref, releaseCommit string) bool {
	if ref != "refs/heads/"+defaultBranch || releaseCommit != "" {
		return false
	}
	return event == "push" || event == "workflow_dispatch"
}

// EvaluateStatus computes monotonic trunk-health transitions for report-status.
func EvaluateStatus(in StatusInput) (StatusDecision, error) {
	if !in.Authoritative || in.Mode != ModeContinuous {
		return StatusDecision{
			Action: StatusNoOp,
			Reason: fmt.Sprintf("non-authoritative mode %q never mutates trunk health", in.Mode),
		}, nil
	}
	if (in.Event != "" || in.Ref != "" || in.ReleaseCommit != "") && !isAuthoritativeTrigger(in.Event, in.Ref, in.ReleaseCommit) {
		return StatusDecision{
			Action: StatusNoOp,
			Reason: fmt.Sprintf("trigger event=%q ref=%q release_commit=%q is not an authoritative main run; no trunk-health mutation", in.Event, in.Ref, in.ReleaseCommit),
		}, nil
	}
	head := strings.ToLower(strings.TrimSpace(in.HeadSHA))
	if !hex40Pattern.MatchString(head) {
		return StatusDecision{}, fmt.Errorf("head SHA %q is not a 40-character hex SHA", in.HeadSHA)
	}

	if in.ClassifyResult == "" {
		return StatusDecision{}, errors.New("missing validation summary output (classify_result is empty)")
	}
	if in.ClassifyResult == conclusionCanceled {
		return StatusDecision{
			Action: StatusNoOp,
			Reason: "classify was canceled; no trunk-health mutation",
		}, nil
	}
	if in.ClassifyResult != "success" {
		stale, err := isStatusFailureStale(in, head)
		if err != nil {
			return StatusDecision{}, fmt.Errorf("check stale failure for classify: %w", err)
		}
		if stale {
			return StatusDecision{
				Action: StatusNoOp,
				Reason: fmt.Sprintf("classify failure at %s is superseded by newer verified pass", shortSHA(head)),
			}, nil
		}
		return StatusDecision{
			Action:      StatusRecordFailure,
			FailedLanes: []string{"classify"},
			Reason:      fmt.Sprintf("classify concluded %q at %s", in.ClassifyResult, shortSHA(head)),
		}, nil
	}

	if !in.RunMatrix {
		// Deliberate docs-only shortcut: confirm every heavy lane was skipped
		// and never advance ci/green or clear an incident.
		var unexpected []string
		for _, lane := range ValidationLanes {
			res := in.LaneResults[lane]
			if res != "skipped" {
				unexpected = append(unexpected, fmt.Sprintf("%s=%s", lane, res))
			}
		}
		if len(unexpected) > 0 {
			return StatusDecision{}, fmt.Errorf("docs-only shortcut expected all lanes skipped, got %s", strings.Join(unexpected, ", "))
		}
		return StatusDecision{
			Action: StatusNoOp,
			Reason: fmt.Sprintf("docs-only shortcut at %s; ci/green remains at %s", shortSHA(head), shortSHA(in.VerifiedSHA)),
		}, nil
	}

	var failedLanes []string
	var canceledLanes []string
	var skippedLanes []string
	for _, lane := range ValidationLanes {
		res := in.LaneResults[lane]
		switch res {
		case "success":
		case "failure", "timed_out":
			failedLanes = append(failedLanes, lane)
		case conclusionCanceled:
			canceledLanes = append(canceledLanes, lane)
		default:
			skippedLanes = append(skippedLanes, fmt.Sprintf("%s=%s", lane, res))
		}
	}

	if len(failedLanes) > 0 {
		stale, err := isStatusFailureStale(in, head)
		if err != nil {
			return StatusDecision{}, fmt.Errorf("check stale failure: %w", err)
		}
		if stale {
			return StatusDecision{
				Action: StatusNoOp,
				Reason: fmt.Sprintf("failure at %s is superseded by newer verified pass", shortSHA(head)),
			}, nil
		}
		return StatusDecision{
			Action:      StatusRecordFailure,
			FailedLanes: failedLanes,
			Reason:      fmt.Sprintf("%d lane(s) failed at %s", len(failedLanes), shortSHA(head)),
		}, nil
	}

	if len(canceledLanes) > 0 {
		return StatusDecision{
			Action: StatusNoOp,
			Reason: fmt.Sprintf("run canceled (%s); no trunk-health mutation", strings.Join(canceledLanes, ", ")),
		}, nil
	}
	if len(skippedLanes) > 0 {
		return StatusDecision{}, fmt.Errorf("full matrix expected all lanes to run, got unexpected states: %s", strings.Join(skippedLanes, ", "))
	}

	// All configured lanes succeeded. Enforce strict monotonicity on ci/green.
	canClose := canCloseIncidentsOnPass(in, head)
	if in.VerifiedSHA == "" {
		return StatusDecision{
			Action:         StatusAdvanceAndClose,
			CreateVerified: true,
			CloseIncidents: canClose,
			Reason:         fmt.Sprintf("initial comprehensive pass at %s; creating ci/green", shortSHA(head)),
		}, nil
	}
	if strings.EqualFold(in.VerifiedSHA, head) {
		return StatusDecision{
			Action:         StatusAdvanceAndClose,
			CloseIncidents: canClose,
			Reason:         fmt.Sprintf("comprehensive pass matches existing ci/green %s", shortSHA(head)),
		}, nil
	}
	if in.Ancestry == nil {
		return StatusDecision{}, errors.New("ancestry oracle is required to check ci/green monotonicity")
	}
	isForward, err := in.Ancestry(in.VerifiedSHA, head)
	if err != nil {
		return StatusDecision{}, fmt.Errorf("check fast-forward ancestry %s -> %s: %w", shortSHA(in.VerifiedSHA), shortSHA(head), err)
	}
	if isForward {
		return StatusDecision{
			Action:          StatusAdvanceAndClose,
			AdvanceVerified: true,
			CloseIncidents:  canClose,
			Reason:          fmt.Sprintf("comprehensive pass fast-forwards ci/green from %s to %s", shortSHA(in.VerifiedSHA), shortSHA(head)),
		}, nil
	}
	isBackward, err := in.Ancestry(head, in.VerifiedSHA)
	if err != nil {
		return StatusDecision{}, fmt.Errorf("check backward ancestry %s -> %s: %w", shortSHA(head), shortSHA(in.VerifiedSHA), err)
	}
	if isBackward {
		return StatusDecision{
			Action: StatusNoOp,
			Reason: fmt.Sprintf("older commit %s succeeded after newer ci/green %s; keeping ci/green unchanged", shortSHA(head), shortSHA(in.VerifiedSHA)),
		}, nil
	}
	return StatusDecision{}, fmt.Errorf("commit %s and ci/green %s have diverged histories", shortSHA(head), shortSHA(in.VerifiedSHA))
}

func isStatusFailureStale(in StatusInput, head string) (bool, error) {
	if in.VerifiedSHA == "" {
		return false, nil
	}
	if !strings.EqualFold(head, in.VerifiedSHA) {
		return isStrictAncestor(head, in.VerifiedSHA, in.Ancestry)
	}
	// Failure at the same SHA as ci/green is NOT stale unless a strictly newer
	// authoritative comprehensive pass at the same SHA already completed with
	// proven attempt ordering.
	if in.CurrentRunID == 0 || in.RunsUnavailable {
		return false, nil
	}
	current := WorkflowRun{
		ID:           in.CurrentRunID,
		RunAttempt:   in.CurrentRunAttempt,
		CreatedAt:    in.CurrentRunCreatedAt,
		RunStartedAt: in.CurrentRunStartedAt,
	}
	for _, r := range sortedAuthoritativeRuns(in.Runs) {
		if r.Status == "completed" && r.Conclusion == "success" && r.ExecutedMatrix && r.MatrixAllSucceeded && strings.EqualFold(effectiveRunSHA(r), head) && provenNewerComprehensivePass(r, current) {
			return true, nil
		}
	}
	return false, nil
}

func canCloseIncidentsOnPass(in StatusInput, head string) bool {
	if len(in.OpenIncidents) == 0 {
		return false
	}
	if in.RunsUnavailable {
		return false
	}
	// If the current run is at main tip, check only whether a strictly newer
	// run at head already failed (e.g. out-of-order completion of an older pass).
	if in.MainSHA != "" && strings.EqualFold(head, in.MainSHA) {
		if in.CurrentRunID > 0 {
			current := WorkflowRun{
				ID:               in.CurrentRunID,
				RunAttempt:       in.CurrentRunAttempt,
				CreatedAt:        in.CurrentRunCreatedAt,
				RunStartedAt:     in.CurrentRunStartedAt,
				MinLaneStartedAt: in.CurrentMinLaneStartedAt,
			}
			for _, r := range sortedAuthoritativeRuns(in.Runs) {
				if r.Status == "completed" && (isFailureConclusion(r.Conclusion) || r.AnyLaneFailed) && strings.EqualFold(effectiveRunSHA(r), head) && !provenNewerComprehensivePass(current, r) {
					return false
				}
			}
		}
		return true
	}
	// Behind main tip: include the current comprehensive pass when evaluating
	// whether any descendant or newer same-SHA failure remains unresolved.
	runs := append([]WorkflowRun(nil), in.Runs...)
	if in.CurrentRunID > 0 {
		runs = append(runs, WorkflowRun{
			ID:                 in.CurrentRunID,
			RunAttempt:         in.CurrentRunAttempt,
			HeadSHA:            head,
			Status:             "completed",
			Conclusion:         "success",
			CreatedAt:          in.CurrentRunCreatedAt,
			RunStartedAt:       in.CurrentRunStartedAt,
			MinLaneStartedAt:   in.CurrentMinLaneStartedAt,
			Authoritative:      true,
			ExecutedMatrix:     true,
			MatrixAllSucceeded: true,
		})
	}
	return !hasNewerUnresolvedFailure(runs, head, in.MainSHA, in.Ancestry)
}

// HealthInput holds the live repository and workflow facts for EvaluateHealth.
type HealthInput struct {
	MainSHA                  string
	MainHeadCommitTime       time.Time
	VerifiedSHA              string
	VerifiedIsAncestorOfMain bool
	DocsOnlySinceVerified    bool
	UnverifiedCommits        int
	Runs                     []WorkflowRun
	OpenIncidents            []IncidentSummary
	Ancestry                 AncestryFunc
	Now                      time.Time
	RegistrationGrace        time.Duration
}

// HealthReport is the machine-readable JSON output emitted by `main-ci health`.
type HealthReport struct {
	RecoveryKey        string           `json:"recovery_key,omitempty"`
	State              HealthState      `json:"state"`
	Reason             string           `json:"reason"`
	MainSHA            string           `json:"main_sha"`
	VerifiedSHA        string           `json:"verified_sha"`
	AuthoritativeRunID int64            `json:"authoritative_run_id"`
	UnverifiedCommits  int              `json:"unverified_commits"`
	Incident           *IncidentSummary `json:"incident"`
}

// One checkpoint decision for publishing, admission and automatic releases.
// The publisher is still running. Readers additionally need a validated receipt.
// Rank attempts before inspecting their results. No caller can search backwards
// for a pass when the winner is absent, ambiguous, cancelled or incomplete.
type checkpointEvidence struct {
	run      WorkflowRun
	selected bool
	verified bool
}

func assessCheckpoint(runs []WorkflowRun, sha string) checkpointEvidence {
	var best WorkflowRun
	for _, r := range runs {
		if r.Authoritative && r.HeadSHA == sha && (best.ID == 0 || provenNewerRunAttempt(r, best)) {
			best = r
		}
	}
	if best.ID == 0 {
		return checkpointEvidence{}
	}
	for _, r := range runs {
		if !r.Authoritative || r.HeadSHA != sha || r.ID == best.ID && r.RunAttempt == best.RunAttempt {
			continue
		}
		if !provenNewerRunAttempt(best, r) {
			return checkpointEvidence{}
		}
	}
	return checkpointEvidence{run: best, selected: true, verified: isFreshCompletedHealthyComprehensive(best) && best.ReportStatusConclusion == "success" && !best.AnyLaneFailed}
}

// Activity can identify a candidate, but only this decision issues a key.
// Errors, incomplete receipts and conflicting evidence have no candidate.
type recoveryKind uint8

const (
	recoveryNone recoveryKind = iota
	recoveryAbsence
	recoveryCancellation
	recoveryFailure
	recoveryIncident
)

type recoveryEvidence struct {
	kind    recoveryKind
	failure WorkflowRun
}

func (e recoveryEvidence) key(in HealthInput, report HealthReport, checkpoint checkpointEvidence) string {
	if e.kind == recoveryNone {
		return ""
	}
	incident := report.Incident
	if incident != nil && (len(in.OpenIncidents) != 1 || !incident.valid()) {
		return ""
	}
	switch e.kind {
	case recoveryAbsence, recoveryCancellation:
		if report.State != HealthUnknown || incident != nil || report.VerifiedSHA == "" {
			return ""
		}
		runs := sortedAuthoritativeRuns(in.Runs)
		if report.VerifiedSHA != report.MainSHA && !checkpoint.verified && len(runsForSHA(runs, report.VerifiedSHA)) != 0 {
			return ""
		}
		tip := assessCheckpoint(runs, report.MainSHA)
		if e.kind == recoveryAbsence {
			if len(runsForSHA(runs, report.MainSHA)) != 0 {
				return ""
			}
		} else if !tip.selected || tip.run.Status != "completed" || tip.run.Conclusion != conclusionCanceled || tip.run.AnyLaneFailed {
			return ""
		}
		return "unknown"
	case recoveryFailure:
		failed := e.failure
		selected := assessCheckpoint(in.Runs, failed.HeadSHA)
		if report.State != HealthRed || !selected.selected || selected.run.ID != failed.ID || selected.run.RunAttempt != failed.RunAttempt {
			return ""
		}
		if incident != nil && (incident.FailedSHA != failed.HeadSHA || incident.RunID != failed.ID || incident.Attempt != failed.RunAttempt) {
			return ""
		}
		return failed.HeadSHA
	case recoveryIncident:
		if report.State != HealthRed || incident == nil || in.Ancestry == nil {
			return ""
		}
		// With expired history, never override a conflicting retained identity.
		for _, r := range in.Runs {
			if r.ID == incident.RunID || (r.Authoritative && r.HeadSHA == incident.FailedSHA) {
				return ""
			}
		}
		onBranch, err := in.Ancestry(incident.FailedSHA, report.MainSHA)
		if err != nil || !onBranch {
			return ""
		}
		if report.VerifiedSHA != "" {
			inRange, err := in.Ancestry(report.VerifiedSHA, incident.FailedSHA)
			if err != nil || !inRange {
				return ""
			}
		}
		return incident.FailedSHA
	}
	return ""
}

// EvaluateHealth resolves trunk health from commit ancestry, authoritative run
// outcomes, reporter integrity, registration grace, and open incidents.
func EvaluateHealth(in HealthInput) HealthReport {
	checkpoint := assessCheckpoint(in.Runs, in.VerifiedSHA)
	var recovery recoveryEvidence
	report := evaluateActivity(in, checkpoint, &recovery)
	report.RecoveryKey = recovery.key(in, report, checkpoint)
	if (report.State == HealthGreen || report.State == HealthPending) && !checkpoint.verified {
		report.State = HealthUnknown
		report.Reason = "cannot establish a unique complete receipt at ci/green"
	}
	return report
}

func evaluateActivity(in HealthInput, checkpoint checkpointEvidence, recovery *recoveryEvidence) HealthReport {
	grace := in.RegistrationGrace
	if grace <= 0 {
		grace = DefaultRegistrationGrace
	}
	now := in.Now
	if now.IsZero() {
		now = time.Now().UTC()
	}

	var firstIncident *IncidentSummary
	if len(in.OpenIncidents) > 0 {
		inc := in.OpenIncidents[0]
		firstIncident = &inc
	}

	report := HealthReport{
		State:             HealthUnknown,
		MainSHA:           strings.ToLower(strings.TrimSpace(in.MainSHA)),
		VerifiedSHA:       strings.ToLower(strings.TrimSpace(in.VerifiedSHA)),
		UnverifiedCommits: in.UnverifiedCommits,
		Incident:          firstIncident,
	}

	if !hex40Pattern.MatchString(report.MainSHA) {
		report.Reason = fmt.Sprintf("invalid main SHA %q", in.MainSHA)
		return report
	}
	if report.VerifiedSHA != "" && !hex40Pattern.MatchString(report.VerifiedSHA) {
		report.Reason = fmt.Sprintf("invalid ci/green SHA %q", in.VerifiedSHA)
		return report
	}
	if report.VerifiedSHA != "" && !in.VerifiedIsAncestorOfMain {
		report.Reason = fmt.Sprintf("ci/green %s is not an ancestor of main %s", shortSHA(report.VerifiedSHA), shortSHA(report.MainSHA))
		return report
	}

	authRuns := sortedAuthoritativeRuns(in.Runs)

	// 1. Check reporter integrity on runs covering ci/green or newer commits.
	// A prior report-status failure at commit X is reconciled once a strictly
	// newer authoritative run at X or a descendant of X completes with a healthy
	// report-status conclusion.
	for _, r := range authRuns {
		if r.Status != "completed" || r.ReportStatusConclusion == "" || r.ReportStatusConclusion == "success" || r.ReportStatusConclusion == "skipped" {
			continue
		}
		if r.ReportStatusConclusion == conclusionCanceled && r.Conclusion == conclusionCanceled {
			continue
		}
		if report.VerifiedSHA != "" && strings.EqualFold(report.VerifiedSHA, report.MainSHA) && !strings.EqualFold(r.HeadSHA, report.VerifiedSHA) {
			continue
		}
		coversVerifiedOrNewer, err := isAtOrAfterVerified(r.HeadSHA, report.VerifiedSHA, in.Ancestry)
		if err != nil {
			report.AuthoritativeRunID = r.ID
			report.Reason = fmt.Sprintf("ancestry check failed while checking reporter state for run %d: %v", r.ID, err)
			return report
		}
		if !coversVerifiedOrNewer {
			continue
		}
		reconciled, err := isReporterFailureReconciled(r, authRuns, in.Ancestry)
		if err != nil {
			report.AuthoritativeRunID = r.ID
			report.Reason = fmt.Sprintf("ancestry check failed while reconciling reporter state for run %d: %v", r.ID, err)
			return report
		}
		if reconciled {
			continue
		}
		report.AuthoritativeRunID = r.ID
		report.State = HealthUnknown
		report.Reason = fmt.Sprintf("report-status concluded %q on authoritative run %d (%s); reporting state inconsistent until reconciled", r.ReportStatusConclusion, r.ID, shortSHA(r.HeadSHA))
		return report
	}

	// 2. Check for a completed comprehensive pass strictly ahead of ci/green
	// (indicates ci/green failed to advance or diverged from workflow evidence).
	if report.VerifiedSHA != "" && !strings.EqualFold(report.VerifiedSHA, report.MainSHA) {
		for _, r := range authRuns {
			if r.Status == "completed" && r.Conclusion == "success" && r.ExecutedMatrix && r.MatrixAllSucceeded && !strings.EqualFold(r.HeadSHA, report.VerifiedSHA) {
				isForward, err := in.Ancestry(report.VerifiedSHA, r.HeadSHA)
				if err != nil {
					report.AuthoritativeRunID = r.ID
					report.Reason = fmt.Sprintf("ancestry check failed for passing run %d: %v", r.ID, err)
					return report
				}
				if isForward {
					report.AuthoritativeRunID = r.ID
					report.State = HealthUnknown
					report.Reason = fmt.Sprintf("authoritative run %d passed at %s ahead of ci/green %s; reporting state inconsistent", r.ID, shortSHA(r.HeadSHA), shortSHA(report.VerifiedSHA))
					return report
				}
			}
		}
	}

	// 3. Unresolved failures after ci/green (by ancestry, not wall-clock order).
	unresolved, err := findUnresolvedFailures(authRuns, report.VerifiedSHA, report.MainSHA, in.Ancestry)
	if err != nil {
		report.State = HealthUnknown
		report.Reason = fmt.Sprintf("failed to evaluate prior failures: %v", err)
		return report
	}
	if len(unresolved) > 0 {
		latest := unresolved[0]
		report.AuthoritativeRunID = latest.ID
		report.State = HealthRed
		*recovery = recoveryEvidence{kind: recoveryFailure, failure: latest}
		report.Reason = fmt.Sprintf("unresolved authoritative failure on run %d at %s", latest.ID, shortSHA(latest.HeadSHA))
		return report
	}

	// 4. Open ci:main-red incident keeps trunk red even if old run history aged out.
	if firstIncident != nil {
		report.State = HealthRed
		recovery.kind = recoveryIncident
		if latest := latestRunForSHA(authRuns, report.MainSHA); latest != nil {
			report.AuthoritativeRunID = latest.ID
		}
		report.Reason = fmt.Sprintf("open ci:main-red incident #%d (%s)", firstIncident.Number, firstIncident.Title)
		return report
	}

	// 5. Missing ci/green before initial verified commit: fail closed to unknown.
	if report.VerifiedSHA == "" {
		if latest := latestRunForSHA(authRuns, report.MainSHA); latest != nil {
			report.AuthoritativeRunID = latest.ID
			report.Reason = fmt.Sprintf("no ci/green ref yet (latest run %d is %s)", latest.ID, runPhase(latest))
		} else {
			report.Reason = "no ci/green ref and no authoritative main-ci run found"
		}
		report.State = HealthUnknown
		return report
	}

	// 6. Inspect authoritative runs at main HEAD before taking any green
	// shortcut. Require proven attempt-ordering evidence that every completed
	// cancellation was replaced by a strictly newer active or successful run
	//, returning unknown when ordering is ambiguous.
	headRuns := runsForSHA(authRuns, report.MainSHA)
	if len(headRuns) > 0 {
		exactVerified := strings.EqualFold(report.MainSHA, report.VerifiedSHA)
		for _, c := range headRuns {
			if c.Status != "completed" || c.Conclusion != conclusionCanceled {
				continue
			}
			replaced := false
			for _, r := range headRuns {
				if !provenNewerRunAttempt(r, c) {
					continue
				}
				if isActiveStatus(r.Status) {
					replaced = true
					break
				}
				if r.Status == "completed" && r.Conclusion == "success" && (!exactVerified || (r.ExecutedMatrix && r.MatrixAllSucceeded)) {
					replaced = true
					break
				}
			}
			if !replaced {
				report.AuthoritativeRunID = c.ID
				if exactVerified {
					report.UnverifiedCommits = 0
				}
				report.State = HealthUnknown
				recovery.kind = recoveryCancellation
				report.Reason = fmt.Sprintf("authoritative run %d for main %s was canceled without a provably newer replacement", c.ID, shortSHA(report.MainSHA))
				return report
			}
		}
		for _, a := range headRuns {
			if !isActiveStatus(a.Status) {
				continue
			}
			superseded := false
			for _, s := range headRuns {
				if s.Status == "completed" && s.Conclusion == "success" && provenNewerRunAttempt(s, a) {
					superseded = true
					break
				}
			}
			if !superseded {
				report.AuthoritativeRunID = a.ID
				if exactVerified {
					report.UnverifiedCommits = 0
				}
				report.State = HealthPending
				report.Reason = fmt.Sprintf("authoritative run %d is %s for main %s", a.ID, a.Status, shortSHA(report.MainSHA))
				return report
			}
		}
	}

	// 7. Exact match: main == ci/green (with no unresolved failure, open
	// incident, active replacement, or unreplaced cancellation at main).
	if len(headRuns) > 0 && strings.EqualFold(report.MainSHA, report.VerifiedSHA) {
		report.UnverifiedCommits = 0
		report.AuthoritativeRunID = checkpoint.run.ID
		report.State = HealthGreen
		report.Reason = fmt.Sprintf("main %s matches verified ci/green", shortSHA(report.MainSHA))
		return report
	}

	// 8. main is ahead of ci/green. Docs-only changes since ci/green become
	// green only when a completed successful authoritative run exists at main
	// (with every cancellation already proven replaced above).
	if in.DocsOnlySinceVerified {
		if tip := assessCheckpoint(headRuns, report.MainSHA); tip.selected {
			r := tip.run
			if r.DocsConfirmed && !r.AnyLaneFailed && r.Status == "completed" && r.Conclusion == "success" && r.ReportStatusConclusion == "success" {
				report.AuthoritativeRunID = r.ID
				report.State = HealthGreen
				report.Reason = fmt.Sprintf("docs-only changes since ci/green %s verified by run %d", shortSHA(report.VerifiedSHA), r.ID)
				return report
			}
		}
	}

	if len(headRuns) > 0 {
		latest := headRuns[0]
		report.AuthoritativeRunID = latest.ID
		report.State = HealthUnknown
		report.Reason = fmt.Sprintf("authoritative run %d for main %s ended with %s without advancing ci/green", latest.ID, shortSHA(report.MainSHA), runPhase(&latest))
		return report
	}

	// No run registered for main HEAD yet. Allow a bounded nonnegative
	// registration grace window right after push; future or expired timestamps
	// fail closed to unknown.
	if !in.MainHeadCommitTime.IsZero() {
		age := now.Sub(in.MainHeadCommitTime)
		if age >= 0 && age <= grace {
			if active := latestActiveRun(authRuns); active != nil {
				report.AuthoritativeRunID = active.ID
			}
			report.State = HealthPending
			report.Reason = fmt.Sprintf("main %s pushed within %s registration grace; awaiting workflow registration", shortSHA(report.MainSHA), grace)
			return report
		}
	}

	if active := latestActiveRun(authRuns); active != nil {
		report.AuthoritativeRunID = active.ID
	}
	report.State = HealthUnknown
	if !in.MainHeadCommitTime.IsZero() && now.Sub(in.MainHeadCommitTime) > grace {
		recovery.kind = recoveryAbsence
	}
	report.Reason = fmt.Sprintf("no authoritative main-ci run registered for main %s beyond %s grace", shortSHA(report.MainSHA), grace)
	return report
}

func isReporterFailureReconciled(failedRun WorkflowRun, authRuns []WorkflowRun, ancestry AncestryFunc) (bool, error) {
	for _, newer := range authRuns {
		if newer.Status != "completed" || newer.ReportStatusConclusion != "success" {
			continue
		}
		if !provenNewerRunAttempt(newer, failedRun) {
			continue
		}
		if strings.EqualFold(failedRun.HeadSHA, newer.HeadSHA) {
			return true, nil
		}
		if ancestry == nil {
			return false, errors.New("ancestry oracle is required to reconcile reporter failure")
		}
		covers, err := isStrictAncestor(failedRun.HeadSHA, newer.HeadSHA, ancestry)
		if err != nil {
			return false, err
		}
		if covers {
			return true, nil
		}
	}
	return false, nil
}

// ExactReleaseInput holds inputs to verify that a specific immutable commit has
// completed full validation for release qualification.
type ExactReleaseInput struct {
	TargetSHA              string
	MainSHA                string
	TargetIsAncestorOfMain bool
	Runs                   []WorkflowRun
}

// ExactReleaseReport is the JSON output for `main-ci health --exact <sha>`.
type ExactReleaseReport struct {
	RunAttempt int           `json:"run_attempt,omitempty"`
	Qualified  bool          `json:"qualified"`
	TargetSHA  string        `json:"target_sha"`
	MainSHA    string        `json:"main_sha"`
	RunID      int64         `json:"run_id"`
	RunURL     string        `json:"run_url,omitempty"`
	Mode       ExecutionMode `json:"mode,omitempty"`
	Reason     string        `json:"reason"`
}

// EvaluateExactRelease verifies that TargetSHA is an ancestor of main and has a
// completed passing main-ci.yml run that actually executed all configured lanes at
// TargetSHA (either continuous on main or explicit release-verify).
//
// Policy: release qualification conservatively requires overall
// workflow Conclusion == "success" in addition to ExecutedMatrix &&
// MatrixAllSucceeded, so an authoritative run whose report-status job failed
// does not qualify a release. Explicit release-verify runs skip report-status
// and conclude "success" once classify and all configured lanes pass.
func EvaluateExactRelease(in ExactReleaseInput) ExactReleaseReport {
	target := strings.ToLower(strings.TrimSpace(in.TargetSHA))
	mainSHA := strings.ToLower(strings.TrimSpace(in.MainSHA))
	rep := ExactReleaseReport{
		TargetSHA: target,
		MainSHA:   mainSHA,
	}
	if !hex40Pattern.MatchString(target) {
		rep.Reason = fmt.Sprintf("target %q is not a 40-character hex SHA", in.TargetSHA)
		return rep
	}
	if !in.TargetIsAncestorOfMain {
		rep.Reason = fmt.Sprintf("target commit %s is not an ancestor of main %s", shortSHA(target), shortSHA(mainSHA))
		return rep
	}

	checkpoint := assessCheckpoint(in.Runs, target)
	if checkpoint.verified {
		r := checkpoint.run
		rep.Qualified = true
		rep.RunID = r.ID
		rep.RunAttempt = r.RunAttempt
		rep.RunURL = r.URL
		rep.Mode = ModeContinuous
		rep.Reason = fmt.Sprintf("qualified by continuous main-ci run %d (all configured lanes passed)", r.ID)
		return rep
	}
	// Explicit verification has a separate identity. Managed deployments
	// obtain that evidence from verify-ci.yml via verifyDispatch.
	runs := append([]WorkflowRun(nil), in.Runs...)
	sortRunsNewestFirst(runs)
	for _, r := range runs {
		if r.Status != "completed" || r.Conclusion != "success" || !r.ExecutedMatrix || !r.MatrixAllSucceeded {
			continue
		}
		if r.IsReleaseVerify && strings.EqualFold(r.VerifiedTargetSHA, target) {
			rep.Qualified = true
			rep.RunID = r.ID
			rep.RunAttempt = r.RunAttempt
			rep.RunURL = r.URL
			rep.Mode = ModeReleaseVerify
			rep.Reason = fmt.Sprintf("qualified by release-verify run %d (all configured lanes passed)", r.ID)
			return rep
		}
	}

	rep.Reason = fmt.Sprintf("no completed full-lane passing main-ci run found for exact commit %s", shortSHA(target))
	return rep
}

func findUnresolvedFailures(runs []WorkflowRun, verifiedSHA, mainSHA string, ancestry AncestryFunc) ([]WorkflowRun, error) {
	auth := sortedAuthoritativeRuns(runs)
	var unresolved []WorkflowRun
	for _, r := range auth {
		if !r.AnyLaneFailed && (r.Status != "completed" || !isFailureConclusion(r.Conclusion)) {
			continue
		}
		runSHA := effectiveRunSHA(r)
		// When main == ci/green, any commit other than ci/green is either a
		// strict ancestor (stale) or off main; avoid unnecessary Compare calls.
		if verifiedSHA != "" && mainSHA != "" && strings.EqualFold(verifiedSHA, mainSHA) && !strings.EqualFold(runSHA, verifiedSHA) {
			continue
		}
		if mainSHA != "" && ancestry != nil {
			onMain, err := ancestry(runSHA, mainSHA)
			if err != nil {
				return nil, fmt.Errorf("ancestry %s -> %s: %w", shortSHA(runSHA), shortSHA(mainSHA), err)
			}
			if !onMain {
				continue
			}
		}
		if verifiedSHA != "" {
			if !strings.EqualFold(runSHA, verifiedSHA) {
				stale, err := isStrictAncestor(runSHA, verifiedSHA, ancestry)
				if err != nil {
					return nil, err
				}
				if stale {
					continue
				}
			} else {
				// Equal to ci/green: stale ONLY if a strictly newer authoritative
				// comprehensive pass at the same SHA succeeded after this failure
				// with proven attempt ordering (never inferring retry order from
				// original workflow ID/CreatedAt when RunStartedAt is absent).
				recovered := false
				for _, candidate := range auth {
					if candidate.Status == "completed" && candidate.Conclusion == "success" && candidate.ExecutedMatrix && candidate.MatrixAllSucceeded && strings.EqualFold(effectiveRunSHA(candidate), runSHA) && provenNewerComprehensivePass(candidate, r) {
						recovered = true
						break
					}
				}
				if recovered {
					continue
				}
			}
		}
		unresolved = append(unresolved, r)
	}
	return unresolved, nil
}

func isStrictAncestor(ancestor, descendant string, ancestry AncestryFunc) (bool, error) {
	if ancestor == "" || descendant == "" {
		return false, nil
	}
	if strings.EqualFold(ancestor, descendant) {
		return false, nil
	}
	if ancestry == nil {
		return false, errors.New("ancestry oracle is required when comparing distinct commits")
	}
	return ancestry(ancestor, descendant)
}

func hasNewerUnresolvedFailure(runs []WorkflowRun, newVerifiedSHA, mainSHA string, ancestry AncestryFunc) bool {
	unresolved, err := findUnresolvedFailures(runs, newVerifiedSHA, mainSHA, ancestry)
	if err != nil {
		return true
	}
	return len(unresolved) > 0
}

func isAtOrAfterVerified(sha, verifiedSHA string, ancestry AncestryFunc) (bool, error) {
	if verifiedSHA == "" {
		return true, nil
	}
	if strings.EqualFold(sha, verifiedSHA) {
		return true, nil
	}
	if ancestry == nil {
		return false, errors.New("ancestry oracle is required when ci/green is present")
	}
	return ancestry(verifiedSHA, sha)
}

func isFailureConclusion(conclusion string) bool {
	return slices.Contains([]string{"failure", "timed_out", "action_required", "startup_failure"}, conclusion)
}

func isActiveStatus(status string) bool {
	return slices.Contains([]string{"queued", "in_progress", "waiting", "requested", "pending"}, status)
}

func sortedAuthoritativeRuns(runs []WorkflowRun) []WorkflowRun {
	var out []WorkflowRun
	for _, r := range runs {
		if r.Authoritative {
			out = append(out, r)
		}
	}
	sortRunsNewestFirst(out)
	return out
}

func runAttemptTime(r WorkflowRun) time.Time {
	if !r.RunStartedAt.IsZero() {
		return r.RunStartedAt
	}
	return r.CreatedAt
}

// Within one run, attempts are monotonic. Across runs, compare actual
// start times. Creation time can order initial runs but cannot date a retry.
func provenNewerRunAttempt(a, b WorkflowRun) bool {
	if a.ID != 0 && a.ID == b.ID {
		return a.RunAttempt > b.RunAttempt
	}
	if !a.RunStartedAt.IsZero() && !b.RunStartedAt.IsZero() {
		return a.RunStartedAt.After(b.RunStartedAt)
	}
	// Even a retry of a run created later than an untimed initial run
	// cannot predate that original. A competing retry still needs timing.
	return b.RunAttempt <= 1 && !b.CreatedAt.IsZero() && a.CreatedAt.After(b.CreatedAt)
}

// provenNewerComprehensivePass reports whether a completed comprehensive pass
// provably supersedes fail. Same-ID retries preserve monotonic RunAttempt
// ordering. Across different run IDs, both attempts must satisfy
// provenNewerRunAttempt using their genuine workflow RunStartedAt, AND if pass
// is a retry (RunAttempt > 1), all configured validation lanes must have freshly
// started at or after pass.RunStartedAt so partial or untimed retries cannot
// clear an intervening failure from another run.
func provenNewerComprehensivePass(pass, fail WorkflowRun) bool {
	if pass.ID != 0 && fail.ID != 0 && pass.ID == fail.ID {
		return pass.RunAttempt > fail.RunAttempt
	}
	if !provenNewerRunAttempt(pass, fail) {
		return false
	}
	if pass.RunAttempt > 1 {
		if pass.MinLaneStartedAt.IsZero() || pass.RunStartedAt.IsZero() {
			return false
		}
		if pass.MinLaneStartedAt.Before(pass.RunStartedAt) {
			return false
		}
	}
	return true
}

// needsDisplacedMainRecovery reports whether live main (distinct from the
// currently reporting headSHA) has a completed canceled authoritative run with
// no proven newer active or non-canceled authoritative replacement.
func needsDisplacedMainRecovery(runs []WorkflowRun, headSHA, mainSHA string) bool {
	if mainSHA == "" || strings.EqualFold(headSHA, mainSHA) {
		return false
	}
	mainRuns := runsForSHA(sortedAuthoritativeRuns(runs), mainSHA)
	for _, r := range mainRuns {
		if r.Status != "completed" || r.Conclusion != conclusionCanceled {
			continue
		}
		replaced := false
		for _, other := range mainRuns {
			if other.ID == r.ID && other.RunAttempt == r.RunAttempt {
				continue
			}
			if (isActiveStatus(other.Status) || (other.Status == "completed" && other.Conclusion != conclusionCanceled)) && provenNewerRunAttempt(other, r) {
				replaced = true
				break
			}
		}
		if !replaced {
			return true
		}
	}
	return false
}

func isNewerRunAttempt(a, b WorkflowRun) bool {
	if a.ID != 0 && b.ID != 0 && a.ID == b.ID {
		return a.RunAttempt > b.RunAttempt
	}
	ta, tb := runAttemptTime(a), runAttemptTime(b)
	if !ta.IsZero() && !tb.IsZero() && !ta.Equal(tb) {
		return ta.After(tb)
	}
	if a.ID != b.ID {
		return a.ID > b.ID
	}
	return a.RunAttempt > b.RunAttempt
}

func sortRunsNewestFirst(runs []WorkflowRun) {
	sort.SliceStable(runs, func(i, j int) bool {
		return isNewerRunAttempt(runs[i], runs[j])
	})
}

func effectiveRunSHA(r WorkflowRun) string {
	if r.Authoritative && hex40Pattern.MatchString(strings.ToLower(strings.TrimSpace(r.VerifiedTargetSHA))) {
		return strings.ToLower(strings.TrimSpace(r.VerifiedTargetSHA))
	}
	return strings.ToLower(strings.TrimSpace(r.HeadSHA))
}

func runsForSHA(runs []WorkflowRun, sha string) []WorkflowRun {
	var out []WorkflowRun
	for _, r := range runs {
		if strings.EqualFold(r.HeadSHA, sha) || strings.EqualFold(effectiveRunSHA(r), sha) {
			out = append(out, r)
		}
	}
	return out
}

func latestRunForSHA(runs []WorkflowRun, sha string) *WorkflowRun {
	for i := range runs {
		if strings.EqualFold(runs[i].HeadSHA, sha) || strings.EqualFold(effectiveRunSHA(runs[i]), sha) {
			return &runs[i]
		}
	}
	return nil
}

func latestActiveRun(runs []WorkflowRun) *WorkflowRun {
	for i := range runs {
		if isActiveStatus(runs[i].Status) {
			return &runs[i]
		}
	}
	return nil
}

func runPhase(r *WorkflowRun) string {
	if r.Status == "completed" && r.Conclusion != "" {
		return r.Conclusion
	}
	return r.Status
}

func shortSHA(sha string) string {
	if len(sha) > 12 {
		return sha[:12]
	}
	return sha
}
