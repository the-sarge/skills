package main

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"os"
	"os/exec"
	"regexp"
	"strconv"
	"strings"
	"time"
)

const (
	mainCIWorkflowFile = "main-ci.yml"
	verifiedBranchName = "ci/green"
	incidentLabel      = "ci:main-red"
	incidentTitle      = "Post-merge main-ci is red"
	incidentMarker     = "<!-- main-ci-incident %s %d %d -->"
)

// Empty unless the adopting repository explicitly enables a docs-only shortcut.
var DefaultDocsGlobs []string

// Workflow and job records must agree about whether execution is final.
func consistentResult(status, conclusion string) bool {
	if isActiveStatus(status) {
		return conclusion == ""
	}
	if status != "completed" {
		return false
	}
	switch conclusion {
	case "success", "failure", "cancelled", "skipped", "timed_out", "action_required", "startup_failure", "neutral", "stale":
		return true
	}
	return false
}

// RunListOptions bounds paginated workflow-run retrieval while failing closed
// if history is truncated at defaultMaxRunPages without StopEarly triggering.
type RunListOptions struct {
	HeadSHA    string // fetch every competing run for a single checkpoint
	Checkpoint string // allow migration only behind this verified boundary
	// StopEarly, when non-nil, is called after each page with the page's runs
	// and whether GitHub advertised a next page; returning true stops pagination
	// immediately without relying on Git commit timestamps.
	StopEarly func(page []rawWorkflowRun, hasNext bool) (bool, error)
}

const (
	defaultRunPageSize = 100
	defaultMaxRunPages = 10
)

// GitHubClient abstracts GitHub REST/CLI calls for hermetic testing.
type GitHubClient interface {
	GetRefSHA(ctx context.Context, branch string) (string, bool, error)
	CreateRef(ctx context.Context, branch, sha string) error
	UpdateRefFastForward(ctx context.Context, branch, sha string) (nonFastForward bool, err error)
	GetCommitTime(ctx context.Context, sha string) (time.Time, error)
	Compare(ctx context.Context, base, head string) (CompareResult, error)
	ListWorkflowRuns(ctx context.Context, workflowFile string, opts RunListOptions) ([]rawWorkflowRun, error)
	GetWorkflowRunAttempt(ctx context.Context, runID int64, attempt int) (rawWorkflowRun, error)
	ListRunJobs(ctx context.Context, runID int64, attempt int) ([]rawJob, error)
	ListOpenIncidents(ctx context.Context, label string) ([]IncidentSummary, error)
	CreateIncident(ctx context.Context, title, body, label string) (IncidentSummary, error)
	UpdateIncident(ctx context.Context, number int, body string) error
	CloseIncident(ctx context.Context, number int, comment string) error
	DispatchMainCI(ctx context.Context, ref string) error
}

// CompareResult summarizes GitHub's compare API response.
type CompareResult struct {
	Status       string // identical, ahead, behind, diverged
	AheadBy      int
	TotalCommits int
	Commits      []string // lowercased SHAs in base..head (complete when !Truncated)
	Files        []string // includes both filename and previous_filename on renames
	Truncated    bool
}

type rawWorkflowRun struct {
	Path         string    `json:"path"`
	ID           int64     `json:"id"`
	RunAttempt   int       `json:"run_attempt"`
	Name         string    `json:"name"`
	DisplayTitle string    `json:"display_title"`
	HeadSHA      string    `json:"head_sha"`
	HeadBranch   string    `json:"head_branch"`
	Event        string    `json:"event"`
	Status       string    `json:"status"`
	Conclusion   string    `json:"conclusion"`
	CreatedAt    time.Time `json:"created_at"`
	RunStartedAt time.Time `json:"run_started_at"`
	HTMLURL      string    `json:"html_url"`
}

type rawStep struct {
	Name       string `json:"name"`
	Conclusion string `json:"conclusion"`
}
type rawJob struct {
	RunID      int64     `json:"run_id"`
	RunAttempt int       `json:"run_attempt"`
	HeadSHA    string    `json:"head_sha"`
	Steps      []rawStep `json:"steps"`
	Name       string    `json:"name"`
	Status     string    `json:"status"`
	Conclusion string    `json:"conclusion"`
	StartedAt  time.Time `json:"started_at"`
}

func validateManagedIdentity(r rawWorkflowRun) error {
	if r.HeadBranch != defaultBranch {
		return nil
	}
	if (r.Event != "push" && r.Event != "workflow_dispatch") || r.DisplayTitle != "main-ci / continuous / "+r.HeadSHA {
		return errors.New("unrecognized default-branch main-ci run")
	}
	return nil
}

// parseRunTitle extracts execution mode and target SHA from main-ci.yml's
// run-name convention while strictly requiring exact HeadBranch == defaultBranch and
// matching GitHub event so unmerged branches, case-variant refs, or malformed
// release dispatches cannot forge trunk health or release evidence.
func parseRunTitle(run rawWorkflowRun) (authoritative bool, isReleaseVerify bool, targetSHA string) {
	if run.HeadBranch != defaultBranch {
		return false, false, ""
	}
	for _, title := range []string{run.DisplayTitle, run.Name} {
		// Match mode prefixes BEFORE trimming trailing whitespace so a rejected
		// whitespace release_commit ("main-ci / release-verify /   ") never
		// falls through to authoritative continuous history.
		if rest, ok := strings.CutPrefix(title, "main-ci / release-verify /"); ok {
			if run.Event != "workflow_dispatch" {
				return false, false, ""
			}
			sha := strings.ToLower(strings.TrimSpace(rest))
			if hex40Pattern.MatchString(sha) {
				return false, true, sha
			}
			return false, false, ""
		}
		if strings.HasPrefix(title, "main-ci / continuous / ") {
			if run.Event == "push" || run.Event == "workflow_dispatch" {
				return true, false, strings.ToLower(run.HeadSHA)
			}
			return false, false, ""
		}
		if strings.HasPrefix(title, "main-ci / diagnostic /") {
			return false, false, ""
		}
	}
	// Only push on main may default to authoritative without an explicit
	// continuous title; manual workflow_dispatch runs require the explicit
	// "main-ci / continuous / " identity.
	if run.Event == "push" {
		return true, false, strings.ToLower(run.HeadSHA)
	}
	return false, false, ""
}

// rawToWorkflowRun is the single mapper from GitHub API runs to domain runs.
func rawToWorkflowRun(raw rawWorkflowRun) WorkflowRun {
	auth, relVerify, targetSHA := parseRunTitle(raw)
	attempt := raw.RunAttempt
	if attempt <= 0 {
		attempt = 1
	}
	return WorkflowRun{
		ID:                raw.ID,
		RunAttempt:        attempt,
		HeadSHA:           strings.ToLower(raw.HeadSHA),
		Status:            raw.Status,
		Conclusion:        raw.Conclusion,
		CreatedAt:         raw.CreatedAt,
		RunStartedAt:      raw.RunStartedAt,
		URL:               raw.HTMLURL,
		Authoritative:     auth,
		IsReleaseVerify:   relVerify,
		VerifiedTargetSHA: targetSHA,
	}
}

func normalizeJobName(name string) string {
	// Reusable-workflow jobs appear as "<caller> / <job>" in GitHub Actions;
	// normalize to the trailing job name so both direct and reusable workflow
	// layouts share the exact same lane and reporter checks.
	if idx := strings.LastIndex(name, " / "); idx >= 0 {
		return name[idx+3:]
	}
	return name
}

func indexJobsByName(jobs []rawJob) map[string]rawJob {
	jobByName := make(map[string]rawJob, len(jobs))
	for _, j := range jobs {
		jobByName[normalizeJobName(j.Name)] = j
	}
	return jobByName
}

// minLaneStartedAt returns the earliest StartedAt across all configured validation
// lanes when every lane is present, concluded "success", and carries a non-zero
// StartedAt. Because GitHub labels reused jobs on partial retries with the
// newer run_attempt while preserving their original started_at, the minimum
// lane StartedAt is the true freshness timestamp of a retried pass.
func minLaneStartedAt(jobByName map[string]rawJob) (time.Time, bool) {
	var minStart time.Time
	for _, lane := range ValidationLanes {
		j, ok := jobByName[lane]
		if !ok || j.Conclusion != "success" || j.StartedAt.IsZero() {
			return time.Time{}, false
		}
		if minStart.IsZero() || j.StartedAt.Before(minStart) {
			minStart = j.StartedAt
		}
	}
	return minStart, !minStart.IsZero()
}

// Job conclusions can lag mandatory steps while the runner performs cleanup.
func (j rawJob) failed() bool {
	if isFailureConclusion(j.Conclusion) {
		return true
	}
	for _, s := range j.Steps {
		if isFailureConclusion(s.Conclusion) {
			return true
		}
	}
	return false
}

// hydrateRun populates ExecutedMatrix, MatrixAllSucceeded, AnyLaneFailed,
// ReportStatusConclusion, and MinLaneStartedAt from the exact attempt's jobs
// without mutating the genuine workflow RunStartedAt timestamp.
func hydrateRun(ctx context.Context, gh GitHubClient, raw rawWorkflowRun) (WorkflowRun, error) {
	run := rawToWorkflowRun(raw)
	if raw.Status != "completed" && !isActiveStatus(raw.Status) {
		return run, nil
	}
	jobs, err := gh.ListRunJobs(ctx, raw.ID, run.RunAttempt)
	if err != nil {
		return WorkflowRun{}, fmt.Errorf("list jobs for run %d attempt %d: %w", raw.ID, run.RunAttempt, err)
	}
	if raw.Path != "" {
		for _, j := range jobs {
			if j.HeadSHA != raw.HeadSHA {
				return WorkflowRun{}, errors.New("job revision disagrees with workflow")
			}
		}
	}
	jobByName := indexJobsByName(jobs)
	allPresent := true
	anySkipped := false
	allSuccess := true
	anyFailed := false
	for _, j := range jobs {
		if strings.HasPrefix(normalizeJobName(j.Name), "main-") && j.failed() {
			anyFailed = true
		}
	}
	if cls, ok := jobByName["classify"]; ok && cls.failed() {
		anyFailed = true
	}
	for _, lane := range ValidationLanes {
		j, ok := jobByName[lane]
		if !ok {
			allPresent = false
			allSuccess = false
			continue
		}
		if isFailureConclusion(j.Conclusion) {
			anyFailed = true
		}
		if j.Conclusion == "skipped" || j.Conclusion == "" {
			anySkipped = true
			allSuccess = false
		} else if j.Conclusion != "success" {
			allSuccess = false
		}
	}
	run.DocsConfirmed = docsReceipt(raw, jobs)
	run.ExecutedMatrix = allPresent && !anySkipped
	run.MatrixAllSucceeded = allPresent && allSuccess && !anyFailed
	// A copied lane from a prior attempt cannot qualify this attempt.
	if raw.Path != "" && run.MatrixAllSucceeded {
		if err := checkLanes(raw, jobs); err != nil || !jobByName["report-status"].successFor(raw) {
			run.MatrixAllSucceeded = false
		}
	}
	run.AnyLaneFailed = anyFailed
	if rep, ok := jobByName["report-status"]; ok {
		if isActiveStatus(raw.Status) && rep.failed() {
			return WorkflowRun{}, errors.New("active attempt has a failed reporter")
		}
		run.ReportStatusConclusion = rep.Conclusion
	}
	if run.MatrixAllSucceeded {
		if minStart, ok := minLaneStartedAt(jobByName); ok {
			run.MinLaneStartedAt = minStart
		}
	}
	return run, nil
}

// isDocsOnlyFiles matches filenames against the async_docs profile using shell `case`
// glob semantics (where `*` matches across `/`, matching scripts/ci-classify.sh)
// and fails closed on empty or truncated inputs.
func isDocsOnlyFiles(files []string, truncated bool, globs []string) bool {
	if truncated || len(files) == 0 {
		return false
	}
	for _, file := range files {
		if !matchesAnyShellGlob(file, globs) {
			return false
		}
	}
	return true
}

func matchesAnyShellGlob(file string, globs []string) bool {
	for _, glob := range globs {
		if shellGlobMatch(glob, file) {
			return true
		}
	}
	return false
}

// shellGlobMatch implements POSIX shell `case` pattern matching for `*` (any
// characters including `/`) and `?` (any single character), matching
// scripts/ci-classify.sh's `case "$path" in $glob)` semantics.
func shellGlobMatch(pattern, s string) bool {
	p, i := 0, 0
	starP, matchI := -1, 0
	for i < len(s) {
		switch {
		case p < len(pattern) && (pattern[p] == '?' || pattern[p] == s[i]):
			p++
			i++
		case p < len(pattern) && pattern[p] == '*':
			starP = p
			matchI = i
			p++
		case starP != -1:
			p = starP + 1
			matchI++
			i = matchI
		default:
			return false
		}
	}
	for p < len(pattern) && pattern[p] == '*' {
		p++
	}
	return p == len(pattern)
}

// ghCLI implements GitHubClient via the authenticated `gh api` binary.
type ghCLI struct {
	repo       string // owner/repo
	profileSHA string
	publisher  *rawWorkflowRun // set once, after publication evidence passes
}

func parseRepoSlug(remoteURL string) string {
	s := strings.TrimSpace(remoteURL)
	s = strings.TrimSuffix(s, ".git")
	for _, prefix := range []string{"https://github.com/", "http://github.com/", "git@github.com:", "ssh://git@github.com/"} {
		if rest, ok := strings.CutPrefix(s, prefix); ok {
			return strings.Trim(rest, "/")
		}
	}
	return ""
}

func (g *ghCLI) api(ctx context.Context, args ...string) ([]byte, int, string, error) {
	fullArgs := append([]string{"api", "--include"}, args...)
	cmd := exec.CommandContext(ctx, "gh", fullArgs...) //nolint:gosec // G702: invokes fixed gh binary with API arguments constructed by adapter methods
	cmd.Env = append(os.Environ(), "GH_HOST=github.com")
	var stdout, stderr bytes.Buffer
	cmd.Stdout = &stdout
	cmd.Stderr = &stderr
	err := cmd.Run()
	raw := stdout.Bytes()
	statusCode, headers, body := splitHTTPResponse(raw)
	if err != nil {
		if statusCode > 0 {
			return body, statusCode, headers, fmt.Errorf("gh api %s failed (HTTP %d): %s", strings.Join(args, " "), statusCode, strings.TrimSpace(stderr.String()))
		}
		return body, 0, headers, fmt.Errorf("gh api %s failed: %w: %s", strings.Join(args, " "), err, strings.TrimSpace(stderr.String()))
	}
	return body, statusCode, headers, nil
}

// splitHTTPResponse advances past one or more consecutive HTTP status/header
// blocks (such as `100 Continue` or `3xx` redirects) using whichever header
// delimiter (\r\n\r\n or \n\n) appears earliest at each block.
func splitHTTPResponse(raw []byte) (int, string, []byte) {
	rem := raw
	statusCode := 0
	headers := ""
	for bytes.HasPrefix(rem, []byte("HTTP/")) {
		idxCRLF := bytes.Index(rem, []byte("\r\n\r\n"))
		idxLF := bytes.Index(rem, []byte("\n\n"))
		var idx, sepLen int
		switch {
		case idxCRLF >= 0 && (idxLF < 0 || idxCRLF < idxLF):
			idx = idxCRLF
			sepLen = 4
		case idxLF >= 0:
			idx = idxLF
			sepLen = 2
		default:
			return statusCode, headers, rem
		}
		block := string(rem[:idx])
		rem = rem[idx+sepLen:]
		headers = block
		firstLine, _, _ := strings.Cut(block, "\n")
		fields := strings.Fields(firstLine)
		if len(fields) >= 2 {
			if code, err := strconv.Atoi(fields[1]); err == nil {
				statusCode = code
			}
		}
	}
	return statusCode, headers, rem
}

var linkRelPattern = regexp.MustCompile(`(?i)\brel\s*=\s*(?:"([^"]*)"|([^\s;,]+))`)

func hasNextLink(headers string) bool {
	for _, line := range strings.Split(headers, "\n") {
		trimmed := strings.TrimSpace(line)
		if !strings.HasPrefix(strings.ToLower(trimmed), "link:") {
			continue
		}
		for _, m := range linkRelPattern.FindAllStringSubmatch(trimmed, -1) {
			val := m[1]
			if val == "" {
				val = m[2]
			}
			for _, tok := range strings.Fields(strings.ToLower(val)) {
				if tok == "next" {
					return true
				}
			}
		}
	}
	return false
}

func (g *ghCLI) GetRefSHA(ctx context.Context, branch string) (string, bool, error) {
	endpoint := fmt.Sprintf("repos/%s/git/ref/heads/%s", g.repo, branch)
	body, status, _, err := g.api(ctx, endpoint)
	if status == http.StatusNotFound {
		return "", false, nil
	}
	if err != nil {
		return "", false, err
	}
	var resp struct {
		Object struct {
			SHA string `json:"sha"`
		} `json:"object"`
	}
	if err := json.Unmarshal(body, &resp); err != nil {
		return "", false, fmt.Errorf("decode ref %s: %w", branch, err)
	}
	return strings.ToLower(resp.Object.SHA), true, nil
}

func (g *ghCLI) CreateRef(ctx context.Context, branch, sha string) error {
	endpoint := fmt.Sprintf("repos/%s/git/refs", g.repo)
	_, _, _, err := g.write(ctx, "POST", endpoint, "-f", "ref=refs/heads/"+branch, "-f", "sha="+sha)
	return err
}

func (g *ghCLI) UpdateRefFastForward(ctx context.Context, branch, sha string) (bool, error) {
	endpoint := fmt.Sprintf("repos/%s/git/refs/heads/%s", g.repo, branch)
	_, status, _, err := g.write(ctx, "PATCH", endpoint, "-f", "sha="+sha, "-F", "force=false")
	if status == http.StatusUnprocessableEntity {
		return true, nil
	}
	if err != nil {
		return false, err
	}
	return false, nil
}

func (g *ghCLI) GetCommitTime(ctx context.Context, sha string) (time.Time, error) {
	endpoint := fmt.Sprintf("repos/%s/commits/%s", g.repo, sha)
	body, _, _, err := g.api(ctx, endpoint)
	if err != nil {
		return time.Time{}, err
	}
	var resp struct {
		Commit struct {
			Committer struct {
				Date time.Time `json:"date"`
			} `json:"committer"`
		} `json:"commit"`
	}
	if err := json.Unmarshal(body, &resp); err != nil {
		return time.Time{}, fmt.Errorf("decode commit %s: %w", sha, err)
	}
	if resp.Commit.Committer.Date.IsZero() {
		return time.Time{}, errors.New("missing commit timestamp")
	}
	return resp.Commit.Committer.Date, nil
}

func (g *ghCLI) Compare(ctx context.Context, base, head string) (CompareResult, error) {
	endpoint := fmt.Sprintf("repos/%s/compare/%s...%s", g.repo, base, head)
	body, _, _, err := g.api(ctx, endpoint)
	if err != nil {
		return CompareResult{}, err
	}
	var resp struct {
		Status       string `json:"status"`
		AheadBy      int    `json:"ahead_by"`
		TotalCommits int    `json:"total_commits"`
		Commits      []struct {
			SHA string `json:"sha"`
		} `json:"commits"`
		Files []struct {
			Status           string `json:"status"`
			Filename         string `json:"filename"`
			PreviousFilename string `json:"previous_filename"`
		} `json:"files"`
	}
	if err := json.Unmarshal(body, &resp); err != nil {
		return CompareResult{}, fmt.Errorf("decode compare %s...%s: %w", base, head, err)
	}
	if (base == head) != (resp.Status == "identical") {
		return CompareResult{}, errors.New("comparison disagrees with revision identity")
	}
	if _, err := comparisonAncestry(resp.Status); err != nil {
		return CompareResult{}, err
	}
	commits := make([]string, 0, len(resp.Commits))
	distinct := make(map[string]bool, len(resp.Commits))
	for _, c := range resp.Commits {
		if !hex40Pattern.MatchString(c.SHA) || c.SHA == base || distinct[c.SHA] {
			return CompareResult{}, errors.New("invalid or duplicate comparison revision")
		}
		distinct[c.SHA] = true
		commits = append(commits, c.SHA)
	}
	// Missing paths or incomplete rename evidence disable only the docs shortcut.
	files := make([]string, 0, len(resp.Files))
	truncated := resp.TotalCommits >= 250 || len(resp.Files) >= 300 || len(commits) != resp.TotalCommits
	if resp.Status == "ahead" && (resp.TotalCommits <= 0 || resp.AheadBy != resp.TotalCommits || len(commits) == 0 || len(commits) > resp.TotalCommits || len(commits) == resp.TotalCommits && !distinct[head]) {
		return CompareResult{}, errors.New("comparison range disagrees with requested revisions")
	}
	for _, f := range resp.Files {
		if f.Filename == "" {
			truncated = true
		}
		switch f.Status {
		case "added", "removed", "modified", "changed":
		case "renamed", "copied":
			if f.PreviousFilename == "" {
				truncated = true
			}
		default:
			truncated = true
		}
		files = append(files, f.Filename)
		if f.PreviousFilename != "" {
			files = append(files, f.PreviousFilename)
		}
	}
	return CompareResult{
		Status:       resp.Status,
		AheadBy:      resp.AheadBy,
		TotalCommits: resp.TotalCommits,
		Commits:      commits,
		Files:        files,
		Truncated:    truncated,
	}, nil
}

func (g *ghCLI) ListWorkflowRuns(ctx context.Context, workflowFile string, opts RunListOptions) ([]rawWorkflowRun, error) {
	var all []rawWorkflowRun
	// A strict ancestor is irrelevant only after the new workflow has a
	// complete checkpoint. The exact-SHA read itself has no legacy exception.
	boundaryVerified := false
	ancestry := cachedCompareAncestry(ctx, g)
	seen := map[int64]bool{}
	total := -1
	for page := 1; page <= defaultMaxRunPages; page++ {
		endpoint := fmt.Sprintf("repos/%s/actions/workflows/%s/runs?per_page=%d&page=%d", g.repo, workflowFile, defaultRunPageSize, page)
		if opts.HeadSHA != "" {
			endpoint += "&head_sha=" + opts.HeadSHA
		}
		body, _, headers, err := g.api(ctx, endpoint)
		if err != nil {
			return nil, err
		}
		var resp struct {
			WorkflowRuns []rawWorkflowRun `json:"workflow_runs"`
			Total        *int             `json:"total_count"`
		}
		if err := json.Unmarshal(body, &resp); err != nil {
			return nil, fmt.Errorf("decode workflow runs page %d: %w", page, err)
		}
		count := len(seen) + len(resp.WorkflowRuns)
		more := hasNextLink(headers)
		if resp.Total == nil || (total >= 0 && total != *resp.Total) || resp.WorkflowRuns == nil ||
			(more && (len(resp.WorkflowRuns) == 0 || count >= *resp.Total)) || (!more && count != *resp.Total) {
			return nil, errors.New("incomplete workflow list")
		}
		total = *resp.Total
		for _, r := range resp.WorkflowRuns {
			if r.ID <= 0 || seen[r.ID] || r.RunAttempt < 1 || !hex40Pattern.MatchString(r.HeadSHA) || (opts.HeadSHA != "" && r.HeadSHA != opts.HeadSHA) || r.CreatedAt.IsZero() || r.Event == "" || r.HeadBranch == "" ||
				!consistentResult(r.Status, r.Conclusion) {
				return nil, errors.New("incomplete or inconsistent workflow record")
			}
			seen[r.ID] = true
			if r.Path != ".github/workflows/"+workflowFile {
				return nil, errors.New("workflow identity mismatch")
			}
			// Generated diagnostics run in verify-ci.yml. A dispatch on this
			// branch with an unknown identity must never disappear as unrelated.
			if err := validateManagedIdentity(r); err != nil {
				older, compareErr := isStrictAncestor(r.HeadSHA, opts.Checkpoint, ancestry)
				if compareErr != nil || !older || opts.HeadSHA != "" {
					return nil, err
				}
				if !boundaryVerified {
					receipt, checkErr := executeExactRelease(ctx, g, opts.Checkpoint)
					if checkErr != nil || !receipt.Qualified || receipt.Mode != ModeContinuous {
						return nil, err
					}
					boundaryVerified = true
				}
				continue
			}
			all = append(all, r)
		}
		next := hasNextLink(headers) && len(resp.WorkflowRuns) > 0
		if opts.StopEarly != nil {
			stop, stopErr := opts.StopEarly(resp.WorkflowRuns, next)
			if stopErr != nil {
				return nil, stopErr
			}
			if stop {
				return all, nil
			}
		}
		if !next {
			return all, nil
		}
		if page == defaultMaxRunPages {
			return nil, fmt.Errorf("workflow run history for %s truncated after %d pages (%d runs) without reaching history bound", workflowFile, defaultMaxRunPages, len(all))
		}
	}
	return all, nil
}

func (g *ghCLI) GetWorkflowRunAttempt(ctx context.Context, runID int64, attempt int) (rawWorkflowRun, error) {
	if attempt <= 0 {
		attempt = 1
	}
	endpoint := fmt.Sprintf("repos/%s/actions/runs/%d/attempts/%d", g.repo, runID, attempt)
	body, _, _, err := g.api(ctx, endpoint)
	if err != nil {
		return rawWorkflowRun{}, err
	}
	var run rawWorkflowRun
	if err := json.Unmarshal(body, &run); err != nil {
		return rawWorkflowRun{}, fmt.Errorf("decode workflow run %d attempt %d: %w", runID, attempt, err)
	}
	if !consistentResult(run.Status, run.Conclusion) || run.Path != ".github/workflows/"+mainCIWorkflowFile || run.ID != runID || run.RunAttempt != attempt || !hex40Pattern.MatchString(run.HeadSHA) {
		return rawWorkflowRun{}, errors.New("inconsistent main-ci attempt")
	}
	return run, validateManagedIdentity(run)
}

func (g *ghCLI) ListRunJobs(ctx context.Context, runID int64, attempt int) ([]rawJob, error) {
	if attempt <= 0 {
		attempt = 1
	}
	var all []rawJob
	total := -1
	seen := map[string]bool{}
	for page := 1; page <= defaultMaxRunPages; page++ {
		endpoint := fmt.Sprintf("repos/%s/actions/runs/%d/attempts/%d/jobs?per_page=%d&page=%d", g.repo, runID, attempt, defaultRunPageSize, page)
		body, _, headers, err := g.api(ctx, endpoint)
		if err != nil {
			return nil, err
		}
		var resp struct {
			Jobs  []rawJob `json:"jobs"`
			Total *int     `json:"total_count"`
		}
		if err := json.Unmarshal(body, &resp); err != nil {
			return nil, fmt.Errorf("decode jobs for run %d attempt %d page %d: %w", runID, attempt, page, err)
		}
		if resp.Total == nil || (total >= 0 && total != *resp.Total) || resp.Jobs == nil || (hasNextLink(headers) && len(resp.Jobs) == 0) {
			return nil, errors.New("incomplete job list")
		}
		total = *resp.Total
		for _, j := range resp.Jobs {
			if j.Name == "" || seen[j.Name] || j.RunID != runID || j.RunAttempt != attempt || !hex40Pattern.MatchString(j.HeadSHA) || !consistentResult(j.Status, j.Conclusion) {
				return nil, errors.New("incomplete or inconsistent attempt jobs")
			}
			seen[j.Name] = true
		}
		all = append(all, resp.Jobs...)
		if (!hasNextLink(headers) && len(all) != *resp.Total) || (hasNextLink(headers) && len(all) >= *resp.Total) {
			return nil, errors.New("truncated job list")
		}
		if !hasNextLink(headers) || len(resp.Jobs) == 0 {
			return all, nil
		}
		if page == defaultMaxRunPages {
			return nil, fmt.Errorf("jobs list for run %d attempt %d truncated after %d pages", runID, attempt, defaultMaxRunPages)
		}
	}
	return all, nil
}

func (g *ghCLI) ListOpenIncidents(ctx context.Context, label string) ([]IncidentSummary, error) {
	var out []IncidentSummary
	for page := 1; page <= defaultMaxRunPages; page++ {
		endpoint := fmt.Sprintf("repos/%s/issues?state=open&labels=%s&per_page=%d&page=%d", g.repo, label, defaultRunPageSize, page)
		body, _, headers, err := g.api(ctx, endpoint)
		if err != nil {
			return nil, err
		}
		var resp []struct {
			Number      int    `json:"number"`
			Title       string `json:"title"`
			HTMLURL     string `json:"html_url"`
			PullRequest any    `json:"pull_request"`
			Body        string `json:"body"`
			User        struct {
				Login string `json:"login"`
			} `json:"user"`
		}
		if err := json.Unmarshal(body, &resp); err != nil {
			return nil, fmt.Errorf("decode incidents page %d: %w", page, err)
		}
		if resp == nil || (len(resp) == 0 && hasNextLink(headers)) {
			return nil, errors.New("incomplete incident list")
		}
		for _, item := range resp {
			if item.PullRequest != nil {
				continue
			}
			inc := IncidentSummary{Number: item.Number, Title: item.Title, URL: item.HTMLURL}
			marker, _, _ := strings.Cut(item.Body, "\n")
			_, err := fmt.Sscanf(marker, incidentMarker, &inc.FailedSHA, &inc.RunID, &inc.Attempt)
			if err != nil || marker != fmt.Sprintf(incidentMarker, inc.FailedSHA, inc.RunID, inc.Attempt) ||
				item.User.Login != "github-actions[bot]" || !inc.valid() || len(out) != 0 {
				return nil, errors.New("unrecognized or ambiguous main-ci incident")
			}
			out = append(out, inc)
		}
		if !hasNextLink(headers) || len(resp) == 0 {
			return out, nil
		}
		if page == defaultMaxRunPages {
			return nil, fmt.Errorf("open incidents list for label %q truncated after %d pages", label, defaultMaxRunPages)
		}
	}
	return out, nil
}

func (g *ghCLI) CreateIncident(ctx context.Context, title, body, label string) (IncidentSummary, error) {
	endpoint := fmt.Sprintf("repos/%s/issues", g.repo)
	respBody, _, _, err := g.write(ctx, "POST", endpoint, "-f", "title="+title, "-f", "body="+body, "-f", "labels[]="+label)
	if err != nil {
		return IncidentSummary{}, err
	}
	var resp struct {
		Number  int    `json:"number"`
		Title   string `json:"title"`
		HTMLURL string `json:"html_url"`
	}
	if err := json.Unmarshal(respBody, &resp); err != nil {
		return IncidentSummary{}, fmt.Errorf("decode created incident: %w", err)
	}
	return IncidentSummary{Number: resp.Number, Title: resp.Title, URL: resp.HTMLURL}, nil
}

func (g *ghCLI) UpdateIncident(ctx context.Context, number int, body string) error {
	endpoint := fmt.Sprintf("repos/%s/issues/%d", g.repo, number)
	_, _, _, err := g.write(ctx, "PATCH", endpoint, "-f", "body="+body)
	return err
}

func (g *ghCLI) CommentIncident(ctx context.Context, number int, body string) error {
	endpoint := fmt.Sprintf("repos/%s/issues/%d/comments", g.repo, number)
	_, _, _, err := g.write(ctx, "POST", endpoint, "-f", "body="+body)
	return err
}

func (g *ghCLI) CloseIncident(ctx context.Context, number int, comment string) error {
	if comment != "" {
		if err := g.CommentIncident(ctx, number, comment); err != nil {
			return err
		}
	}
	endpoint := fmt.Sprintf("repos/%s/issues/%d", g.repo, number)
	_, _, _, err := g.write(ctx, "PATCH", endpoint, "-f", "state=closed")
	return err
}

func (g *ghCLI) DispatchMainCI(ctx context.Context, ref string) error {
	endpoint := fmt.Sprintf("repos/%s/actions/workflows/%s/dispatches", g.repo, mainCIWorkflowFile)
	_, _, _, err := g.write(ctx, "POST", endpoint, "-f", "ref="+ref)
	return err
}

// cachedCompareAncestry returns an AncestryFunc backed by GitHub's compare API
// with an in-memory cache so repeated ancestry checks cost at most one API call
// per unique pair.
func cachedCompareAncestry(ctx context.Context, gh GitHubClient) AncestryFunc {
	cache := make(map[string]bool)
	return func(ancestor, descendant string) (bool, error) {
		a := strings.ToLower(strings.TrimSpace(ancestor))
		d := strings.ToLower(strings.TrimSpace(descendant))
		if a == "" || d == "" {
			return false, errors.New("empty SHA in ancestry check")
		}
		if a == d {
			return true, nil
		}
		key := a + "->" + d
		if v, ok := cache[key]; ok {
			return v, nil
		}
		cmp, err := gh.Compare(ctx, a, d)
		if err != nil {
			return false, err
		}
		isAnc, err := comparisonAncestry(cmp.Status)
		if err != nil {
			return false, err
		}
		cache[key] = isAnc
		return isAnc, nil
	}
}

func comparisonAncestry(status string) (bool, error) {
	switch status {
	case "ahead", "identical":
		return true, nil
	case "behind", "diverged":
		return false, nil
	default:
		return false, fmt.Errorf("invalid comparison status %q", status)
	}
}

// fallbackAncestry prefers local git merge-base checks (fast in full-history
// Actions checkouts) and transparently falls back to GitHub Compare API if a
// commit arrived on origin after actions/checkout ran (exit 128).
func fallbackAncestry(primary, fallback AncestryFunc) AncestryFunc {
	return func(ancestor, descendant string) (bool, error) {
		ok, err := primary(ancestor, descendant)
		if err == nil {
			return ok, nil
		}
		return fallback(ancestor, descendant)
	}
}

// localGitAncestry checks commit ancestry locally against a full-history
// checkout (used inside Actions workflows with fetch-depth: 0).
func localGitAncestry(ctx context.Context) AncestryFunc {
	return func(ancestor, descendant string) (bool, error) {
		if !hex40Pattern.MatchString(strings.ToLower(ancestor)) || !hex40Pattern.MatchString(strings.ToLower(descendant)) {
			return false, fmt.Errorf("invalid SHA for ancestry check: %q -> %q", ancestor, descendant)
		}
		cmd := exec.CommandContext(ctx, "git", "merge-base", "--is-ancestor", ancestor, descendant) //nolint:gosec // G702: fixed git binary and validated 40-char hex SHAs
		err := cmd.Run()
		if err == nil {
			return true, nil
		}
		var exitErr *exec.ExitError
		if errors.As(err, &exitErr) && exitErr.ExitCode() == 1 {
			return false, nil
		}
		return false, fmt.Errorf("git merge-base --is-ancestor %s %s: %w", shortSHA(ancestor), shortSHA(descendant), err)
	}
}

func runCmd(ctx context.Context, name string, args ...string) (string, error) {
	cmd := exec.CommandContext(ctx, name, args...) //nolint:gosec // G702: internal helper called only with fixed git command and controlled arguments
	var stdout, stderr bytes.Buffer
	cmd.Stdout = &stdout
	cmd.Stderr = &stderr
	if err := cmd.Run(); err != nil {
		return "", fmt.Errorf("%s %s: %w: %s", name, strings.Join(args, " "), err, strings.TrimSpace(stderr.String()))
	}
	return stdout.String(), nil
}
