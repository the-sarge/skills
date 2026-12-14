package main

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

type runAttemptKey struct {
	runID   int64
	attempt int
}

type fakeGH struct {
	refs          map[string]string
	commitTimes   map[string]time.Time
	compares      map[string]CompareResult
	runs          []rawWorkflowRun
	runPages      [][]rawWorkflowRun // optional multi-page response; overrides runs when non-empty
	runsErr       error
	attempts      map[runAttemptKey]rawWorkflowRun
	attemptErrs   map[runAttemptKey]error
	jobsByRun     map[int64][]rawJob
	jobsByAttempt map[runAttemptKey][]rawJob
	jobsErrByRun  map[int64]error
	incidents     []IncidentSummary
	nonFFOnce     bool
	nonFFNextRef  string

	compareCalls    int
	totalAPICalls   int
	jobRequests     []runAttemptKey
	createdRefs     []string
	updatedRefs     []string
	createdIssues   []string
	commentedIssues []int
	closedIssues    []int
	dispatchedRefs  []string
	dispatchErr     error
}

func (f *fakeGH) GetRefSHA(_ context.Context, branch string) (string, bool, error) {
	f.totalAPICalls++
	sha, ok := f.refs[branch]
	return sha, ok, nil
}

func (f *fakeGH) CreateRef(_ context.Context, branch, sha string) error {
	f.totalAPICalls++
	if f.refs == nil {
		f.refs = make(map[string]string)
	}
	f.refs[branch] = sha
	f.createdRefs = append(f.createdRefs, branch+"="+sha)
	return nil
}

func (f *fakeGH) UpdateRefFastForward(_ context.Context, branch, sha string) (bool, error) {
	f.totalAPICalls++
	if f.nonFFOnce {
		f.nonFFOnce = false
		if f.nonFFNextRef != "" {
			f.refs[branch] = f.nonFFNextRef
		}
		return true, nil
	}
	f.refs[branch] = sha
	f.updatedRefs = append(f.updatedRefs, branch+"="+sha)
	return false, nil
}

func (f *fakeGH) GetCommitTime(_ context.Context, sha string) (time.Time, error) {
	f.totalAPICalls++
	return f.commitTimes[strings.ToLower(sha)], nil
}

func (f *fakeGH) Compare(_ context.Context, base, head string) (CompareResult, error) {
	f.totalAPICalls++
	f.compareCalls++
	key := strings.ToLower(base) + "..." + strings.ToLower(head)
	if res, ok := f.compares[key]; ok {
		return res, nil
	}
	if strings.EqualFold(base, head) {
		return CompareResult{Status: "identical"}, nil
	}
	return CompareResult{Status: "diverged"}, nil
}

func (f *fakeGH) ListWorkflowRuns(_ context.Context, _ string, opts RunListOptions) ([]rawWorkflowRun, error) {
	if len(f.runPages) > 0 {
		var all []rawWorkflowRun
		for i, page := range f.runPages {
			f.totalAPICalls++
			all = append(all, page...)
			hasNext := i < len(f.runPages)-1 || f.runsErr != nil
			if opts.StopEarly != nil {
				stop, err := opts.StopEarly(page, hasNext)
				if err != nil {
					return nil, err
				}
				if stop {
					return all, nil
				}
			}
			if !hasNext {
				return all, nil
			}
		}
		if f.runsErr != nil {
			return nil, f.runsErr
		}
		return all, nil
	}
	f.totalAPICalls++
	if opts.StopEarly != nil && len(f.runs) > 0 {
		hasNext := f.runsErr != nil
		stop, err := opts.StopEarly(f.runs, hasNext)
		if err != nil {
			return nil, err
		}
		if stop {
			return f.runs, nil
		}
	}
	if f.runsErr != nil {
		return nil, f.runsErr
	}
	return f.runs, nil
}

func (f *fakeGH) GetWorkflowRunAttempt(_ context.Context, runID int64, attempt int) (rawWorkflowRun, error) {
	f.totalAPICalls++
	key := runAttemptKey{runID: runID, attempt: attempt}
	if err := f.attemptErrs[key]; err != nil {
		return rawWorkflowRun{}, err
	}
	if r, ok := f.attempts[key]; ok {
		return r, nil
	}
	return rawWorkflowRun{}, fmt.Errorf("attempt %d for run %d not found", attempt, runID)
}

func (f *fakeGH) ListRunJobs(_ context.Context, runID int64, attempt int) ([]rawJob, error) {
	f.totalAPICalls++
	key := runAttemptKey{runID: runID, attempt: attempt}
	f.jobRequests = append(f.jobRequests, key)
	if err := f.jobsErrByRun[runID]; err != nil {
		return nil, err
	}
	if jobs, ok := f.jobsByAttempt[key]; ok {
		return jobs, nil
	}
	return f.jobsByRun[runID], nil
}

func (f *fakeGH) ListOpenIncidents(_ context.Context, _ string) ([]IncidentSummary, error) {
	f.totalAPICalls++
	return f.incidents, nil
}

func (f *fakeGH) CreateIncident(_ context.Context, title, _, _ string) (IncidentSummary, error) {
	f.totalAPICalls++
	inc := IncidentSummary{Number: 101 + len(f.createdIssues), Title: title, URL: "https://example.test/issues/101"}
	f.incidents = append(f.incidents, inc)
	f.createdIssues = append(f.createdIssues, title)
	return inc, nil
}

func (f *fakeGH) UpdateIncident(_ context.Context, number int, _ string) error {
	f.totalAPICalls++
	f.commentedIssues = append(f.commentedIssues, number)
	return nil
}

func (f *fakeGH) CloseIncident(_ context.Context, number int, _ string) error {
	f.totalAPICalls++
	f.closedIssues = append(f.closedIssues, number)
	return nil
}

func (f *fakeGH) DispatchMainCI(_ context.Context, ref string) error {
	f.totalAPICalls++
	if f.dispatchErr != nil {
		return f.dispatchErr
	}
	f.dispatchedRefs = append(f.dispatchedRefs, ref)
	return nil
}

func allSuccessJobs(reportConclusion string) []rawJob {
	return allSuccessJobsAt(reportConclusion, time.Time{})
}

func allSuccessJobsAt(reportConclusion string, startedAt time.Time) []rawJob {
	jobs := make([]rawJob, 0, len(ValidationLanes)+2)
	jobs = append(jobs, rawJob{Name: "classify", Status: "completed", Conclusion: "success", StartedAt: startedAt})
	for _, lane := range ValidationLanes {
		jobs = append(jobs, rawJob{Name: lane, Status: "completed", Conclusion: "success", StartedAt: startedAt})
	}
	if reportConclusion != "" {
		jobs = append(jobs, rawJob{Name: "report-status", Status: "completed", Conclusion: reportConclusion, StartedAt: startedAt})
	}
	return jobs
}

func TestExecuteStatusRaceFreeFastForward(t *testing.T) {
	anc := linearAncestry(shaA, shaB, shaC)
	gh := &fakeGH{
		refs: map[string]string{
			"main":     shaC,
			"ci/green": shaA,
		},
		nonFFOnce:    true,
		nonFFNextRef: shaC, // newer run beat shaB to ci/green
	}

	decision, err := executeStatus(context.Background(), gh, StatusExecParams{
		Mode:           ModeContinuous,
		Authoritative:  true,
		RunMatrix:      true,
		HeadSHA:        shaB,
		ClassifyResult: "success",
		LaneResults:    allLanes("success"),
	}, anc)
	if err != nil {
		t.Fatalf("unexpected error: %v", err)
	}
	if decision.Action != StatusNoOp {
		t.Fatalf("expected noop when newer run already advanced ci/green, got %+v", decision)
	}
	if gh.refs["ci/green"] != shaC {
		t.Fatalf("ci/green should remain %s, got %s", shaC, gh.refs["ci/green"])
	}
}

func TestExecuteHealthDocsOnlyAndReleaseVerify(t *testing.T) {
	t0 := time.Date(2026, 12, 14, 11, 0, 0, 0, time.UTC)
	gh := &fakeGH{
		refs: map[string]string{
			"main":     shaC,
			"ci/green": shaA,
		},
		compares: map[string]CompareResult{
			shaA + "..." + shaC: {Status: "ahead", AheadBy: 2, Files: []string{"README.md", "docs/guide.md"}},
			shaA + "..." + shaB: {Status: "ahead", AheadBy: 1},
			shaB + "..." + shaC: {Status: "ahead", AheadBy: 1},
		},
		runs: []rawWorkflowRun{
			{ID: 200, RunAttempt: 1, Event: "push", HeadSHA: shaA, HeadBranch: "main", Status: "completed", Conclusion: "success", CreatedAt: t0},
			{
				RunAttempt: 1, ID: 201,
				DisplayTitle: "main-ci / continuous / " + shaC,
				HeadSHA:      shaC,
				HeadBranch:   "main",
				Event:        "push",
				Status:       "completed",
				Conclusion:   "success",
				CreatedAt:    t0.Add(5 * time.Minute),
			},
			{
				ID:           202,
				DisplayTitle: "main-ci / release-verify / " + shaB,
				HeadSHA:      shaC,
				HeadBranch:   "main",
				Event:        "workflow_dispatch",
				Status:       "completed",
				Conclusion:   "success",
				CreatedAt:    t0.Add(6 * time.Minute),
				HTMLURL:      "https://example.test/runs/202",
			},
		},
		jobsByRun: map[int64][]rawJob{
			200: allSuccessJobs("success"), 201: func() []rawJob {
				jobs := []rawJob{{Name: "classify", Status: "completed", Conclusion: "success"}}
				for _, lane := range ValidationLanes {
					jobs = append(jobs, rawJob{Name: lane, Status: "completed", Conclusion: "skipped"})
				}
				jobs = append(jobs, rawJob{Name: "report-status", Status: "completed", Conclusion: "success"})
				for i := range jobs {
					jobs[i].RunID = 201
					jobs[i].RunAttempt = 1
					jobs[i].HeadSHA = shaC
				}
				return jobs
			}(),
			202: allSuccessJobs("skipped"),
		},
	}

	health := executeHealth(context.Background(), gh, t0.Add(10*time.Minute), DefaultRegistrationGrace)
	if health.State != HealthGreen {
		t.Fatalf("expected green for docs-only after verified head, got %+v", health)
	}

	exact, err := executeExactRelease(context.Background(), gh, shaB)
	if err != nil {
		t.Fatalf("executeExactRelease error: %v", err)
	}
	if !exact.Qualified || exact.RunID != 202 || exact.Mode != ModeReleaseVerify {
		t.Fatalf("expected exact release qualification via run 202, got %+v", exact)
	}

	// Docs-only run 201 at shaC must NOT qualify shaC for release.
	exactC, err := executeExactRelease(context.Background(), gh, shaC)
	if err != nil {
		t.Fatalf("executeExactRelease(shaC) error: %v", err)
	}
	if exactC.Qualified {
		t.Fatalf("docs-only run must not qualify exact release commit, got %+v", exactC)
	}
}

func TestIsDocsOnlyFiles(t *testing.T) {
	if !isDocsOnlyFiles([]string{"README.md", "ui/assets/README.md", "docs/adr/foo.md", "LICENSE.txt"}, false, DefaultDocsGlobs) {
		t.Fatal("expected docs-only files including nested *.md to match shell case semantics")
	}
	if isDocsOnlyFiles([]string{"docs/foo.md", "internal/example/x.go"}, false, DefaultDocsGlobs) {
		t.Fatal("expected Go file to fail docs-only")
	}
	// Simulates rename from non-doc into docs/: both filename and previous_filename included.
	if isDocsOnlyFiles([]string{"docs/release-build.sh", "scripts/release-build.sh"}, false, DefaultDocsGlobs) {
		t.Fatal("rename from non-doc into docs/ must not classify as docs-only")
	}
	if isDocsOnlyFiles([]string{"README.md"}, true, DefaultDocsGlobs) {
		t.Fatal("truncated file list must fail closed")
	}
	if isDocsOnlyFiles(nil, false, DefaultDocsGlobs) {
		t.Fatal("empty file list must fail closed")
	}
}

func TestSplitHTTPResponseAndNextLink(t *testing.T) {
	multi := []byte("HTTP/1.1 100 Continue\r\n\r\nHTTP/2 200\r\nLink: <https://api.github.com/x?page=2>; REL=\"NEXT last\"\r\n\r\n{\"ok\":true}")
	code, headers, body := splitHTTPResponse(multi)
	if code != 200 || !hasNextLink(headers) || string(body) != `{"ok":true}` {
		t.Fatalf("multi-header split failed: code=%d hasNext=%v body=%q", code, hasNextLink(headers), string(body))
	}

	lfWithCRLFBody := []byte("HTTP/2 200\nlink: <https://api.github.com/x?page=2>; rel=next\n\n{\"body\":\"line1\\r\\n\\r\\nline2\"}")
	code, headers, body = splitHTTPResponse(lfWithCRLFBody)
	if code != 200 || !hasNextLink(headers) || !strings.Contains(string(body), "line2") {
		t.Fatalf("LF header with CRLF body split failed: code=%d hasNext=%v body=%q", code, hasNextLink(headers), string(body))
	}

	if hasNextLink("link: <https://api.github.com/x?page=1>; rel=\"prev\", <https://api.github.com/x?page=1>; rel=\"first\"") {
		t.Fatal("prev/first link must not match rel=next")
	}
}

func TestParseRunTitleRejectsNonMainBranchForgery(t *testing.T) {
	forged := rawWorkflowRun{
		ID:           999,
		DisplayTitle: "main-ci / release-verify / " + shaB,
		HeadSHA:      shaX,
		HeadBranch:   "feat/bypass",
		Event:        "workflow_dispatch",
	}
	auth, relVerify, target := parseRunTitle(forged)
	if auth || relVerify || target != "" {
		t.Fatalf("non-main branch must never produce authoritative or release-verify identity, got auth=%v relVerify=%v target=%q", auth, relVerify, target)
	}
}

func TestFallbackAncestryRecoversFromMissingLocalObject(t *testing.T) {
	primary := func(_, _ string) (bool, error) {
		return false, errors.New("exit status 128: Not a valid object name")
	}
	fallback := linearAncestry(shaA, shaB)
	ok, err := fallbackAncestry(primary, fallback)(shaA, shaB)
	if err != nil || !ok {
		t.Fatalf("expected fallback ancestry to succeed, got ok=%v err=%v", ok, err)
	}
}

func TestStatusAtMainTipAndExactReleaseWithTruncatedHistory(t *testing.T) {
	t0 := time.Date(2026, 12, 14, 12, 0, 0, 0, time.UTC)
	anc := linearAncestry(shaA, shaB)
	gh := &fakeGH{
		refs: map[string]string{
			"main":     shaB,
			"ci/green": shaA,
		},
		compares: map[string]CompareResult{
			shaA + "..." + shaB: {Status: "ahead", AheadBy: 1},
		},
		incidents: []IncidentSummary{{Number: 55, Title: incidentTitle, FailedSHA: shaB, RunID: 11, Attempt: 1}},
		runs: []rawWorkflowRun{
			{
				ID:           601,
				DisplayTitle: "main-ci / release-verify / " + shaA,
				HeadSHA:      shaB,
				HeadBranch:   "main",
				Event:        "workflow_dispatch",
				Status:       "completed",
				Conclusion:   "success",
				CreatedAt:    t0,
			},
		},
		jobsByRun: map[int64][]rawJob{
			601: allSuccessJobs("skipped"),
		},
		runsErr: errors.New("deeper page truncated"),
	}

	// executeStatus at HeadSHA == MainSHA advances ci/green and closes incident
	// without failing on deeper history truncation.
	decision, err := executeStatus(context.Background(), gh, StatusExecParams{
		Mode:           ModeContinuous,
		Authoritative:  true,
		RunMatrix:      true,
		HeadSHA:        shaB,
		ClassifyResult: "success",
		LaneResults:    allLanes("success"),
	}, anc)
	if err != nil || !decision.AdvanceVerified || !decision.CloseIncidents {
		t.Fatalf("expected status recovery at main tip to succeed despite truncation, got %+v err=%v", decision, err)
	}

	// A truncated exact-SHA listing cannot exclude a competing attempt.
	exact, err := executeExactRelease(context.Background(), gh, shaA)
	if err == nil || exact.Qualified {
		t.Fatalf("trusted incomplete release history: %+v err=%v", exact, err)
	}
}

func TestHighVolumeDiagnosticAndCanceledTrafficDoesNotHideFailureOrReleaseEvidence(t *testing.T) {
	t0 := time.Date(2026, 12, 14, 12, 0, 0, 0, time.UTC)
	// Simulate 65 diagnostic and canceled pending runs newer than the underlying
	// unresolved failure (beyond any 30-run or 50-run single-page window).
	var runs []rawWorkflowRun
	for i := range 45 {
		runs = append(runs, rawWorkflowRun{
			ID:           int64(5000 - i),
			DisplayTitle: "main-ci / diagnostic / feat-branch",
			HeadSHA:      shaX,
			HeadBranch:   "feat-branch",
			Event:        "workflow_dispatch",
			Status:       "completed",
			Conclusion:   "success",
			CreatedAt:    t0.Add(time.Duration(100-i) * time.Minute),
		})
	}
	for i := range 20 {
		runs = append(runs, rawWorkflowRun{
			ID:           int64(4000 - i),
			DisplayTitle: "main-ci / continuous / " + shaC,
			HeadSHA:      shaC,
			HeadBranch:   "main",
			Event:        "push",
			Status:       "completed",
			Conclusion:   conclusionCanceled,
			CreatedAt:    t0.Add(time.Duration(50-i) * time.Minute),
		})
	}
	// Buried underneath: an unresolved failure at shaB and a release-verify pass at shaA.
	runs = append(runs,
		rawWorkflowRun{
			ID:           3001,
			DisplayTitle: "main-ci / continuous / " + shaB,
			HeadSHA:      shaB,
			HeadBranch:   "main",
			Event:        "push",
			Status:       "completed",
			Conclusion:   "failure",
			CreatedAt:    t0.Add(10 * time.Minute),
		},
		rawWorkflowRun{
			ID:           3002,
			DisplayTitle: "main-ci / release-verify / " + shaA,
			HeadSHA:      shaC,
			HeadBranch:   "main",
			Event:        "workflow_dispatch",
			Status:       "completed",
			Conclusion:   "success",
			CreatedAt:    t0.Add(5 * time.Minute),
			HTMLURL:      "https://example.test/runs/3002",
		},
	)

	gh := &fakeGH{
		refs: map[string]string{
			"main":     shaC,
			"ci/green": shaA,
		},
		commitTimes: map[string]time.Time{
			shaA: t0,
			shaC: t0.Add(2 * time.Hour),
		},
		compares: map[string]CompareResult{
			shaA + "..." + shaC: {Status: "ahead", AheadBy: 2, Files: []string{"internal/example/x.go"}},
			shaA + "..." + shaB: {Status: "ahead", AheadBy: 1},
			shaB + "..." + shaC: {Status: "ahead", AheadBy: 1},
		},
		runs: runs,
		jobsByRun: map[int64][]rawJob{
			3001: func() []rawJob {
				jobs := allSuccessJobs("success")
				jobs[1].Conclusion = "failure"
				return jobs
			}(),
			3002: allSuccessJobs("skipped"),
		},
	}

	health := executeHealth(context.Background(), gh, t0.Add(2*time.Hour), DefaultRegistrationGrace)
	if health.State != HealthRed || health.AuthoritativeRunID != 3001 {
		t.Fatalf("expected unresolved failure 3001 to remain red despite 65 newer runs, got %+v", health)
	}

	exact, err := executeExactRelease(context.Background(), gh, shaA)
	if err != nil {
		t.Fatalf("executeExactRelease error: %v", err)
	}
	if !exact.Qualified || exact.RunID != 3002 {
		t.Fatalf("expected release-verify run 3002 to qualify shaA despite 65 newer runs, got %+v", exact)
	}
}

func TestTruncatedWorkflowHistoryFailsClosed(t *testing.T) {
	t0 := time.Date(2026, 12, 14, 12, 0, 0, 0, time.UTC)
	gh := &fakeGH{
		refs: map[string]string{
			"main":     shaB,
			"ci/green": shaA,
		},
		compares: map[string]CompareResult{
			shaA + "..." + shaB: {Status: "ahead", AheadBy: 1, Files: []string{"README.md"}},
		},
		runsErr: errors.New("workflow run history truncated after 10 pages"),
	}

	health := executeHealth(context.Background(), gh, t0, DefaultRegistrationGrace)
	if health.State != HealthUnknown {
		t.Fatalf("truncated history must fail closed to unknown, got %+v", health)
	}

	anc := linearAncestry(shaA, shaB)
	decision, err := executeClassify(context.Background(), gh, ClassifyExecParams{
		Event:   "push",
		Ref:     "refs/heads/main",
		HeadSHA: shaB,
	}, anc)
	if err != nil {
		t.Fatalf("executeClassify should fail closed to RunMatrix=true without aborting: %v", err)
	}
	if !decision.RunMatrix {
		t.Fatalf("truncated history must disable docs-only shortcut, got %+v", decision)
	}
}

func TestParseRunTitleExcludesMalformedReleasesAndUnlabeledManualDispatches(t *testing.T) {
	cases := []struct {
		name     string
		run      rawWorkflowRun
		wantAuth bool
		wantRel  bool
		wantTar  string
	}{
		{
			name: "whitespace release_commit title excluded from authoritative history",
			run: rawWorkflowRun{
				ID:           1,
				DisplayTitle: "main-ci / release-verify /   ",
				HeadSHA:      shaB,
				HeadBranch:   "main",
				Event:        "workflow_dispatch",
				Status:       "completed",
				Conclusion:   "failure",
			},
		},
		{
			name: "malformed release_commit title excluded",
			run: rawWorkflowRun{
				ID:           2,
				DisplayTitle: "main-ci / release-verify / not-a-sha",
				HeadSHA:      shaB,
				HeadBranch:   "main",
				Event:        "workflow_dispatch",
				Status:       "completed",
				Conclusion:   "failure",
			},
		},
		{
			name: "manual workflow_dispatch without explicit continuous prefix excluded",
			run: rawWorkflowRun{
				ID:           3,
				DisplayTitle: "main-ci",
				HeadSHA:      shaB,
				HeadBranch:   "main",
				Event:        "workflow_dispatch",
			},
		},
		{
			name: "case-variant HeadBranch Main excluded",
			run: rawWorkflowRun{
				ID:           4,
				DisplayTitle: "main-ci / continuous / " + shaB,
				HeadSHA:      shaB,
				HeadBranch:   "Main",
				Event:        "workflow_dispatch",
			},
		},
		{
			name: "explicit continuous workflow_dispatch on exact main accepted",
			run: rawWorkflowRun{
				ID:           5,
				DisplayTitle: "main-ci / continuous / " + shaB,
				HeadSHA:      shaB,
				HeadBranch:   "main",
				Event:        "workflow_dispatch",
			},
			wantAuth: true,
			wantTar:  shaB,
		},
	}

	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			auth, rel, tar := parseRunTitle(tc.run)
			if auth != tc.wantAuth || rel != tc.wantRel || tar != tc.wantTar {
				t.Fatalf("got auth=%v rel=%v target=%q, want auth=%v rel=%v target=%q", auth, rel, tar, tc.wantAuth, tc.wantRel, tc.wantTar)
			}
		})
	}
}

func TestExecuteStatusDoesNotCloseIncidentOnCanceledDescendantWithFailedLaneOrMissingJobs(t *testing.T) {
	t0 := time.Date(2026, 12, 14, 12, 0, 0, 0, time.UTC)
	anc := linearAncestry(shaA, shaB, shaC)
	failedRaceJobs := allSuccessJobs("skipped")
	failedRaceJobs[1].Conclusion = "failure"
	failedRaceJobs[2].Conclusion = conclusionCanceled

	// passing ancestor shaB advances ci/green fast-forward, but MUST NOT
	// close the incident while canceled descendant shaC had a failed main-race.
	gh := &fakeGH{
		refs: map[string]string{
			"main":     shaC,
			"ci/green": shaA,
		},
		compares: map[string]CompareResult{
			shaB + "..." + shaC: {Status: "ahead", AheadBy: 1, TotalCommits: 1, Commits: []string{shaC}},
		},
		incidents: []IncidentSummary{{Number: 77, Title: incidentTitle, FailedSHA: shaB, RunID: 11, Attempt: 1}},
		runs: []rawWorkflowRun{
			{
				ID:           701,
				DisplayTitle: "main-ci / continuous / " + shaC,
				HeadSHA:      shaC,
				HeadBranch:   "main",
				Event:        "push",
				Status:       "completed",
				Conclusion:   conclusionCanceled,
				CreatedAt:    t0.Add(5 * time.Minute),
			},
		},
		jobsByRun: map[int64][]rawJob{
			701: failedRaceJobs,
		},
	}

	dec, err := executeStatus(context.Background(), gh, StatusExecParams{
		Event:          "push",
		Ref:            "refs/heads/main",
		Mode:           ModeContinuous,
		Authoritative:  true,
		RunMatrix:      true,
		HeadSHA:        shaB,
		CurrentRunID:   700,
		ClassifyResult: "success",
		LaneResults:    allLanes("success"),
	}, anc)
	if err != nil {
		t.Fatalf("unexpected error: %v", err)
	}
	if !dec.AdvanceVerified || dec.CloseIncidents || len(gh.closedIssues) != 0 {
		t.Fatalf("must advance ci/green without closing incident when canceled descendant has failed lane: dec=%+v closed=%v", dec, gh.closedIssues)
	}
	if gh.refs["ci/green"] != shaB {
		t.Fatalf("expected ci/green fast-forwarded to %s, got %s", shaB, gh.refs["ci/green"])
	}

	// Repeat when job hydration fails: still keep incident open conservatively.
	gh.refs["ci/green"] = shaA
	gh.jobsErrByRun = map[int64]error{701: errors.New("503 jobs unavailable")}
	dec, err = executeStatus(context.Background(), gh, StatusExecParams{
		Event:          "push",
		Ref:            "refs/heads/main",
		Mode:           ModeContinuous,
		Authoritative:  true,
		RunMatrix:      true,
		HeadSHA:        shaB,
		CurrentRunID:   700,
		ClassifyResult: "success",
		LaneResults:    allLanes("success"),
	}, anc)
	if err != nil {
		t.Fatalf("unexpected error: %v", err)
	}
	if !dec.AdvanceVerified || dec.CloseIncidents || len(gh.closedIssues) != 0 {
		t.Fatalf("must keep incident open when canceled descendant job evidence is unavailable: dec=%+v closed=%v", dec, gh.closedIssues)
	}
}

func TestGreenHealthAvoidsSerialCompareCallsAcross100DistinctSuccesses(t *testing.T) {
	t0 := time.Date(2026, 12, 14, 12, 0, 0, 0, time.UTC)
	runs := make([]rawWorkflowRun, 0, 100)
	// Run 1000 is at verified/main head (shaA); 99 older distinct SHAs are behind it.
	runs = append(runs, rawWorkflowRun{
		ID:           1000,
		RunAttempt:   1,
		DisplayTitle: "main-ci / continuous / " + shaA,
		HeadSHA:      shaA,
		HeadBranch:   "main",
		Event:        "push",
		Status:       "completed",
		Conclusion:   "success",
		CreatedAt:    t0,
		RunStartedAt: t0,
	})
	for i := 1; i < 100; i++ {
		sha := fmt.Sprintf("%040x", i+1000)
		runs = append(runs, rawWorkflowRun{
			ID:           int64(1000 - i),
			RunAttempt:   1,
			DisplayTitle: "main-ci / continuous / " + sha,
			HeadSHA:      sha,
			HeadBranch:   "main",
			Event:        "push",
			Status:       "completed",
			Conclusion:   "success",
			CreatedAt:    t0.Add(-time.Duration(i) * time.Minute),
			RunStartedAt: t0.Add(-time.Duration(i) * time.Minute),
		})
	}
	gh := &fakeGH{
		refs: map[string]string{
			"main":     shaA,
			"ci/green": shaA,
		},
		runs: runs,
		jobsByRun: map[int64][]rawJob{
			1000: allSuccessJobs("success"),
		},
	}

	report := executeHealth(context.Background(), gh, t0.Add(time.Minute), DefaultRegistrationGrace)
	if report.State != HealthGreen || report.AuthoritativeRunID != 1000 {
		t.Fatalf("expected green/1000, got %+v", report)
	}
	if gh.compareCalls != 0 {
		t.Fatalf("expected 0 Compare calls on green 100-run history, got %d (total API calls=%d)", gh.compareCalls, gh.totalAPICalls)
	}
	if gh.totalAPICalls > 6 {
		t.Fatalf("expected <=6 total API calls on green 100-run history, got %d", gh.totalAPICalls)
	}
}

func TestRunHealthCmdRejectsBlankExactFlag(t *testing.T) {
	for _, blank := range []string{"", "   "} {
		var stdout, stderr bytes.Buffer
		rc := runHealthCmd(context.Background(), []string{"--repo", "example/project", "--exact", blank}, &stdout, &stderr)
		if rc == 0 {
			t.Fatalf("--exact %q must exit nonzero, got 0 (stdout=%s)", blank, stdout.String())
		}
		var rep ExactReleaseReport
		if err := json.Unmarshal(stdout.Bytes(), &rep); err != nil {
			t.Fatalf("--exact %q must emit valid JSON, err=%v stdout=%q", blank, err, stdout.String())
		}
		if rep.Qualified {
			t.Fatalf("--exact %q must return qualified=false, got %+v", blank, rep)
		}
	}
}

func TestGHCLIPaginationAdapter404EmptyPageTwoAndTruncation(t *testing.T) {
	// Exercise the real ghCLI.ListWorkflowRuns adapter with a stubbed `gh` binary.
	binDir := t.TempDir()
	stubGH := filepath.Join(binDir, "gh")
	script := `#!/usr/bin/env bash
set -euo pipefail
shift
if [[ "${1:-}" == "--include" ]]; then shift; fi
endpoint="$1"
case "${TEST_ADAPTER_MODE:?}" in
  404)
    printf 'HTTP/2 404\r\ncontent-type: application/json\r\n\r\n{"message":"Not Found"}'
    exit 1
    ;;
  empty)
    printf 'HTTP/2 200\r\ncontent-type: application/json\r\n\r\n{"total_count":0,"workflow_runs":[]}'
    ;;
  two-page)
    if [[ "$endpoint" == *"&page=1" ]]; then
      printf 'HTTP/2 200\r\nlink: <https://api.github.com/x?page=2>; rel="next"\r\n\r\n{"total_count":2,"workflow_runs":[{"run_attempt":1,"path":".github/workflows/main-ci.yml","id":200,"display_title":"main-ci / diagnostic / feat","head_sha":"%s","head_branch":"feat","event":"workflow_dispatch","status":"completed","conclusion":"success","created_at":"2026-12-10T00:00:00Z"}]}' "` + shaX + `"
    else
      printf 'HTTP/2 200\r\n\r\n{"total_count":2,"workflow_runs":[{"run_attempt":1,"path":".github/workflows/main-ci.yml","id":150,"display_title":"main-ci / continuous / %s","head_sha":"%s","head_branch":"main","event":"workflow_dispatch","status":"completed","conclusion":"success","created_at":"2026-12-09T00:00:00Z"}]}' "` + shaC + `" "` + shaC + `"
    fi
    ;;
  cap)
    printf 'HTTP/2 200\r\nlink: <https://api.github.com/x?page=99>; rel="next"\r\n\r\n{"total_count":2,"workflow_runs":[{"run_attempt":1,"path":".github/workflows/main-ci.yml","id":1,"display_title":"main-ci / diagnostic / feat","head_sha":"%s","head_branch":"feat","event":"workflow_dispatch","status":"completed","conclusion":"success","created_at":"2026-12-10T00:00:00Z"}]}' "` + shaX + `"
    ;;
esac
`
	if err := os.WriteFile(stubGH, []byte(script), 0o700); err != nil {
		t.Fatal(err)
	}
	t.Setenv("PATH", binDir+string(os.PathListSeparator)+os.Getenv("PATH"))
	client := &ghCLI{repo: "example/project"}

	// first-page 404 must return an error, never empty success.
	t.Setenv("TEST_ADAPTER_MODE", "404")
	if _, err := client.ListWorkflowRuns(context.Background(), mainCIWorkflowFile, RunListOptions{}); err == nil {
		t.Fatal("first-page 404 must return an error")
	}

	// HTTP 200 empty workflow_runs succeeds as genuinely empty history.
	t.Setenv("TEST_ADAPTER_MODE", "empty")
	emptyRuns, err := client.ListWorkflowRuns(context.Background(), mainCIWorkflowFile, RunListOptions{})
	if err != nil || len(emptyRuns) != 0 {
		t.Fatalf("HTTP 200 empty list should return nil/empty without error, got len=%d err=%v", len(emptyRuns), err)
	}

	// two-page fixture reaches page-2 qualifying run regardless of commit dates.
	t.Setenv("TEST_ADAPTER_MODE", "two-page")
	runs, err := client.ListWorkflowRuns(context.Background(), mainCIWorkflowFile, RunListOptions{})
	if err != nil || len(runs) != 2 || runs[1].ID != 150 {
		t.Fatalf("expected 2 runs including page-2 run 150, got runs=%+v err=%v", runs, err)
	}

	// next link remaining at defaultMaxRunPages fails closed with truncation error.
	t.Setenv("TEST_ADAPTER_MODE", "cap")
	if _, err := client.ListWorkflowRuns(context.Background(), mainCIWorkflowFile, RunListOptions{}); err == nil {
		t.Fatal("remaining rel=next at page cap must return truncation error")
	}
}

func TestDateIndependentExactReleaseAndHealthWithFutureCommitDate(t *testing.T) {
	t0 := time.Date(2026, 12, 14, 12, 0, 0, 0, time.UTC)
	// Commit shaB has a future committer date (+72h), yet page-2 holds both the
	// qualifying release-verify run for shaB and an unresolved failure for shaC.
	gh := &fakeGH{
		refs: map[string]string{
			"main":     shaC,
			"ci/green": shaA,
		},
		commitTimes: map[string]time.Time{
			shaA: t0.Add(72 * time.Hour),
			shaB: t0.Add(72 * time.Hour),
			shaC: t0.Add(72 * time.Hour),
		},
		compares: map[string]CompareResult{
			shaA + "..." + shaC: {Status: "ahead", AheadBy: 2, TotalCommits: 2, Commits: []string{shaB, shaC}, Files: []string{"README.md"}},
			shaB + "..." + shaC: {Status: "ahead", AheadBy: 1, TotalCommits: 1, Commits: []string{shaC}},
			shaA + "..." + shaB: {Status: "ahead", AheadBy: 1, TotalCommits: 1, Commits: []string{shaB}},
		},
		runPages: [][]rawWorkflowRun{
			{
				{ID: 901, DisplayTitle: "main-ci / diagnostic / feat", HeadSHA: shaX, HeadBranch: "feat", Event: "workflow_dispatch", Status: "completed", Conclusion: "success", CreatedAt: t0},
			},
			{
				{ID: 850, DisplayTitle: "main-ci / continuous / " + shaC, HeadSHA: shaC, HeadBranch: "main", Event: "push", Status: "completed", Conclusion: "failure", CreatedAt: t0.Add(-48 * time.Hour)},
				{ID: 840, DisplayTitle: "main-ci / release-verify / " + shaB, HeadSHA: shaC, HeadBranch: "main", Event: "workflow_dispatch", Status: "completed", Conclusion: "success", CreatedAt: t0.Add(-49 * time.Hour)},
			},
		},
		jobsByRun: map[int64][]rawJob{
			850: func() []rawJob {
				j := allSuccessJobs("success")
				j[1].Conclusion = "failure"
				return j
			}(),
			840: allSuccessJobs("skipped"),
		},
	}

	exact, err := executeExactRelease(context.Background(), gh, shaB)
	if err != nil || !exact.Qualified || exact.RunID != 840 {
		t.Fatalf("future commit date must not hide page-2 release-verify run 840, got %+v err=%v", exact, err)
	}

	health := executeHealth(context.Background(), gh, t0, DefaultRegistrationGrace)
	if health.State != HealthRed || health.AuthoritativeRunID != 850 {
		t.Fatalf("future commit date must not hide page-2 unresolved failure 850, got %+v", health)
	}
}

func TestMissingRetryTimingPreservesFailureInStatusAndHydratesReusableJobNames(t *testing.T) {
	t0 := time.Date(2026, 12, 14, 12, 0, 0, 0, time.UTC)
	anc := linearAncestry(shaA, shaB)

	// Run 10 attempt 2 fails without run_started_at while run 11 (attempt 1)
	// passed earlier: status MUST record failure (never treat as stale no-op)
	// even if rawRuns holds a stale attempt-1 entry for run 10.
	reusableSuccessJobs := make([]rawJob, 0, len(ValidationLanes)+2)
	reusableSuccessJobs = append(reusableSuccessJobs, rawJob{Name: "execute-authoritative / classify", Status: "completed", Conclusion: "success"})
	for _, lane := range ValidationLanes {
		reusableSuccessJobs = append(reusableSuccessJobs, rawJob{Name: "execute-authoritative / " + lane, Status: "completed", Conclusion: "success"})
	}
	reusableSuccessJobs = append(reusableSuccessJobs, rawJob{Name: "execute-authoritative / report-status", Status: "completed", Conclusion: "success"})

	gh := &fakeGH{
		refs: map[string]string{
			"main":     shaB,
			"ci/green": shaB,
		},
		runs: []rawWorkflowRun{
			{ID: 11, RunAttempt: 1, DisplayTitle: "main-ci / continuous / " + shaB, HeadSHA: shaB, HeadBranch: "main", Event: "push", Status: "completed", Conclusion: "success", CreatedAt: t0.Add(5 * time.Minute), RunStartedAt: t0.Add(5 * time.Minute)},
			{ID: 10, RunAttempt: 1, DisplayTitle: "main-ci / continuous / " + shaB, HeadSHA: shaB, HeadBranch: "main", Event: "push", Status: "completed", Conclusion: "success", CreatedAt: t0, RunStartedAt: t0},
		},
		jobsByRun: map[int64][]rawJob{
			11: reusableSuccessJobs,
			10: reusableSuccessJobs,
		},
	}

	// Verify reusable workflow job name normalization works for exact release too.
	exact, err := executeExactRelease(context.Background(), gh, shaB)
	if err != nil || !exact.Qualified || exact.RunID != 11 {
		t.Fatalf("expected reusable-workflow job names to qualify exact release run 11, got %+v err=%v", exact, err)
	}

	lanes := allLanes("success")
	lanes["main-race"] = "failure"
	dec, err := executeStatus(context.Background(), gh, StatusExecParams{
		Event:             "push",
		Ref:               "refs/heads/main",
		Mode:              ModeContinuous,
		Authoritative:     true,
		RunMatrix:         true,
		HeadSHA:           shaB,
		CurrentRunID:      10,
		CurrentRunAttempt: 2,
		ClassifyResult:    "success",
		LaneResults:       lanes,
	}, anc)
	if err != nil {
		t.Fatalf("unexpected error: %v", err)
	}
	if dec.Action != StatusNoOp || len(gh.createdIssues) != 0 {
		t.Fatalf("unconfirmed attempt 2 cannot publish over a different selected run: dec=%+v created=%v", dec, gh.createdIssues)
	}
}

func TestMixedAttemptReleaseEvidenceRejectedAndAttemptEndpointUsed(t *testing.T) {
	t0 := time.Date(2026, 12, 14, 12, 0, 0, 0, time.UTC)
	docsSkippedJobs := []rawJob{{Name: "classify", Status: "completed", Conclusion: "success"}}
	for _, lane := range ValidationLanes {
		docsSkippedJobs = append(docsSkippedJobs, rawJob{Name: lane, Status: "completed", Conclusion: "skipped"})
	}
	docsSkippedJobs = append(docsSkippedJobs, rawJob{Name: "report-status", Status: "completed", Conclusion: "success"})

	// attempt 1 was a successful docs-only run; attempt 2 had 7 passing
	// lanes but failed report-status. Listing attempt 1 MUST query attempt 1's
	// jobs (not attempt 2's), so shaB stays unqualified.
	gh := &fakeGH{
		refs: map[string]string{
			"main": shaB,
		},
		runs: []rawWorkflowRun{
			{ID: 300, RunAttempt: 1, DisplayTitle: "main-ci / continuous / " + shaB, HeadSHA: shaB, HeadBranch: "main", Event: "push", Status: "completed", Conclusion: "success", CreatedAt: t0},
		},
		jobsByAttempt: map[runAttemptKey][]rawJob{
			{runID: 300, attempt: 1}: docsSkippedJobs,
			{runID: 300, attempt: 2}: allSuccessJobs("failure"),
		},
	}

	exact, err := executeExactRelease(context.Background(), gh, shaB)
	if err != nil {
		t.Fatalf("unexpected error: %v", err)
	}
	if exact.Qualified {
		t.Fatalf("docs-only attempt 1 must not borrow attempt 2 lanes to qualify, got %+v", exact)
	}
	if len(gh.jobRequests) != 1 || gh.jobRequests[0] != (runAttemptKey{runID: 300, attempt: 1}) {
		t.Fatalf("expected attempt-specific jobs request (300, 1), got %+v", gh.jobRequests)
	}
}

func TestPriorFailedAttemptRetainedDuringActiveRetry(t *testing.T) {
	t0 := time.Date(2026, 12, 14, 12, 0, 0, 0, time.UTC)
	failedRace := allSuccessJobs("success")
	failedRace[1].Conclusion = "failure"

	// ListWorkflowRuns returns ONLY active attempt 2 of run 102 with no
	// open incident. Prior attempt 1 failed main-race -> health MUST stay red/1.
	gh := &fakeGH{
		refs: map[string]string{
			"main":     shaB,
			"ci/green": shaA,
		},
		compares: map[string]CompareResult{
			shaA + "..." + shaB: {Status: "ahead", AheadBy: 1, TotalCommits: 1, Commits: []string{shaB}, Files: []string{"README.md"}},
		},
		runs: []rawWorkflowRun{
			{ID: 102, RunAttempt: 2, DisplayTitle: "main-ci / continuous / " + shaB, HeadSHA: shaB, HeadBranch: "main", Event: "push", Status: "in_progress", CreatedAt: t0, RunStartedAt: t0.Add(10 * time.Minute)},
		},
		attempts: map[runAttemptKey]rawWorkflowRun{
			{runID: 102, attempt: 1}: {ID: 102, RunAttempt: 1, DisplayTitle: "main-ci / continuous / " + shaB, HeadSHA: shaB, HeadBranch: "main", Event: "push", Status: "completed", Conclusion: "failure", CreatedAt: t0, RunStartedAt: t0},
		},
		jobsByAttempt: map[runAttemptKey][]rawJob{
			{runID: 102, attempt: 1}: failedRace,
		},
	}

	report := executeHealth(context.Background(), gh, t0.Add(15*time.Minute), DefaultRegistrationGrace)
	if report.State != HealthRed || report.AuthoritativeRunID != 102 {
		t.Fatalf("active attempt 2 must not mask failed attempt 1 without incident, got %+v", report)
	}

	// Missing prior-attempt evidence must fail closed to unknown/2.
	gh.attemptErrs = map[runAttemptKey]error{{runID: 102, attempt: 1}: errors.New("503 attempt unavailable")}
	report = executeHealth(context.Background(), gh, t0.Add(15*time.Minute), DefaultRegistrationGrace)
	if report.State != HealthUnknown {
		t.Fatalf("unavailable prior attempt must fail closed to unknown, got %+v", report)
	}

	// Once attempt 2 completes a healthy comprehensive pass and advances ci/green -> green/0.
	gh.attemptErrs = nil
	gh.refs["ci/green"] = shaB
	gh.runs[0].Status = "completed"
	gh.runs[0].Conclusion = "success"
	gh.jobsByAttempt[runAttemptKey{runID: 102, attempt: 2}] = allSuccessJobsAt("success", t0.Add(10*time.Minute))
	report = executeHealth(context.Background(), gh, t0.Add(20*time.Minute), DefaultRegistrationGrace)
	if report.State != HealthGreen {
		t.Fatalf("completed healthy comprehensive attempt 2 should recover to green, got %+v", report)
	}
}

func TestStaleManualAdmissionDoesNotDisplacePendingMainHead(t *testing.T) {
	// when A is running and C is already live/pending on main, a delayed
	// manual dispatch at older B MUST observe GITHUB_SHA != live_main in admit
	// and emit admitted=false (never entering main-ci-authoritative or evicting C).
	stubDir := t.TempDir()
	stubGH := filepath.Join(stubDir, "gh")
	if err := os.WriteFile(stubGH, []byte("#!/usr/bin/env bash\nprintf '%s\\n' \"$STUB_LIVE_MAIN\"\n"), 0o700); err != nil {
		t.Fatal(err)
	}
	script := `set -euo pipefail
emit() {
  {
    printf 'admitted=%s\n' "$1"
    printf 'authoritative=%s\n' "$2"
    printf 'concurrency_group=%s\n' "$3"
  } >> "$GITHUB_OUTPUT"
}
if [ "$GITHUB_REF" = "refs/heads/main" ]; then
  live_main="$(gh api "repos/$GITHUB_REPOSITORY/git/ref/heads/main" --jq .object.sha)"
  if [ -z "$live_main" ]; then
    exit 1
  fi
  if [ "$GITHUB_SHA" != "$live_main" ]; then
    emit false false ""
    exit 0
  fi
  emit true true main-ci-authoritative
  exit 0
fi
`
	// Stale manual B while live main is C -> admitted=false (does not enter queue).
	outStale := filepath.Join(t.TempDir(), "out_stale")
	cmd := exec.CommandContext(context.Background(), "/bin/bash", "-c", script)
	cmd.Env = []string{
		"PATH=" + stubDir + string(os.PathListSeparator) + os.Getenv("PATH"),
		"GITHUB_OUTPUT=" + outStale,
		"GITHUB_REPOSITORY=example/project",
		"GITHUB_REF=refs/heads/main",
		"GITHUB_SHA=" + shaB,
		"STUB_LIVE_MAIN=" + shaC,
	}
	if err := cmd.Run(); err != nil {
		t.Fatalf("stale manual admit should exit 0 with admitted=false, got err=%v", err)
	}
	data, _ := os.ReadFile(outStale)
	if !strings.Contains(string(data), "admitted=false\n") || strings.Contains(string(data), "main-ci-authoritative") {
		t.Fatalf("stale manual B must emit admitted=false without main-ci-authoritative, got %q", string(data))
	}

	// Live manual C while live main is C -> admitted=true into serialized main-ci-authoritative.
	outLive := filepath.Join(t.TempDir(), "out_live")
	cmdLive := exec.CommandContext(context.Background(), "/bin/bash", "-c", script)
	cmdLive.Env = []string{
		"PATH=" + stubDir + string(os.PathListSeparator) + os.Getenv("PATH"),
		"GITHUB_OUTPUT=" + outLive,
		"GITHUB_REPOSITORY=example/project",
		"GITHUB_REF=refs/heads/main",
		"GITHUB_SHA=" + shaC,
		"STUB_LIVE_MAIN=" + shaC,
	}
	if err := cmdLive.Run(); err != nil {
		t.Fatalf("live manual admit should succeed, got err=%v", err)
	}
	dataLive, _ := os.ReadFile(outLive)
	if !strings.Contains(string(dataLive), "admitted=true\n") || !strings.Contains(string(dataLive), "concurrency_group=main-ci-authoritative\n") {
		t.Fatalf("live manual C must enter main-ci-authoritative, got %q", string(dataLive))
	}
}

func TestVerifiedHeadRetryFailureOrderIndependent(t *testing.T) {
	t0 := time.Date(2026, 12, 14, 12, 0, 0, 0, time.UTC)
	failedRace := allSuccessJobs("success")
	failedRace[1].Conclusion = "failure"

	runPass := rawWorkflowRun{ID: 502, RunAttempt: 1, DisplayTitle: "main-ci / continuous / " + shaC, HeadSHA: shaC, HeadBranch: "main", Event: "push", Status: "completed", Conclusion: "success", CreatedAt: t0.Add(5 * time.Minute), RunStartedAt: t0.Add(5 * time.Minute)}
	runRetryActive := rawWorkflowRun{ID: 501, RunAttempt: 3, DisplayTitle: "main-ci / continuous / " + shaC, HeadSHA: shaC, HeadBranch: "main", Event: "push", Status: "in_progress", CreatedAt: t0, RunStartedAt: t0.Add(15 * time.Minute)}
	runRetryFail2 := rawWorkflowRun{ID: 501, RunAttempt: 2, DisplayTitle: "main-ci / continuous / " + shaC, HeadSHA: shaC, HeadBranch: "main", Event: "push", Status: "completed", Conclusion: "failure", CreatedAt: t0, RunStartedAt: t0.Add(10 * time.Minute)}
	runRetryPass1 := rawWorkflowRun{ID: 501, RunAttempt: 1, DisplayTitle: "main-ci / continuous / " + shaC, HeadSHA: shaC, HeadBranch: "main", Event: "push", Status: "completed", Conclusion: "success", CreatedAt: t0, RunStartedAt: t0}

	// Must return red/1 regardless of API listing order of runs 501 and 502.
	for name, order := range map[string][]rawWorkflowRun{
		"502-first": {runPass, runRetryActive},
		"501-first": {runRetryActive, runPass},
	} {
		t.Run(name, func(t *testing.T) {
			gh := &fakeGH{
				refs: map[string]string{
					"main":     shaC,
					"ci/green": shaC,
				},
				runs: order,
				attempts: map[runAttemptKey]rawWorkflowRun{
					{runID: 501, attempt: 2}: runRetryFail2,
					{runID: 501, attempt: 1}: runRetryPass1,
				},
				jobsByAttempt: map[runAttemptKey][]rawJob{
					{runID: 502, attempt: 1}: allSuccessJobs("success"),
					{runID: 501, attempt: 2}: failedRace,
					{runID: 501, attempt: 1}: allSuccessJobs("success"),
				},
			}
			rep := executeHealth(context.Background(), gh, t0.Add(20*time.Minute), DefaultRegistrationGrace)
			if rep.State != HealthRed || rep.AuthoritativeRunID != 501 {
				t.Fatalf("order %s: expected red/501, got %+v", name, rep)
			}
		})
	}
}

func TestStatusDoesNotFakeRunStartedAtFromCreatedAtAgainstRetry(t *testing.T) {
	t0 := time.Date(2026, 12, 14, 12, 0, 0, 0, time.UTC)
	anc := linearAncestry(shaA, shaB)

	// case 1: current initial attempt 10 has NO RunStartedAt (only CreatedAt
	// before run 11's successful retry attempt 2). Do not allow stale writes.
	lanesFail := allLanes("success")
	lanesFail["main-race"] = "failure"
	gh := &fakeGH{
		refs: map[string]string{
			"main":     shaB,
			"ci/green": shaB,
		},
		runs: []rawWorkflowRun{
			{ID: 11, RunAttempt: 2, DisplayTitle: "main-ci / continuous / " + shaB, HeadSHA: shaB, HeadBranch: "main", Event: "push", Status: "completed", Conclusion: "success", CreatedAt: t0.Add(1 * time.Minute), RunStartedAt: t0.Add(10 * time.Minute)},
			{ID: 10, RunAttempt: 1, DisplayTitle: "main-ci / continuous / " + shaB, HeadSHA: shaB, HeadBranch: "main", Event: "push", Status: "in_progress", CreatedAt: t0}, // RunStartedAt intentionally zero
		},
		jobsByRun: map[int64][]rawJob{
			11: allSuccessJobs("success"),
		},
	}

	dec, err := executeStatus(context.Background(), gh, StatusExecParams{
		Event:             "push",
		Ref:               "refs/heads/main",
		Mode:              ModeContinuous,
		Authoritative:     true,
		RunMatrix:         true,
		HeadSHA:           shaB,
		CurrentRunID:      10,
		CurrentRunAttempt: 1,
		ClassifyResult:    "success",
		LaneResults:       lanesFail,
	}, anc)
	if err != nil {
		t.Fatalf("unexpected error: %v", err)
	}
	if dec.Action != StatusNoOp || len(gh.createdIssues) != 0 {
		t.Fatalf("superseded failure must not publish over selected retry, got %+v", dec)
	}

	// case 2: current initial attempt 12 has NO RunStartedAt (only CreatedAt
	// after run 11's failed retry attempt 2). Supply complete prior attempt 1
	// for run 11 so the test isolates the timestamp comparison (not RunsUnavailable).
	// Pass MUST leave open incident open under the two-real-start-times rule.
	failedRace := allSuccessJobs("success")
	failedRace[1].Conclusion = "failure"
	gh2 := &fakeGH{
		refs: map[string]string{
			"main":     shaB,
			"ci/green": shaB,
		},
		incidents: []IncidentSummary{{Number: 88, Title: incidentTitle, FailedSHA: shaB, RunID: 11, Attempt: 1}},
		runs: []rawWorkflowRun{
			{ID: 12, RunAttempt: 1, DisplayTitle: "main-ci / continuous / " + shaB, HeadSHA: shaB, HeadBranch: "main", Event: "push", Status: "in_progress", CreatedAt: t0.Add(15 * time.Minute)}, // RunStartedAt zero
			{ID: 11, RunAttempt: 2, DisplayTitle: "main-ci / continuous / " + shaB, HeadSHA: shaB, HeadBranch: "main", Event: "push", Status: "completed", Conclusion: "failure", CreatedAt: t0, RunStartedAt: t0.Add(10 * time.Minute)},
		},
		attempts: map[runAttemptKey]rawWorkflowRun{
			{runID: 11, attempt: 1}: {ID: 11, RunAttempt: 1, DisplayTitle: "main-ci / continuous / " + shaB, HeadSHA: shaB, HeadBranch: "main", Event: "push", Status: "completed", Conclusion: "success", CreatedAt: t0, RunStartedAt: t0},
		},
		jobsByAttempt: map[runAttemptKey][]rawJob{
			{runID: 11, attempt: 2}: failedRace,
			{runID: 11, attempt: 1}: allSuccessJobs("success"),
		},
	}

	dec2, err := executeStatus(context.Background(), gh2, StatusExecParams{
		Event:             "push",
		Ref:               "refs/heads/main",
		Mode:              ModeContinuous,
		Authoritative:     true,
		RunMatrix:         true,
		HeadSHA:           shaB,
		CurrentRunID:      12,
		CurrentRunAttempt: 1,
		ClassifyResult:    "success",
		LaneResults:       allLanes("success"),
	}, anc)
	if err != nil {
		t.Fatalf("unexpected error: %v", err)
	}
	if dec2.CloseIncidents || len(gh2.closedIssues) != 0 {
		t.Fatalf("untimed initial pass must not close incident after failed retry, got dec=%+v closed=%v", dec2, gh2.closedIssues)
	}

	// Positive control: supplying a genuine later RunStartedAt on run 12 closes incident #88.
	gh2.runs[0].RunStartedAt = t0.Add(15 * time.Minute)
	dec3, err := executeStatus(context.Background(), gh2, StatusExecParams{
		Event:             "push",
		Ref:               "refs/heads/main",
		Mode:              ModeContinuous,
		Authoritative:     true,
		RunMatrix:         true,
		HeadSHA:           shaB,
		CurrentRunID:      12,
		CurrentRunAttempt: 1,
		ClassifyResult:    "success",
		LaneResults:       allLanes("success"),
	}, anc)
	if err != nil {
		t.Fatalf("unexpected error: %v", err)
	}
	if !dec3.CloseIncidents || len(gh2.closedIssues) != 1 || gh2.closedIssues[0] != 88 {
		t.Fatalf("positive control: timed pass after failed retry must close incident #88, got dec=%+v closed=%v", dec3, gh2.closedIssues)
	}
}

func TestPartialRetriesCannotCloseIncidentOrClearHealth(t *testing.T) {
	t0 := time.Date(2026, 12, 14, 12, 0, 0, 0, time.UTC)
	anc := linearAncestry(shaA, shaB)
	failedRace := allSuccessJobsAt("success", t0.Add(5*time.Minute))
	failedRace[1].Conclusion = "failure"

	// Run 10 attempt 1 passed all configured lanes at t0; run 11 attempt 1 failed at
	// t0+5m opening #88. Any partial retry of run 10 at t0+10m (reporter-only,
	// summarize-only, or single-lane rerun) leaves at least one lane reused
	// with started_at == t0 (< t0+5m), so neither executeStatus nor
	// executeHealth may treat attempt 2 as a newer comprehensive recovery.
	partialSingleLane := allSuccessJobsAt("success", t0)
	partialSingleLane[1].StartedAt = t0.Add(10 * time.Minute) // only main-race re-ran
	partialSingleLane[len(partialSingleLane)-1].StartedAt = t0.Add(10 * time.Minute)

	reporterOnly := allSuccessJobsAt("success", t0)
	reporterOnly[len(reporterOnly)-1].StartedAt = t0.Add(10 * time.Minute)

	summarizeOnly := append(allSuccessJobsAt("success", t0), rawJob{
		Name: "summarize", Status: "completed", Conclusion: "success", StartedAt: t0.Add(10 * time.Minute),
	})

	for name, att2Jobs := range map[string][]rawJob{
		"reporter-only":  reporterOnly,
		"summarize-only": summarizeOnly,
		"single-lane":    partialSingleLane,
		"missing-times":  allSuccessJobs("success"), // zero StartedAt fails closed
	} {
		t.Run(name, func(t *testing.T) {
			gh := &fakeGH{
				refs: map[string]string{
					"main":     shaB,
					"ci/green": shaB,
				},
				incidents: []IncidentSummary{{Number: 88, Title: incidentTitle, FailedSHA: shaB, RunID: 11, Attempt: 1}},
				runs: []rawWorkflowRun{
					{ID: 11, RunAttempt: 1, DisplayTitle: "main-ci / continuous / " + shaB, HeadSHA: shaB, HeadBranch: "main", Event: "push", Status: "completed", Conclusion: "failure", CreatedAt: t0.Add(5 * time.Minute), RunStartedAt: t0.Add(5 * time.Minute)},
					{ID: 10, RunAttempt: 2, DisplayTitle: "main-ci / continuous / " + shaB, HeadSHA: shaB, HeadBranch: "main", Event: "push", Status: "in_progress", CreatedAt: t0, RunStartedAt: t0.Add(10 * time.Minute)},
				},
				attempts: map[runAttemptKey]rawWorkflowRun{
					{runID: 10, attempt: 1}: {ID: 10, RunAttempt: 1, DisplayTitle: "main-ci / continuous / " + shaB, HeadSHA: shaB, HeadBranch: "main", Event: "push", Status: "completed", Conclusion: "success", CreatedAt: t0, RunStartedAt: t0},
				},
				jobsByAttempt: map[runAttemptKey][]rawJob{
					{runID: 11, attempt: 1}: failedRace,
					{runID: 10, attempt: 1}: allSuccessJobsAt("success", t0),
					{runID: 10, attempt: 2}: att2Jobs,
				},
			}

			dec, err := executeStatus(context.Background(), gh, StatusExecParams{
				Event:             "push",
				Ref:               "refs/heads/main",
				Mode:              ModeContinuous,
				Authoritative:     true,
				RunMatrix:         true,
				HeadSHA:           shaB,
				CurrentRunID:      10,
				CurrentRunAttempt: 2,
				ClassifyResult:    "success",
				LaneResults:       allLanes("success"),
			}, anc)
			if err != nil {
				t.Fatalf("unexpected error: %v", err)
			}
			if dec.CloseIncidents || len(gh.closedIssues) != 0 {
				t.Fatalf("%s retry must not close incident #88: dec=%+v closed=%v", name, dec, gh.closedIssues)
			}

			// Even after attempt 2 completes with overall conclusion "success",
			// executeHealth must keep health RED against run 11's t0+5m failure.
			gh.runs[1].Status = "completed"
			gh.runs[1].Conclusion = "success"
			gh.incidents = nil // verify even without open incident
			rep := executeHealth(context.Background(), gh, t0.Add(15*time.Minute), DefaultRegistrationGrace)
			if rep.State != HealthRed || rep.AuthoritativeRunID != 11 {
				t.Fatalf("%s retry must keep health red on run 11, got %+v", name, rep)
			}
		})
	}

	// Positive control: a genuine full rerun at t0+10m DOES close #88 and recover green.
	fullRerun := allSuccessJobsAt("success", t0.Add(10*time.Minute))
	ghFull := &fakeGH{
		refs: map[string]string{
			"main":     shaB,
			"ci/green": shaB,
		},
		incidents: []IncidentSummary{{Number: 88, Title: incidentTitle, FailedSHA: shaB, RunID: 11, Attempt: 1}},
		runs: []rawWorkflowRun{
			{ID: 11, RunAttempt: 1, DisplayTitle: "main-ci / continuous / " + shaB, HeadSHA: shaB, HeadBranch: "main", Event: "push", Status: "completed", Conclusion: "failure", CreatedAt: t0.Add(5 * time.Minute), RunStartedAt: t0.Add(5 * time.Minute)},
			{ID: 10, RunAttempt: 2, DisplayTitle: "main-ci / continuous / " + shaB, HeadSHA: shaB, HeadBranch: "main", Event: "push", Status: "in_progress", CreatedAt: t0, RunStartedAt: t0.Add(10 * time.Minute)},
		},
		attempts: map[runAttemptKey]rawWorkflowRun{
			{runID: 10, attempt: 1}: {ID: 10, RunAttempt: 1, DisplayTitle: "main-ci / continuous / " + shaB, HeadSHA: shaB, HeadBranch: "main", Event: "push", Status: "completed", Conclusion: "success", CreatedAt: t0, RunStartedAt: t0},
		},
		jobsByAttempt: map[runAttemptKey][]rawJob{
			{runID: 11, attempt: 1}: failedRace,
			{runID: 10, attempt: 1}: allSuccessJobsAt("success", t0),
			{runID: 10, attempt: 2}: fullRerun,
		},
	}
	decFull, err := executeStatus(context.Background(), ghFull, StatusExecParams{
		Event:             "push",
		Ref:               "refs/heads/main",
		Mode:              ModeContinuous,
		Authoritative:     true,
		RunMatrix:         true,
		HeadSHA:           shaB,
		CurrentRunID:      10,
		CurrentRunAttempt: 2,
		ClassifyResult:    "success",
		LaneResults:       allLanes("success"),
	}, anc)
	if err != nil {
		t.Fatalf("unexpected error: %v", err)
	}
	if !decFull.CloseIncidents || len(ghFull.closedIssues) != 1 || ghFull.closedIssues[0] != 88 {
		t.Fatalf("full rerun must close incident #88, got dec=%+v closed=%v", decFull, ghFull.closedIssues)
	}
	ghFull.runs[1].Status = "completed"
	ghFull.runs[1].Conclusion = "success"
	ghFull.incidents = nil
	repFull := executeHealth(context.Background(), ghFull, t0.Add(15*time.Minute), DefaultRegistrationGrace)
	if repFull.State != HealthGreen {
		t.Fatalf("full rerun must recover health to green, got %+v", repFull)
	}
}

func TestPriorAttemptValidationFailsClosedAcrossCallers(t *testing.T) {
	t0 := time.Date(2026, 12, 14, 12, 0, 0, 0, time.UTC)
	anc := linearAncestry(shaA, shaB)

	badAttempts := map[string]rawWorkflowRun{
		"mismatched-run-id":      {ID: 999, RunAttempt: 1, DisplayTitle: "main-ci / continuous / " + shaB, HeadSHA: shaB, HeadBranch: "main", Event: "push", Status: "completed", Conclusion: "success", CreatedAt: t0, RunStartedAt: t0},
		"mismatched-attempt-num": {ID: 200, RunAttempt: 2, DisplayTitle: "main-ci / continuous / " + shaB, HeadSHA: shaB, HeadBranch: "main", Event: "push", Status: "completed", Conclusion: "success", CreatedAt: t0, RunStartedAt: t0},
		"mismatched-head-sha":    {ID: 200, RunAttempt: 1, DisplayTitle: "main-ci / continuous / " + shaA, HeadSHA: shaA, HeadBranch: "main", Event: "push", Status: "completed", Conclusion: "success", CreatedAt: t0, RunStartedAt: t0},
		"non-authoritative":      {ID: 200, RunAttempt: 1, DisplayTitle: "main-ci / diagnostic / feat", HeadSHA: shaB, HeadBranch: "feat", Event: "workflow_dispatch", Status: "completed", Conclusion: "success", CreatedAt: t0, RunStartedAt: t0},
		"incomplete-status":      {ID: 200, RunAttempt: 1, DisplayTitle: "main-ci / continuous / " + shaB, HeadSHA: shaB, HeadBranch: "main", Event: "push", Status: "in_progress", Conclusion: "", CreatedAt: t0, RunStartedAt: t0},
		"missing-conclusion":     {ID: 200, RunAttempt: 1, DisplayTitle: "main-ci / continuous / " + shaB, HeadSHA: shaB, HeadBranch: "main", Event: "push", Status: "completed", Conclusion: "", CreatedAt: t0, RunStartedAt: t0},
	}

	for name, badPrior := range badAttempts {
		t.Run(name, func(t *testing.T) {
			gh := &fakeGH{
				refs: map[string]string{
					"main":     shaB,
					"ci/green": shaA,
				},
				compares: map[string]CompareResult{
					shaA + "..." + shaB: {Status: "ahead", AheadBy: 1, TotalCommits: 1, Commits: []string{shaB}, Files: []string{"README.md"}},
				},
				incidents: []IncidentSummary{{Number: 91, Title: incidentTitle, FailedSHA: shaB, RunID: 11, Attempt: 1}},
				runs: []rawWorkflowRun{
					{ID: 200, RunAttempt: 2, DisplayTitle: "main-ci / continuous / " + shaB, HeadSHA: shaB, HeadBranch: "main", Event: "push", Status: "in_progress", CreatedAt: t0, RunStartedAt: t0.Add(5 * time.Minute)},
				},
				attempts: map[runAttemptKey]rawWorkflowRun{
					{runID: 200, attempt: 1}: badPrior,
				},
				jobsByAttempt: map[runAttemptKey][]rawJob{
					{runID: 200, attempt: 2}: allSuccessJobsAt("success", t0.Add(5*time.Minute)),
					{runID: 200, attempt: 1}: allSuccessJobsAt("success", t0),
				},
			}

			// 1. Health fails closed to unknown/2.
			rep := executeHealth(context.Background(), gh, t0.Add(10*time.Minute), DefaultRegistrationGrace)
			if rep.State != HealthUnknown {
				t.Fatalf("%s: health must fail closed to unknown, got %+v", name, rep)
			}

			// 2. Classify fails closed to RunMatrix=true even for docs-only diff.
			ghNoInc := *gh
			ghNoInc.incidents = nil
			cls, err := executeClassify(context.Background(), &ghNoInc, ClassifyExecParams{
				Event:   "push",
				Ref:     "refs/heads/main",
				HeadSHA: shaB,
			}, anc)
			if err != nil {
				t.Fatalf("%s: classify unexpected error: %v", name, err)
			}
			if !cls.RunMatrix {
				t.Fatalf("%s: classify must fail closed to RunMatrix=true, got %+v", name, cls)
			}

			// 3. Status fails closed by keeping incident #91 open.
			dec, err := executeStatus(context.Background(), gh, StatusExecParams{
				Event:             "push",
				Ref:               "refs/heads/main",
				Mode:              ModeContinuous,
				Authoritative:     true,
				RunMatrix:         true,
				HeadSHA:           shaB,
				CurrentRunID:      200,
				CurrentRunAttempt: 2,
				ClassifyResult:    "success",
				LaneResults:       allLanes("success"),
			}, anc)
			if err != nil {
				t.Fatalf("%s: status unexpected error: %v", name, err)
			}
			if dec.CloseIncidents || len(gh.closedIssues) != 0 {
				t.Fatalf("%s: status must keep incident open on corrupt prior attempt, got dec=%+v closed=%v", name, dec, gh.closedIssues)
			}
		})
	}
}

func TestRetryHistoryWalkStopsAtInterveningHealthyRecovery(t *testing.T) {
	t0 := time.Date(2026, 12, 14, 12, 0, 0, 0, time.UTC)

	// Active attempt 3 has a completed healthy full-lane attempt 2; attempt 1 is
	// unavailable. Stop walking at attempt 2, but hold admission while
	// the selected checkpoint attempt itself is being retried.
	gh := &fakeGH{
		refs: map[string]string{
			"main":     shaB,
			"ci/green": shaB,
		},
		runs: []rawWorkflowRun{
			{ID: 200, RunAttempt: 3, DisplayTitle: "main-ci / continuous / " + shaB, HeadSHA: shaB, HeadBranch: "main", Event: "push", Status: "in_progress", CreatedAt: t0, RunStartedAt: t0.Add(15 * time.Minute)},
		},
		attempts: map[runAttemptKey]rawWorkflowRun{
			{runID: 200, attempt: 2}: {ID: 200, RunAttempt: 2, DisplayTitle: "main-ci / continuous / " + shaB, HeadSHA: shaB, HeadBranch: "main", Event: "push", Status: "completed", Conclusion: "success", CreatedAt: t0, RunStartedAt: t0.Add(5 * time.Minute)},
		},
		attemptErrs: map[runAttemptKey]error{
			{runID: 200, attempt: 1}: errors.New("404 superseded attempt 1 unavailable"),
		},
		jobsByAttempt: map[runAttemptKey][]rawJob{
			{runID: 200, attempt: 2}: allSuccessJobsAt("success", t0.Add(5*time.Minute)),
		},
	}

	rep := executeHealth(context.Background(), gh, t0.Add(20*time.Minute), DefaultRegistrationGrace)
	if rep.State != HealthUnknown || rep.AuthoritativeRunID != 200 || !strings.Contains(rep.Reason, "receipt") {
		t.Fatalf("expected a hold on attempt 3 after reaching recovery at attempt 2, got %+v", rep)
	}
}

func TestRunHealthCmdRejectsPositionalArguments(t *testing.T) {
	for _, args := range [][]string{
		{"--repo", "example/project", "stray", "--exact", shaB},
		{"--repo", "example/project", "--exact", shaA, "stray"},
	} {
		var stdout, stderr bytes.Buffer
		rc := runHealthCmd(context.Background(), args, &stdout, &stderr)
		if rc != 2 {
			t.Fatalf("args %v must exit 2, got %d (stdout=%q)", args, rc, stdout.String())
		}
		var rep HealthReport
		if err := json.Unmarshal(stdout.Bytes(), &rep); err != nil || rep.State != HealthUnknown {
			t.Fatalf("args %v must emit unknown JSON, got err=%v rep=%+v", args, err, rep)
		}
	}
}

func TestAdmitShellRejectsRawTrailingNewlinesAndWhitespace(t *testing.T) {
	// Exercise raw input validation for legacy admission scripts.
	script := `set -euo pipefail
emit() {
  {
    printf 'admitted=%s\n' "$1"
    printf 'authoritative=%s\n' "$2"
    printf 'concurrency_group=%s\n' "$3"
  } >> "$GITHUB_OUTPUT"
}
if [ -n "$RELEASE_COMMIT" ]; then
  if [ "$GITHUB_REF" != "refs/heads/main" ]; then
    exit 1
  fi
  if [ "${#RELEASE_COMMIT}" -ne 40 ] || [[ ! "$RELEASE_COMMIT" =~ ^[0-9a-fA-F]{40}$ ]]; then
    exit 1
  fi
  lower="$(printf '%s' "$RELEASE_COMMIT" | tr 'A-F' 'a-f')"
  emit true false "main-ci-release-$lower"
  exit 0
fi
if [ "$GITHUB_REF" = "refs/heads/main" ]; then
  emit true true main-ci-authoritative
  exit 0
fi
emit true false "main-ci-diagnostic-$GITHUB_REF_NAME"
`
	upperSHA := strings.ToUpper(shaA)
	cases := []struct {
		name          string
		ref           string
		refName       string
		releaseCommit string
		wantOK        bool
		wantGroup     string
	}{
		{name: "valid lowercase release SHA", ref: "refs/heads/main", refName: "main", releaseCommit: shaA, wantOK: true, wantGroup: "main-ci-release-" + shaA},
		{name: "valid uppercase release SHA", ref: "refs/heads/main", refName: "main", releaseCommit: upperSHA, wantOK: true, wantGroup: "main-ci-release-" + shaA},
		{name: "trailing LF rejected", ref: "refs/heads/main", refName: "main", releaseCommit: shaA + "\n", wantOK: false},
		{name: "repeated LF rejected", ref: "refs/heads/main", refName: "main", releaseCommit: shaA + "\n\n", wantOK: false},
		{name: "surrounding whitespace rejected", ref: "refs/heads/main", refName: "main", releaseCommit: " " + shaA + " ", wantOK: false},
		{name: "malformed SHA rejected", ref: "refs/heads/main", refName: "main", releaseCommit: "not-a-sha", wantOK: false},
		{name: "non-main release dispatch rejected", ref: "refs/heads/feat", refName: "feat", releaseCommit: shaA, wantOK: false},
		{name: "case-variant Main release dispatch rejected", ref: "refs/heads/Main", refName: "Main", releaseCommit: shaA, wantOK: false},
		{name: "case-variant Main diagnostic isolated", ref: "refs/heads/Main", refName: "Main", releaseCommit: "", wantOK: true, wantGroup: "main-ci-diagnostic-Main"},
	}

	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			outFile := filepath.Join(t.TempDir(), "github_output")
			cmd := exec.CommandContext(context.Background(), "/bin/bash", "-c", script)
			cmd.Env = []string{
				"PATH=" + os.Getenv("PATH"),
				"GITHUB_OUTPUT=" + outFile,
				"GITHUB_REF=" + tc.ref,
				"GITHUB_REF_NAME=" + tc.refName,
				"RELEASE_COMMIT=" + tc.releaseCommit,
			}
			err := cmd.Run()
			data, _ := os.ReadFile(outFile)
			if tc.wantOK {
				if err != nil {
					t.Fatalf("expected admit success, got err=%v", err)
				}
				if !strings.Contains(string(data), "concurrency_group="+tc.wantGroup+"\n") {
					t.Fatalf("expected concurrency_group=%s, got %q", tc.wantGroup, string(data))
				}
			} else {
				if err == nil {
					t.Fatalf("expected admit rejection, got success with output %q", string(data))
				}
				if len(data) != 0 {
					t.Fatalf("rejected input must emit no concurrency group, got %q", string(data))
				}
			}
		})
	}
}

func TestHydrateRunNeverMutatesWorkflowStartForCanceledOrFailedReporterRetries(t *testing.T) {
	t0 := time.Date(2026, 12, 14, 9, 0, 0, 0, time.UTC)

	// 1. Canceled reporter-only retry (missing workflow RunStartedAt,
	// reused 09:00 lanes) vs competing 09:05 comprehensive pass -> unknown/2.
	ghCanceledPass := &fakeGH{
		refs: map[string]string{"main": shaB, "ci/green": shaB},
		runs: []rawWorkflowRun{
			{ID: 11, RunAttempt: 1, DisplayTitle: "main-ci / continuous / " + shaB, HeadSHA: shaB, HeadBranch: "main", Event: "push", Status: "completed", Conclusion: "success", CreatedAt: t0.Add(5 * time.Minute), RunStartedAt: t0.Add(5 * time.Minute)},
			{ID: 10, RunAttempt: 2, DisplayTitle: "main-ci / continuous / " + shaB, HeadSHA: shaB, HeadBranch: "main", Event: "push", Status: "completed", Conclusion: conclusionCanceled, CreatedAt: t0}, // RunStartedAt zero
		},
		attempts: map[runAttemptKey]rawWorkflowRun{
			{runID: 10, attempt: 1}: {ID: 10, RunAttempt: 1, DisplayTitle: "main-ci / continuous / " + shaB, HeadSHA: shaB, HeadBranch: "main", Event: "push", Status: "completed", Conclusion: "success", CreatedAt: t0, RunStartedAt: t0},
		},
		jobsByAttempt: map[runAttemptKey][]rawJob{
			{runID: 11, attempt: 1}: allSuccessJobsAt("success", t0.Add(5*time.Minute)),
			{runID: 10, attempt: 2}: allSuccessJobsAt(conclusionCanceled, t0),
			{runID: 10, attempt: 1}: allSuccessJobsAt("success", t0),
		},
	}
	if rep := executeHealth(context.Background(), ghCanceledPass, t0.Add(15*time.Minute), DefaultRegistrationGrace); rep.State != HealthUnknown {
		t.Fatalf("canceled untimed retry with reused lanes must return unknown, got %+v", rep)
	}

	// 2. Canceled reporter-only retry (missing workflow RunStartedAt,
	// reused 09:00 lanes) vs competing 09:05 active run -> unknown/2.
	ghCanceledActive := &fakeGH{
		refs: map[string]string{"main": shaB, "ci/green": shaB},
		runs: []rawWorkflowRun{
			{ID: 11, RunAttempt: 1, DisplayTitle: "main-ci / continuous / " + shaB, HeadSHA: shaB, HeadBranch: "main", Event: "push", Status: "in_progress", CreatedAt: t0.Add(5 * time.Minute), RunStartedAt: t0.Add(5 * time.Minute)},
			{ID: 10, RunAttempt: 2, DisplayTitle: "main-ci / continuous / " + shaB, HeadSHA: shaB, HeadBranch: "main", Event: "push", Status: "completed", Conclusion: conclusionCanceled, CreatedAt: t0},
		},
		attempts: map[runAttemptKey]rawWorkflowRun{
			{runID: 10, attempt: 1}: {ID: 10, RunAttempt: 1, DisplayTitle: "main-ci / continuous / " + shaB, HeadSHA: shaB, HeadBranch: "main", Event: "push", Status: "completed", Conclusion: "success", CreatedAt: t0, RunStartedAt: t0},
		},
		jobsByAttempt: map[runAttemptKey][]rawJob{
			{runID: 10, attempt: 2}: allSuccessJobsAt(conclusionCanceled, t0),
			{runID: 10, attempt: 1}: allSuccessJobsAt("success", t0),
		},
	}
	if rep := executeHealth(context.Background(), ghCanceledActive, t0.Add(15*time.Minute), DefaultRegistrationGrace); rep.State != HealthUnknown {
		t.Fatalf("canceled untimed retry with reused lanes vs active run must return unknown, got %+v", rep)
	}

	// 3. Reused lane times MUST NOT backdate a genuine 09:10 reporter-only
	// retry failure behind a competing 09:05 comprehensive pass -> unknown/2.
	ghReporterFail := &fakeGH{
		refs: map[string]string{"main": shaB, "ci/green": shaB},
		runs: []rawWorkflowRun{
			{ID: 11, RunAttempt: 1, DisplayTitle: "main-ci / continuous / " + shaB, HeadSHA: shaB, HeadBranch: "main", Event: "push", Status: "completed", Conclusion: "success", CreatedAt: t0.Add(5 * time.Minute), RunStartedAt: t0.Add(5 * time.Minute)},
			{ID: 10, RunAttempt: 2, DisplayTitle: "main-ci / continuous / " + shaB, HeadSHA: shaB, HeadBranch: "main", Event: "push", Status: "completed", Conclusion: "failure", CreatedAt: t0, RunStartedAt: t0.Add(10 * time.Minute)},
		},
		attempts: map[runAttemptKey]rawWorkflowRun{
			{runID: 10, attempt: 1}: {ID: 10, RunAttempt: 1, DisplayTitle: "main-ci / continuous / " + shaB, HeadSHA: shaB, HeadBranch: "main", Event: "push", Status: "completed", Conclusion: "success", CreatedAt: t0, RunStartedAt: t0},
		},
		jobsByAttempt: map[runAttemptKey][]rawJob{
			{runID: 11, attempt: 1}: allSuccessJobsAt("success", t0.Add(5*time.Minute)),
			{runID: 10, attempt: 2}: allSuccessJobsAt("failure", t0), // reused 09:00 lanes, failed reporter at 09:10
			{runID: 10, attempt: 1}: allSuccessJobsAt("success", t0),
		},
	}
	if rep := executeHealth(context.Background(), ghReporterFail, t0.Add(15*time.Minute), DefaultRegistrationGrace); rep.State != HealthUnknown {
		t.Fatalf("later 09:10 reporter failure with reused 09:00 lanes must remain unknown against 09:05 pass, got %+v", rep)
	}

	// 4. Job start times MUST NOT substitute for missing workflow RunStartedAt
	// on a retry (both executeStatus and executeHealth must fail closed).
	anc := linearAncestry(shaA, shaB)
	failedRace := allSuccessJobsAt("success", t0.Add(5*time.Minute))
	failedRace[1].Conclusion = "failure"
	ghUntimedRetry := &fakeGH{
		refs:      map[string]string{"main": shaB, "ci/green": shaB},
		incidents: []IncidentSummary{{Number: 88, Title: incidentTitle, FailedSHA: shaB, RunID: 11, Attempt: 1}},
		runs: []rawWorkflowRun{
			{ID: 11, RunAttempt: 1, DisplayTitle: "main-ci / continuous / " + shaB, HeadSHA: shaB, HeadBranch: "main", Event: "push", Status: "completed", Conclusion: "failure", CreatedAt: t0.Add(5 * time.Minute), RunStartedAt: t0.Add(5 * time.Minute)},
			{ID: 10, RunAttempt: 2, DisplayTitle: "main-ci / continuous / " + shaB, HeadSHA: shaB, HeadBranch: "main", Event: "push", Status: "in_progress", CreatedAt: t0}, // RunStartedAt intentionally zero
		},
		attempts: map[runAttemptKey]rawWorkflowRun{
			{runID: 10, attempt: 1}: {ID: 10, RunAttempt: 1, DisplayTitle: "main-ci / continuous / " + shaB, HeadSHA: shaB, HeadBranch: "main", Event: "push", Status: "completed", Conclusion: "success", CreatedAt: t0, RunStartedAt: t0},
		},
		jobsByAttempt: map[runAttemptKey][]rawJob{
			{runID: 11, attempt: 1}: failedRace,
			{runID: 10, attempt: 2}: allSuccessJobsAt("success", t0.Add(10*time.Minute)), // jobs at 09:10, workflow start missing
			{runID: 10, attempt: 1}: allSuccessJobsAt("success", t0),
		},
	}
	dec, err := executeStatus(context.Background(), ghUntimedRetry, StatusExecParams{
		Event:             "push",
		Ref:               "refs/heads/main",
		Mode:              ModeContinuous,
		Authoritative:     true,
		RunMatrix:         true,
		HeadSHA:           shaB,
		CurrentRunID:      10,
		CurrentRunAttempt: 2,
		ClassifyResult:    "success",
		LaneResults:       allLanes("success"),
	}, anc)
	if err != nil {
		t.Fatalf("unexpected error: %v", err)
	}
	if dec.CloseIncidents || len(ghUntimedRetry.closedIssues) != 0 {
		t.Fatalf("retry with missing workflow RunStartedAt must not close incident using job start times, got dec=%+v closed=%v", dec, ghUntimedRetry.closedIssues)
	}
	ghUntimedRetry.runs[1].Status = "completed"
	ghUntimedRetry.runs[1].Conclusion = "success"
	ghUntimedRetry.incidents = nil
	if rep := executeHealth(context.Background(), ghUntimedRetry, t0.Add(15*time.Minute), DefaultRegistrationGrace); rep.State != HealthRed || rep.AuthoritativeRunID != 11 {
		t.Fatalf("retry with missing workflow RunStartedAt must keep health red on run 11, got %+v", rep)
	}
}

func TestExecuteStatusDispatchesRecoveryForDisplacedLiveMainHead(t *testing.T) {
	t0 := time.Date(2026, 12, 14, 12, 0, 0, 0, time.UTC)
	anc := linearAncestry(shaA, shaB, shaC)

	// delayed push B finishes after evicting live main C's pending push
	// run from main-ci-authoritative -> executeStatus advances ci/green to B
	// AND dispatches main-ci.yml on main so C is validated automatically.
	gh := &fakeGH{
		refs: map[string]string{
			"main":     shaC,
			"ci/green": shaA,
		},
		compares: map[string]CompareResult{
			shaB + "..." + shaC: {Status: "ahead", AheadBy: 1, TotalCommits: 1, Commits: []string{shaC}},
		},
		runs: []rawWorkflowRun{
			{ID: 30, RunAttempt: 1, DisplayTitle: "main-ci / continuous / " + shaC, HeadSHA: shaC, HeadBranch: "main", Event: "push", Status: "completed", Conclusion: conclusionCanceled, CreatedAt: t0.Add(2 * time.Minute), RunStartedAt: t0.Add(2 * time.Minute)},
			{ID: 29, RunAttempt: 1, DisplayTitle: "main-ci / continuous / " + shaB, HeadSHA: shaB, HeadBranch: "main", Event: "push", Status: "in_progress", CreatedAt: t0.Add(1 * time.Minute), RunStartedAt: t0.Add(3 * time.Minute)},
		},
		jobsByAttempt: map[runAttemptKey][]rawJob{
			{runID: 30, attempt: 1}: {{Name: "classify", Status: "completed", Conclusion: conclusionCanceled}},
		},
	}

	dec, err := executeStatus(context.Background(), gh, StatusExecParams{
		Event:             "push",
		Ref:               "refs/heads/main",
		Mode:              ModeContinuous,
		Authoritative:     true,
		RunMatrix:         true,
		HeadSHA:           shaB,
		CurrentRunID:      29,
		CurrentRunAttempt: 1,
		ClassifyResult:    "success",
		LaneResults:       allLanes("success"),
	}, anc)
	if err != nil {
		t.Fatalf("unexpected error: %v", err)
	}
	if dec.Action != StatusAdvanceAndClose || !dec.DispatchedMainRecovery {
		t.Fatalf("expected advance-and-close with DispatchedMainRecovery=true, got %+v", dec)
	}
	if len(gh.dispatchedRefs) != 1 || gh.dispatchedRefs[0] != "main" {
		t.Fatalf("expected single dispatch on main, got %v", gh.dispatchedRefs)
	}

	// Negative control 1: if live main C already has a newer active replacement, do NOT dispatch again.
	gh.dispatchedRefs = nil
	gh.refs["ci/green"] = shaA
	gh.runs = append([]rawWorkflowRun{
		{ID: 31, RunAttempt: 1, DisplayTitle: "main-ci / continuous / " + shaC, HeadSHA: shaC, HeadBranch: "main", Event: "workflow_dispatch", Status: "queued", CreatedAt: t0.Add(4 * time.Minute), RunStartedAt: t0.Add(4 * time.Minute)},
	}, gh.runs...)
	dec2, err := executeStatus(context.Background(), gh, StatusExecParams{
		Event:             "push",
		Ref:               "refs/heads/main",
		Mode:              ModeContinuous,
		Authoritative:     true,
		RunMatrix:         true,
		HeadSHA:           shaB,
		CurrentRunID:      29,
		CurrentRunAttempt: 1,
		ClassifyResult:    "success",
		LaneResults:       allLanes("success"),
	}, anc)
	if err != nil {
		t.Fatalf("unexpected error: %v", err)
	}
	if dec2.DispatchedMainRecovery || len(gh.dispatchedRefs) != 0 {
		t.Fatalf("active replacement for live main must suppress duplicate dispatch, got dec=%+v refs=%v", dec2, gh.dispatchedRefs)
	}

	// Negative control 2: when HeadSHA == MainSHA, never self-dispatch.
	ghSelf := &fakeGH{
		refs: map[string]string{"main": shaC, "ci/green": shaB},
		runs: []rawWorkflowRun{
			{ID: 30, RunAttempt: 1, DisplayTitle: "main-ci / continuous / " + shaC, HeadSHA: shaC, HeadBranch: "main", Event: "push", Status: "completed", Conclusion: conclusionCanceled, CreatedAt: t0.Add(2 * time.Minute), RunStartedAt: t0.Add(2 * time.Minute)},
		},
		jobsByAttempt: map[runAttemptKey][]rawJob{
			{runID: 30, attempt: 1}: {{Name: "classify", Status: "completed", Conclusion: conclusionCanceled}},
		},
	}
	decSelf, err := executeStatus(context.Background(), ghSelf, StatusExecParams{
		Event:             "workflow_dispatch",
		Ref:               "refs/heads/main",
		Mode:              ModeContinuous,
		Authoritative:     true,
		RunMatrix:         true,
		HeadSHA:           shaC,
		CurrentRunID:      31,
		CurrentRunAttempt: 1,
		ClassifyResult:    "success",
		LaneResults:       allLanes("success"),
	}, anc)
	if err != nil {
		t.Fatalf("unexpected error: %v", err)
	}
	if decSelf.DispatchedMainRecovery || len(ghSelf.dispatchedRefs) != 0 {
		t.Fatalf("run already at live main must never self-dispatch, got dec=%+v refs=%v", decSelf, ghSelf.dispatchedRefs)
	}

	// Regression: unrelated job lookup failures (503 on older B or canceled C jobs)
	// MUST NOT suppress displaced-head recovery when ListWorkflowRuns succeeded.
	ghJobErr := &fakeGH{
		refs: map[string]string{
			"main":     shaC,
			"ci/green": shaA,
		},
		compares: map[string]CompareResult{
			shaB + "..." + shaC: {Status: "ahead", AheadBy: 1, TotalCommits: 1, Commits: []string{shaC}},
		},
		runs: []rawWorkflowRun{
			{ID: 30, RunAttempt: 1, DisplayTitle: "main-ci / continuous / " + shaC, HeadSHA: shaC, HeadBranch: "main", Event: "push", Status: "completed", Conclusion: conclusionCanceled, CreatedAt: t0.Add(2 * time.Minute), RunStartedAt: t0.Add(2 * time.Minute)},
			{ID: 29, RunAttempt: 1, DisplayTitle: "main-ci / continuous / " + shaB, HeadSHA: shaB, HeadBranch: "main", Event: "push", Status: "in_progress", CreatedAt: t0.Add(1 * time.Minute), RunStartedAt: t0.Add(3 * time.Minute)},
		},
		jobsErrByRun: map[int64]error{
			30: errors.New("503 jobs temporarily unavailable"),
		},
	}
	decJobErr, err := executeStatus(context.Background(), ghJobErr, StatusExecParams{
		Event:             "push",
		Ref:               "refs/heads/main",
		Mode:              ModeContinuous,
		Authoritative:     true,
		RunMatrix:         true,
		HeadSHA:           shaB,
		CurrentRunID:      29,
		CurrentRunAttempt: 1,
		ClassifyResult:    "success",
		LaneResults:       allLanes("success"),
	}, anc)
	if err != nil {
		t.Fatalf("job lookup error on canceled C must not block advance or recovery dispatch: %v", err)
	}
	if decJobErr.Action != StatusAdvanceAndClose || !decJobErr.DispatchedMainRecovery || len(ghJobErr.dispatchedRefs) != 1 {
		t.Fatalf("expected advance + recovery dispatch despite job lookup 503, got dec=%+v refs=%v", decJobErr, ghJobErr.dispatchedRefs)
	}

	// Regression: if ListWorkflowRuns itself fails while behind main, surface
	// the inability to verify displaced-head recovery as an error.
	ghListErr := &fakeGH{
		refs:    map[string]string{"main": shaC, "ci/green": shaA},
		runsErr: errors.New("503 runs list unavailable"),
	}
	if _, err := executeStatus(context.Background(), ghListErr, StatusExecParams{
		Event:             "push",
		Ref:               "refs/heads/main",
		Mode:              ModeContinuous,
		Authoritative:     true,
		RunMatrix:         true,
		HeadSHA:           shaB,
		CurrentRunID:      29,
		CurrentRunAttempt: 1,
		ClassifyResult:    "success",
		LaneResults:       allLanes("success"),
	}, anc); err == nil {
		t.Fatalf("ListWorkflowRuns error while behind main must surface error for displaced-head check")
	}
}

func TestSuccessfulPartialRetryCannotSupplyCurrentReceipt(t *testing.T) {
	t0 := time.Date(2026, 12, 14, 12, 0, 0, 0, time.UTC)
	failedRace := allSuccessJobsAt("success", t0)
	failedRace[1].Conclusion = "failure"

	// Run 10 attempt 1 failed at t0; run 11 attempt 1 comprehensively recovered
	// at t0+5m; then a reporter-only retry of run 11 (attempt 2 at t0+10m,
	// reusing t0+5m lanes) succeeded. The original recovery still covers the
	// failure, but the partial retry cannot supply a current green receipt.
	reporterRetryJobs := allSuccessJobsAt("success", t0.Add(5*time.Minute))
	reporterRetryJobs[len(reporterRetryJobs)-1].StartedAt = t0.Add(10 * time.Minute)

	gh := &fakeGH{
		refs: map[string]string{
			"main":     shaB,
			"ci/green": shaB,
		},
		runs: []rawWorkflowRun{
			{ID: 11, RunAttempt: 2, DisplayTitle: "main-ci / continuous / " + shaB, HeadSHA: shaB, HeadBranch: "main", Event: "push", Status: "completed", Conclusion: "success", CreatedAt: t0.Add(5 * time.Minute), RunStartedAt: t0.Add(10 * time.Minute)},
			{ID: 10, RunAttempt: 1, DisplayTitle: "main-ci / continuous / " + shaB, HeadSHA: shaB, HeadBranch: "main", Event: "push", Status: "completed", Conclusion: "failure", CreatedAt: t0, RunStartedAt: t0},
		},
		attempts: map[runAttemptKey]rawWorkflowRun{
			{runID: 11, attempt: 1}: {ID: 11, RunAttempt: 1, DisplayTitle: "main-ci / continuous / " + shaB, HeadSHA: shaB, HeadBranch: "main", Event: "push", Status: "completed", Conclusion: "success", CreatedAt: t0.Add(5 * time.Minute), RunStartedAt: t0.Add(5 * time.Minute)},
		},
		jobsByAttempt: map[runAttemptKey][]rawJob{
			{runID: 11, attempt: 2}: reporterRetryJobs,
			{runID: 11, attempt: 1}: allSuccessJobsAt("success", t0.Add(5*time.Minute)),
			{runID: 10, attempt: 1}: failedRace,
		},
	}

	rep := executeHealth(context.Background(), gh, t0.Add(15*time.Minute), DefaultRegistrationGrace)
	if rep.State != HealthUnknown {
		t.Fatalf("reporter-only retry cannot provide fresh evidence, got %+v", rep)
	}

	// Fresh full retry of run 11 (attempt 2) following an initial recovery of
	// an untimed initial failure (run 10 attempt 1, and also while run 10 is
	// actively retrying at attempt 2) MUST retain run 11 attempt 1 so health
	// avoids a stale red result. An active retry at the checkpoint holds until confirmed.
	ghUntimedComp := &fakeGH{
		refs: map[string]string{"main": shaB, "ci/green": shaB},
		runs: []rawWorkflowRun{
			{ID: 11, RunAttempt: 2, DisplayTitle: "main-ci / continuous / " + shaB, HeadSHA: shaB, HeadBranch: "main", Event: "push", Status: "completed", Conclusion: "success", CreatedAt: t0.Add(5 * time.Minute), RunStartedAt: t0.Add(10 * time.Minute)},
			{ID: 10, RunAttempt: 1, DisplayTitle: "main-ci / continuous / " + shaB, HeadSHA: shaB, HeadBranch: "main", Event: "push", Status: "completed", Conclusion: "failure", CreatedAt: t0}, // RunStartedAt intentionally zero
		},
		attempts: map[runAttemptKey]rawWorkflowRun{
			{runID: 11, attempt: 1}: {ID: 11, RunAttempt: 1, DisplayTitle: "main-ci / continuous / " + shaB, HeadSHA: shaB, HeadBranch: "main", Event: "push", Status: "completed", Conclusion: "success", CreatedAt: t0.Add(5 * time.Minute), RunStartedAt: t0.Add(5 * time.Minute)},
		},
		jobsByAttempt: map[runAttemptKey][]rawJob{
			{runID: 11, attempt: 2}: allSuccessJobsAt("success", t0.Add(10*time.Minute)),
			{runID: 11, attempt: 1}: allSuccessJobsAt("success", t0.Add(5*time.Minute)),
			{runID: 10, attempt: 1}: failedRace,
		},
	}
	if repComp := executeHealth(context.Background(), ghUntimedComp, t0.Add(15*time.Minute), DefaultRegistrationGrace); repComp.State != HealthGreen {
		t.Fatalf("fresh full retry of run 11 must retain attempt 1 recovery against untimed initial failure run 10, got %+v", repComp)
	}

	// Same scenario while run 10 is actively retrying at attempt 2 -> pending (not red).
	ghUntimedComp.runs[1] = rawWorkflowRun{ID: 10, RunAttempt: 2, DisplayTitle: "main-ci / continuous / " + shaB, HeadSHA: shaB, HeadBranch: "main", Event: "push", Status: "in_progress", CreatedAt: t0, RunStartedAt: t0.Add(12 * time.Minute)}
	ghUntimedComp.attempts[runAttemptKey{runID: 10, attempt: 1}] = rawWorkflowRun{ID: 10, RunAttempt: 1, DisplayTitle: "main-ci / continuous / " + shaB, HeadSHA: shaB, HeadBranch: "main", Event: "push", Status: "completed", Conclusion: "failure", CreatedAt: t0}
	if repPend := executeHealth(context.Background(), ghUntimedComp, t0.Add(15*time.Minute), DefaultRegistrationGrace); repPend.State != HealthUnknown {
		t.Fatalf("run 11 cannot supply a receipt for the later retry of run 10, got %+v", repPend)
	}
}
