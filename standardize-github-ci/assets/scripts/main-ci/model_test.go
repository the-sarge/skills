package main

import (
	"slices"
	"strings"
	"testing"
	"time"
)

const (
	shaA = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
	shaB = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
	shaC = "cccccccccccccccccccccccccccccccccccccccc"
	shaD = "dddddddddddddddddddddddddddddddddddddddd"
	shaE = "eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee"
	shaX = "1111111111111111111111111111111111111111" // off-main feature commit
)

// linearAncestry returns an ancestry oracle for an ordered chain A -> B -> C -> D -> E.
func linearAncestry(chain ...string) AncestryFunc {
	index := make(map[string]int, len(chain))
	for i, sha := range chain {
		index[strings.ToLower(sha)] = i
	}
	return func(ancestor, descendant string) (bool, error) {
		a, okA := index[strings.ToLower(ancestor)]
		d, okD := index[strings.ToLower(descendant)]
		if !okA || !okD {
			return false, nil
		}
		return a <= d, nil
	}
}

func allLanes(result string) map[string]string {
	m := make(map[string]string, len(ValidationLanes))
	for _, lane := range ValidationLanes {
		m[lane] = result
	}
	return m
}

func TestEvaluateClassify(t *testing.T) {
	anc := linearAncestry(shaA, shaB, shaC, shaD)
	t0 := time.Date(2026, 12, 14, 8, 0, 0, 0, time.UTC)

	tests := []struct {
		name      string
		in        ClassifyInput
		wantMode  ExecutionMode
		wantAuth  bool
		wantRun   bool
		wantSHA   string
		wantError bool
	}{
		{
			name: "first deployment without ci/green runs full matrix authoritatively",
			in: ClassifyInput{
				Event:   "push",
				Ref:     "refs/heads/main",
				HeadSHA: shaA,
			},
			wantMode: ModeContinuous,
			wantAuth: true,
			wantRun:  true,
			wantSHA:  shaA,
		},
		{
			name: "docs-only push after verified head skips matrix",
			in: ClassifyInput{
				Event:                    "push",
				Ref:                      "refs/heads/main",
				HeadSHA:                  shaB,
				VerifiedSHA:              shaA,
				VerifiedIsAncestorOfHead: true,
				DocsOnlySinceVerified:    true,
				Ancestry:                 anc,
			},
			wantMode: ModeContinuous,
			wantAuth: true,
			wantRun:  false,
			wantSHA:  shaB,
		},
		{
			name: "docs-only push after failed code change runs full matrix",
			in: ClassifyInput{
				Event:                    "push",
				Ref:                      "refs/heads/main",
				HeadSHA:                  shaC,
				VerifiedSHA:              shaA,
				VerifiedIsAncestorOfHead: true,
				DocsOnlySinceVerified:    true,
				Runs: []WorkflowRun{
					{ID: 10, HeadSHA: shaB, Status: "completed", Conclusion: "failure", CreatedAt: t0, Authoritative: true},
				},
				Ancestry: anc,
			},
			wantMode: ModeContinuous,
			wantAuth: true,
			wantRun:  true,
			wantSHA:  shaC,
		},
		{
			name: "docs-only push with open incident runs full matrix",
			in: ClassifyInput{
				Event:                    "push",
				Ref:                      "refs/heads/main",
				HeadSHA:                  shaB,
				VerifiedSHA:              shaA,
				VerifiedIsAncestorOfHead: true,
				DocsOnlySinceVerified:    true,
				OpenIncidents:            []IncidentSummary{{Number: 42, Title: "main-ci red"}},
				Ancestry:                 anc,
			},
			wantMode: ModeContinuous,
			wantAuth: true,
			wantRun:  true,
			wantSHA:  shaB,
		},
		{
			name: "manual dispatch on main without release_commit is authoritative full recovery",
			in: ClassifyInput{
				Event:                    "workflow_dispatch",
				Ref:                      "refs/heads/main",
				HeadSHA:                  shaB,
				VerifiedSHA:              shaA,
				VerifiedIsAncestorOfHead: true,
				DocsOnlySinceVerified:    true,
				Ancestry:                 anc,
			},
			wantMode: ModeContinuous,
			wantAuth: true,
			wantRun:  true,
			wantSHA:  shaB,
		},
		{
			name: "manual dispatch on feature branch is diagnostic non-authoritative",
			in: ClassifyInput{
				Event:   "workflow_dispatch",
				Ref:     "refs/heads/feat/experiment",
				HeadSHA: shaX,
			},
			wantMode: ModeDiagnostic,
			wantAuth: false,
			wantRun:  true,
			wantSHA:  shaX,
		},
		{
			name: "explicit release verification targets immutable ancestor without mutating trunk",
			in: ClassifyInput{
				Event:                   "workflow_dispatch",
				Ref:                     "refs/heads/main",
				HeadSHA:                 shaD,
				ReleaseCommit:           shaB,
				ResolvedReleaseSHA:      shaB,
				ReleaseIsAncestorOfMain: true,
			},
			wantMode: ModeReleaseVerify,
			wantAuth: false,
			wantRun:  true,
			wantSHA:  shaB,
		},
		{
			name: "explicit release verification rejects dispatch from non-main branch",
			in: ClassifyInput{
				Event:                   "workflow_dispatch",
				Ref:                     "refs/heads/feat/bypass",
				HeadSHA:                 shaX,
				ReleaseCommit:           shaB,
				ResolvedReleaseSHA:      shaB,
				ReleaseIsAncestorOfMain: true,
			},
			wantError: true,
		},
		{
			name: "whitespace-only release_commit fails closed instead of running continuous",
			in: ClassifyInput{
				Event:         "workflow_dispatch",
				Ref:           "refs/heads/main",
				HeadSHA:       shaD,
				ReleaseCommit: "   ",
			},
			wantError: true,
		},
		{
			name: "explicit release verification rejects commit not on main",
			in: ClassifyInput{
				Event:                   "workflow_dispatch",
				Ref:                     "refs/heads/main",
				HeadSHA:                 shaD,
				ReleaseCommit:           shaX,
				ResolvedReleaseSHA:      shaX,
				ReleaseIsAncestorOfMain: false,
			},
			wantError: true,
		},
	}

	for _, tc := range tests {
		t.Run(tc.name, func(t *testing.T) {
			got, err := EvaluateClassify(tc.in)
			if tc.wantError {
				if err == nil {
					t.Fatalf("expected error, got %+v", got)
				}
				return
			}
			if err != nil {
				t.Fatalf("unexpected error: %v", err)
			}
			if got.Mode != tc.wantMode || got.Authoritative != tc.wantAuth || got.RunMatrix != tc.wantRun || got.CheckoutSHA != tc.wantSHA {
				t.Fatalf("got %+v, want mode=%s auth=%v run=%v sha=%s", got, tc.wantMode, tc.wantAuth, tc.wantRun, tc.wantSHA)
			}
		})
	}
}

func TestEvaluateStatus(t *testing.T) {
	anc := linearAncestry(shaA, shaB, shaC, shaD)
	t0 := time.Date(2026, 12, 14, 8, 0, 0, 0, time.UTC)

	tests := []struct {
		name        string
		in          StatusInput
		wantAction  StatusAction
		wantCreate  bool
		wantAdvance bool
		wantClose   bool
		wantFailed  []string
		wantError   bool
	}{
		{
			name: "diagnostic run never mutates trunk health",
			in: StatusInput{
				Mode:           ModeDiagnostic,
				Authoritative:  false,
				RunMatrix:      true,
				HeadSHA:        shaX,
				ClassifyResult: "success",
				LaneResults:    allLanes("failure"),
			},
			wantAction: StatusNoOp,
		},
		{
			name: "release-verify run never mutates trunk health",
			in: StatusInput{
				Mode:           ModeReleaseVerify,
				Authoritative:  false,
				RunMatrix:      true,
				HeadSHA:        shaB,
				VerifiedSHA:    shaD,
				ClassifyResult: "success",
				LaneResults:    allLanes("success"),
			},
			wantAction: StatusNoOp,
		},
		{
			name: "first comprehensive pass creates ci/green",
			in: StatusInput{
				Mode:           ModeContinuous,
				Authoritative:  true,
				RunMatrix:      true,
				HeadSHA:        shaA,
				MainSHA:        shaA,
				ClassifyResult: "success",
				LaneResults:    allLanes("success"),
				Ancestry:       anc,
			},
			wantAction: StatusAdvanceAndClose,
			wantCreate: true,
		},
		{
			name: "newer comprehensive pass fast-forwards ci/green and closes open incident",
			in: StatusInput{
				Mode:           ModeContinuous,
				Authoritative:  true,
				RunMatrix:      true,
				HeadSHA:        shaC,
				MainSHA:        shaC,
				VerifiedSHA:    shaA,
				ClassifyResult: "success",
				LaneResults:    allLanes("success"),
				OpenIncidents:  []IncidentSummary{{Number: 99, Title: "main-ci red"}},
				Ancestry:       anc,
			},
			wantAction:  StatusAdvanceAndClose,
			wantAdvance: true,
			wantClose:   true,
		},
		{
			name: "rerun of older successful commit never moves ci/green backward or closes incident",
			in: StatusInput{
				Mode:           ModeContinuous,
				Authoritative:  true,
				RunMatrix:      true,
				HeadSHA:        shaA,
				MainSHA:        shaD,
				VerifiedSHA:    shaC,
				ClassifyResult: "success",
				LaneResults:    allLanes("success"),
				OpenIncidents:  []IncidentSummary{{Number: 99, Title: "main-ci red"}},
				Ancestry:       anc,
			},
			wantAction: StatusNoOp,
		},
		{
			name: "older failure completing after newer recovery is ignored",
			in: StatusInput{
				Mode:           ModeContinuous,
				Authoritative:  true,
				RunMatrix:      true,
				HeadSHA:        shaB,
				MainSHA:        shaD,
				VerifiedSHA:    shaC,
				ClassifyResult: "success",
				LaneResults: func() map[string]string {
					m := allLanes("success")
					m["main-windows"] = "failure"
					return m
				}(),
				Ancestry: anc,
			},
			wantAction: StatusNoOp,
		},
		{
			name: "real failure after ci/green records failure",
			in: StatusInput{
				Mode:           ModeContinuous,
				Authoritative:  true,
				RunMatrix:      true,
				HeadSHA:        shaC,
				MainSHA:        shaC,
				VerifiedSHA:    shaB,
				ClassifyResult: "success",
				LaneResults: func() map[string]string {
					m := allLanes("success")
					m["main-race"] = "failure"
					return m
				}(),
				Ancestry: anc,
			},
			wantAction: StatusRecordFailure,
			wantFailed: []string{"main-race"},
		},
		{
			name: "docs-only skipped run leaves ci/green untouched and never closes incidents",
			in: StatusInput{
				Mode:           ModeContinuous,
				Authoritative:  true,
				RunMatrix:      false,
				HeadSHA:        shaC,
				MainSHA:        shaC,
				VerifiedSHA:    shaB,
				ClassifyResult: "success",
				LaneResults:    allLanes("skipped"),
				Ancestry:       anc,
			},
			wantAction: StatusNoOp,
		},
		{
			name: "comprehensive pass covering B does not close incident if newer failure at C is unresolved",
			in: StatusInput{
				Mode:           ModeContinuous,
				Authoritative:  true,
				RunMatrix:      true,
				HeadSHA:        shaB,
				MainSHA:        shaC,
				VerifiedSHA:    shaA,
				ClassifyResult: "success",
				LaneResults:    allLanes("success"),
				OpenIncidents:  []IncidentSummary{{Number: 77, Title: "main-ci red"}},
				Runs: []WorkflowRun{
					{ID: 20, HeadSHA: shaC, Status: "completed", Conclusion: "failure", CreatedAt: t0, Authoritative: true},
				},
				Ancestry: anc,
			},
			wantAction:  StatusAdvanceAndClose,
			wantAdvance: true,
			wantClose:   false,
		},
		{
			name: "canceled run without failures is no-op",
			in: StatusInput{
				Mode:           ModeContinuous,
				Authoritative:  true,
				RunMatrix:      true,
				HeadSHA:        shaC,
				MainSHA:        shaC,
				VerifiedSHA:    shaB,
				ClassifyResult: "success",
				LaneResults:    allLanes(conclusionCanceled),
				Ancestry:       anc,
			},
			wantAction: StatusNoOp,
		},
	}

	for _, tc := range tests {
		t.Run(tc.name, func(t *testing.T) {
			got, err := EvaluateStatus(tc.in)
			if tc.wantError {
				if err == nil {
					t.Fatalf("expected error, got %+v", got)
				}
				return
			}
			if err != nil {
				t.Fatalf("unexpected error: %v", err)
			}
			if got.Action != tc.wantAction || got.CreateVerified != tc.wantCreate || got.AdvanceVerified != tc.wantAdvance || got.CloseIncidents != tc.wantClose || !slices.Equal(got.FailedLanes, tc.wantFailed) {
				t.Fatalf("got %+v, want action=%s create=%v advance=%v close=%v failed=%v", got, tc.wantAction, tc.wantCreate, tc.wantAdvance, tc.wantClose, tc.wantFailed)
			}
		})
	}
}

func TestEvaluateHealthEdgeCases(t *testing.T) {
	anc := linearAncestry(shaA, shaB, shaC, shaD, shaE)
	baseTime := time.Date(2026, 12, 14, 10, 0, 0, 0, time.UTC)
	verified := func(sha string) WorkflowRun {
		return WorkflowRun{ID: 101, RunAttempt: 1, HeadSHA: sha, Status: "completed", Conclusion: "success", CreatedAt: baseTime.Add(-time.Hour), Authoritative: true, ExecutedMatrix: true, MatrixAllSucceeded: true, ReportStatusConclusion: "success"}
	}
	tests := []struct {
		name      string
		in        HealthInput
		wantState HealthState
	}{
		{
			name: "1. previously failed run followed by successful comprehensive run covering it -> green",
			in: HealthInput{
				MainSHA:                  shaC,
				VerifiedSHA:              shaC,
				VerifiedIsAncestorOfMain: true,
				Runs: []WorkflowRun{
					{ID: 1, HeadSHA: shaB, Status: "completed", Conclusion: "failure", CreatedAt: baseTime, Authoritative: true, ExecutedMatrix: true, ReportStatusConclusion: "success"},
					{ID: 2, HeadSHA: shaC, Status: "completed", Conclusion: "success", CreatedAt: baseTime.Add(5 * time.Minute), Authoritative: true, ExecutedMatrix: true, MatrixAllSucceeded: true, ReportStatusConclusion: "success"},
				},
				Ancestry: anc,
				Now:      baseTime.Add(10 * time.Minute),
			},
			wantState: HealthGreen,
		},
		{
			name: "2. previously failed run followed by newer pending run -> remain red",
			in: HealthInput{
				MainSHA:                  shaC,
				VerifiedSHA:              shaA,
				VerifiedIsAncestorOfMain: true,
				UnverifiedCommits:        2,
				Runs: []WorkflowRun{
					{ID: 1, HeadSHA: shaB, Status: "completed", Conclusion: "failure", CreatedAt: baseTime, Authoritative: true, ExecutedMatrix: true, ReportStatusConclusion: "success"},
					{ID: 2, HeadSHA: shaC, Status: "in_progress", CreatedAt: baseTime.Add(5 * time.Minute), Authoritative: true},
				},
				Ancestry: anc,
				Now:      baseTime.Add(6 * time.Minute),
			},
			wantState: HealthRed,
		},
		{
			name: "3. pending run superseded by newer pending run -> remain pending",
			in: HealthInput{
				MainSHA:                  shaC,
				VerifiedSHA:              shaA,
				VerifiedIsAncestorOfMain: true,
				UnverifiedCommits:        2,
				Runs: []WorkflowRun{
					verified(shaA),
					{ID: 1, HeadSHA: shaB, Status: "completed", Conclusion: conclusionCanceled, CreatedAt: baseTime, Authoritative: true},
					{ID: 2, HeadSHA: shaC, Status: "queued", CreatedAt: baseTime.Add(time.Minute), Authoritative: true},
				},
				Ancestry: anc,
				Now:      baseTime.Add(2 * time.Minute),
			},
			wantState: HealthPending,
		},
		{
			name: "4. latest authoritative run canceled without replacement -> unknown",
			in: HealthInput{
				MainSHA:                  shaB,
				VerifiedSHA:              shaA,
				VerifiedIsAncestorOfMain: true,
				UnverifiedCommits:        1,
				Runs: []WorkflowRun{
					{ID: 1, HeadSHA: shaB, Status: "completed", Conclusion: conclusionCanceled, CreatedAt: baseTime, Authoritative: true},
				},
				Ancestry: anc,
				Now:      baseTime.Add(5 * time.Minute),
			},
			wantState: HealthUnknown,
		},
		{
			name: "5. older successful run rerun after newer failure -> remain red",
			in: HealthInput{
				MainSHA:                  shaC,
				VerifiedSHA:              shaA,
				VerifiedIsAncestorOfMain: true,
				UnverifiedCommits:        2,
				Runs: []WorkflowRun{
					{ID: 1, HeadSHA: shaB, Status: "completed", Conclusion: "failure", CreatedAt: baseTime, Authoritative: true, ExecutedMatrix: true, ReportStatusConclusion: "success"},
					{ID: 2, HeadSHA: shaA, Status: "completed", Conclusion: "success", CreatedAt: baseTime.Add(10 * time.Minute), Authoritative: true, ExecutedMatrix: true, MatrixAllSucceeded: true, ReportStatusConclusion: "success"},
				},
				Ancestry: anc,
				Now:      baseTime.Add(15 * time.Minute),
			},
			wantState: HealthRed,
		},
		{
			name: "6. older failure rerun after newer recovery -> ignore stale failure (green)",
			in: HealthInput{
				MainSHA:                  shaC,
				VerifiedSHA:              shaC,
				VerifiedIsAncestorOfMain: true,
				Runs: []WorkflowRun{
					{ID: 1, HeadSHA: shaC, Status: "completed", Conclusion: "success", CreatedAt: baseTime, Authoritative: true, ExecutedMatrix: true, MatrixAllSucceeded: true, ReportStatusConclusion: "success"},
					{ID: 2, HeadSHA: shaB, Status: "completed", Conclusion: "failure", CreatedAt: baseTime.Add(10 * time.Minute), Authoritative: true, ExecutedMatrix: true, ReportStatusConclusion: "success"},
				},
				Ancestry: anc,
				Now:      baseTime.Add(15 * time.Minute),
			},
			wantState: HealthGreen,
		},
		{
			name: "7. main advances within registration grace before GitHub registers run -> pending",
			in: HealthInput{
				Runs:                     []WorkflowRun{verified(shaA)},
				MainSHA:                  shaB,
				MainHeadCommitTime:       baseTime.Add(9 * time.Minute),
				VerifiedSHA:              shaA,
				VerifiedIsAncestorOfMain: true,
				UnverifiedCommits:        1,
				Ancestry:                 anc,
				Now:                      baseTime.Add(10 * time.Minute),
				RegistrationGrace:        2 * time.Minute,
			},
			wantState: HealthPending,
		},
		{
			name: "8. no workflow ever registers for new head beyond grace -> unknown",
			in: HealthInput{
				MainSHA:                  shaB,
				MainHeadCommitTime:       baseTime,
				VerifiedSHA:              shaA,
				VerifiedIsAncestorOfMain: true,
				UnverifiedCommits:        1,
				Ancestry:                 anc,
				Now:                      baseTime.Add(10 * time.Minute),
				RegistrationGrace:        2 * time.Minute,
			},
			wantState: HealthUnknown,
		},
		{
			name: "9. docs-only change follows verified head -> green after successful classification",
			in: HealthInput{
				MainSHA:                  shaB,
				VerifiedSHA:              shaA,
				VerifiedIsAncestorOfMain: true,
				DocsOnlySinceVerified:    true,
				UnverifiedCommits:        1,
				Runs: []WorkflowRun{
					verified(shaA),
					{ID: 3, HeadSHA: shaB, Status: "completed", Conclusion: "success", CreatedAt: baseTime, Authoritative: true, DocsConfirmed: true, ExecutedMatrix: false, ReportStatusConclusion: "success"},
				},
				Ancestry: anc,
				Now:      baseTime.Add(5 * time.Minute),
			},
			wantState: HealthGreen,
		},
		{
			name: "10. reporter fails after advancing ci/green -> unknown until reconciled",
			in: HealthInput{
				MainSHA:                  shaB,
				VerifiedSHA:              shaB,
				VerifiedIsAncestorOfMain: true,
				Runs: []WorkflowRun{
					{ID: 4, HeadSHA: shaB, Status: "completed", Conclusion: "failure", CreatedAt: baseTime, Authoritative: true, ExecutedMatrix: true, MatrixAllSucceeded: true, ReportStatusConclusion: "failure"},
				},
				Ancestry: anc,
				Now:      baseTime.Add(5 * time.Minute),
			},
			wantState: HealthUnknown,
		},
		{
			name: "10b. reporter failure at shaB reconciled by newer passing run at same shaB -> green",
			in: HealthInput{
				MainSHA:                  shaB,
				VerifiedSHA:              shaB,
				VerifiedIsAncestorOfMain: true,
				Runs: []WorkflowRun{
					{ID: 4, HeadSHA: shaB, Status: "completed", Conclusion: "failure", CreatedAt: baseTime, Authoritative: true, ExecutedMatrix: true, MatrixAllSucceeded: true, ReportStatusConclusion: "failure"},
					{ID: 5, HeadSHA: shaB, Status: "completed", Conclusion: "success", CreatedAt: baseTime.Add(5 * time.Minute), Authoritative: true, ExecutedMatrix: true, MatrixAllSucceeded: true, ReportStatusConclusion: "success"},
				},
				Ancestry: anc,
				Now:      baseTime.Add(10 * time.Minute),
			},
			wantState: HealthGreen,
		},
		{
			name: "10c. partially canceled run with a failed lane -> red",
			in: HealthInput{
				MainSHA:                  shaB,
				VerifiedSHA:              shaA,
				VerifiedIsAncestorOfMain: true,
				UnverifiedCommits:        1,
				Runs: []WorkflowRun{
					{ID: 6, HeadSHA: shaB, Status: "completed", Conclusion: conclusionCanceled, AnyLaneFailed: true, CreatedAt: baseTime, Authoritative: true, ReportStatusConclusion: "success"},
				},
				Ancestry: anc,
				Now:      baseTime.Add(5 * time.Minute),
			},
			wantState: HealthRed,
		},
		{
			name: "11. red issue manually closed while validation remains red -> remain red",
			in: HealthInput{
				MainSHA:                  shaB,
				VerifiedSHA:              shaA,
				VerifiedIsAncestorOfMain: true,
				UnverifiedCommits:        1,
				OpenIncidents:            nil, // manually closed
				Runs: []WorkflowRun{
					{ID: 5, HeadSHA: shaB, Status: "completed", Conclusion: "failure", CreatedAt: baseTime, Authoritative: true, ExecutedMatrix: true, ReportStatusConclusion: "success"},
				},
				Ancestry: anc,
				Now:      baseTime.Add(5 * time.Minute),
			},
			wantState: HealthRed,
		},
		{
			name: "12. first deployment without ci/green -> unknown",
			in: HealthInput{
				MainSHA:  shaA,
				Ancestry: anc,
				Now:      baseTime,
			},
			wantState: HealthUnknown,
		},
		{
			name: "13. pass then fail at verified SHA -> red",
			in: HealthInput{
				MainSHA:                  shaB,
				VerifiedSHA:              shaB,
				VerifiedIsAncestorOfMain: true,
				Runs: []WorkflowRun{
					{ID: 10, RunAttempt: 1, HeadSHA: shaB, Status: "completed", Conclusion: "success", CreatedAt: baseTime, RunStartedAt: baseTime, Authoritative: true, ExecutedMatrix: true, MatrixAllSucceeded: true, ReportStatusConclusion: "success"},
					{ID: 11, RunAttempt: 1, HeadSHA: shaB, Status: "completed", Conclusion: "failure", CreatedAt: baseTime.Add(5 * time.Minute), RunStartedAt: baseTime.Add(5 * time.Minute), Authoritative: true, ExecutedMatrix: true, AnyLaneFailed: true, ReportStatusConclusion: "success"},
				},
				Ancestry: anc,
				Now:      baseTime.Add(10 * time.Minute),
			},
			wantState: HealthRed,
		},
		{
			name: "14. pass then fail then comprehensive pass at verified SHA -> green",
			in: HealthInput{
				MainSHA:                  shaB,
				VerifiedSHA:              shaB,
				VerifiedIsAncestorOfMain: true,
				Runs: []WorkflowRun{
					{ID: 10, RunAttempt: 1, HeadSHA: shaB, Status: "completed", Conclusion: "success", CreatedAt: baseTime, RunStartedAt: baseTime, Authoritative: true, ExecutedMatrix: true, MatrixAllSucceeded: true, ReportStatusConclusion: "success"},
					{ID: 11, RunAttempt: 1, HeadSHA: shaB, Status: "completed", Conclusion: "failure", CreatedAt: baseTime.Add(5 * time.Minute), RunStartedAt: baseTime.Add(5 * time.Minute), Authoritative: true, ExecutedMatrix: true, AnyLaneFailed: true, ReportStatusConclusion: "success"},
					{ID: 12, RunAttempt: 1, HeadSHA: shaB, Status: "completed", Conclusion: "success", CreatedAt: baseTime.Add(10 * time.Minute), RunStartedAt: baseTime.Add(10 * time.Minute), Authoritative: true, ExecutedMatrix: true, MatrixAllSucceeded: true, ReportStatusConclusion: "success"},
				},
				Ancestry: anc,
				Now:      baseTime.Add(15 * time.Minute),
			},
			wantState: HealthGreen,
		},
		{
			name: "15. same-run retry failure at verified SHA -> red",
			in: HealthInput{
				MainSHA:                  shaB,
				VerifiedSHA:              shaB,
				VerifiedIsAncestorOfMain: true,
				Runs: []WorkflowRun{
					{ID: 10, RunAttempt: 1, HeadSHA: shaB, Status: "completed", Conclusion: "success", CreatedAt: baseTime, RunStartedAt: baseTime, Authoritative: true, ExecutedMatrix: true, MatrixAllSucceeded: true, ReportStatusConclusion: "success"},
					{ID: 10, RunAttempt: 2, HeadSHA: shaB, Status: "completed", Conclusion: "failure", CreatedAt: baseTime, RunStartedAt: baseTime.Add(5 * time.Minute), Authoritative: true, ExecutedMatrix: true, AnyLaneFailed: true, ReportStatusConclusion: "success"},
				},
				Ancestry: anc,
				Now:      baseTime.Add(10 * time.Minute),
			},
			wantState: HealthRed,
		},
		{
			name: "16. same-run retry pass recovers prior attempt failure at verified SHA -> green",
			in: HealthInput{
				MainSHA:                  shaB,
				VerifiedSHA:              shaB,
				VerifiedIsAncestorOfMain: true,
				Runs: []WorkflowRun{
					{ID: 10, RunAttempt: 1, HeadSHA: shaB, Status: "completed", Conclusion: "failure", CreatedAt: baseTime, RunStartedAt: baseTime, Authoritative: true, ExecutedMatrix: true, AnyLaneFailed: true, ReportStatusConclusion: "success"},
					{ID: 10, RunAttempt: 2, HeadSHA: shaB, Status: "completed", Conclusion: "success", CreatedAt: baseTime, RunStartedAt: baseTime.Add(5 * time.Minute), MinLaneStartedAt: baseTime.Add(5 * time.Minute), Authoritative: true, ExecutedMatrix: true, MatrixAllSucceeded: true, ReportStatusConclusion: "success"},
				},
				Ancestry: anc,
				Now:      baseTime.Add(10 * time.Minute),
			},
			wantState: HealthGreen,
		},
		{
			name: "17. unreplaced cancellation after comprehensive pass at verified SHA -> unknown",
			in: HealthInput{
				MainSHA:                  shaB,
				VerifiedSHA:              shaB,
				VerifiedIsAncestorOfMain: true,
				Runs: []WorkflowRun{
					{ID: 10, HeadSHA: shaB, Status: "completed", Conclusion: "success", CreatedAt: baseTime, Authoritative: true, ExecutedMatrix: true, MatrixAllSucceeded: true, ReportStatusConclusion: "success"},
					{ID: 11, HeadSHA: shaB, Status: "completed", Conclusion: conclusionCanceled, CreatedAt: baseTime.Add(5 * time.Minute), Authoritative: true},
				},
				Ancestry: anc,
				Now:      baseTime.Add(10 * time.Minute),
			},
			wantState: HealthUnknown,
		},
		{
			name: "18. cancellation after comprehensive pass with active replacement at checkpoint -> unknown",
			in: HealthInput{
				MainSHA:                  shaB,
				VerifiedSHA:              shaB,
				VerifiedIsAncestorOfMain: true,
				Runs: []WorkflowRun{
					{ID: 10, HeadSHA: shaB, Status: "completed", Conclusion: "success", CreatedAt: baseTime, Authoritative: true, ExecutedMatrix: true, MatrixAllSucceeded: true, ReportStatusConclusion: "success"},
					{ID: 11, HeadSHA: shaB, Status: "completed", Conclusion: conclusionCanceled, CreatedAt: baseTime.Add(5 * time.Minute), Authoritative: true},
					{ID: 12, HeadSHA: shaB, Status: "in_progress", CreatedAt: baseTime.Add(6 * time.Minute), Authoritative: true},
				},
				Ancestry: anc,
				Now:      baseTime.Add(10 * time.Minute),
			},
			wantState: HealthUnknown,
		},
		{
			name: "19. unreplaced cancellation after inherited docs-only pass -> unknown",
			in: HealthInput{
				MainSHA:                  shaC,
				VerifiedSHA:              shaB,
				VerifiedIsAncestorOfMain: true,
				DocsOnlySinceVerified:    true,
				UnverifiedCommits:        1,
				Runs: []WorkflowRun{
					{ID: 20, HeadSHA: shaC, Status: "completed", Conclusion: "success", CreatedAt: baseTime, Authoritative: true, ExecutedMatrix: false, ReportStatusConclusion: "success"},
					{ID: 21, HeadSHA: shaC, Status: "completed", Conclusion: conclusionCanceled, CreatedAt: baseTime.Add(5 * time.Minute), Authoritative: true},
				},
				Ancestry: anc,
				Now:      baseTime.Add(10 * time.Minute),
			},
			wantState: HealthUnknown,
		},
		{
			name: "20. cancellation after docs-only pass with completed replacement -> green",
			in: HealthInput{
				MainSHA:                  shaC,
				VerifiedSHA:              shaB,
				VerifiedIsAncestorOfMain: true,
				DocsOnlySinceVerified:    true,
				UnverifiedCommits:        1,
				Runs: []WorkflowRun{
					verified(shaB),
					{ID: 20, HeadSHA: shaC, Status: "completed", Conclusion: "success", CreatedAt: baseTime, Authoritative: true, DocsConfirmed: true, ExecutedMatrix: false, ReportStatusConclusion: "success"},
					{ID: 21, HeadSHA: shaC, Status: "completed", Conclusion: conclusionCanceled, CreatedAt: baseTime.Add(5 * time.Minute), Authoritative: true},
					{ID: 22, HeadSHA: shaC, Status: "completed", Conclusion: "success", CreatedAt: baseTime.Add(6 * time.Minute), Authoritative: true, DocsConfirmed: true, ExecutedMatrix: false, ReportStatusConclusion: "success"},
				},
				Ancestry: anc,
				Now:      baseTime.Add(10 * time.Minute),
			},
			wantState: HealthGreen,
		},
		{
			name: "21. cancellation with failed lane after comprehensive pass -> red",
			in: HealthInput{
				MainSHA:                  shaB,
				VerifiedSHA:              shaB,
				VerifiedIsAncestorOfMain: true,
				Runs: []WorkflowRun{
					{ID: 10, HeadSHA: shaB, Status: "completed", Conclusion: "success", CreatedAt: baseTime, Authoritative: true, ExecutedMatrix: true, MatrixAllSucceeded: true, ReportStatusConclusion: "success"},
					{ID: 11, HeadSHA: shaB, Status: "completed", Conclusion: conclusionCanceled, AnyLaneFailed: true, CreatedAt: baseTime.Add(5 * time.Minute), Authoritative: true},
				},
				Ancestry: anc,
				Now:      baseTime.Add(10 * time.Minute),
			},
			wantState: HealthRed,
		},
		{
			name: "22. older active run does NOT mask newer unreplaced cancellation on verified head -> unknown",
			in: HealthInput{
				MainSHA:                  shaB,
				VerifiedSHA:              shaB,
				VerifiedIsAncestorOfMain: true,
				Runs: []WorkflowRun{
					{ID: 10, HeadSHA: shaB, Status: "completed", Conclusion: "success", CreatedAt: baseTime, RunStartedAt: baseTime, Authoritative: true, ExecutedMatrix: true, MatrixAllSucceeded: true, ReportStatusConclusion: "success"},
					{ID: 11, HeadSHA: shaB, Status: "in_progress", CreatedAt: baseTime.Add(5 * time.Minute), RunStartedAt: baseTime.Add(5 * time.Minute), Authoritative: true},
					{ID: 12, HeadSHA: shaB, Status: "completed", Conclusion: conclusionCanceled, CreatedAt: baseTime.Add(6 * time.Minute), RunStartedAt: baseTime.Add(6 * time.Minute), Authoritative: true},
				},
				Ancestry: anc,
				Now:      baseTime.Add(10 * time.Minute),
			},
			wantState: HealthUnknown,
		},
		{
			name: "23. older active run does NOT mask newer unreplaced cancellation on docs-only head -> unknown",
			in: HealthInput{
				MainSHA:                  shaC,
				VerifiedSHA:              shaB,
				VerifiedIsAncestorOfMain: true,
				DocsOnlySinceVerified:    true,
				UnverifiedCommits:        1,
				Runs: []WorkflowRun{
					{ID: 20, HeadSHA: shaC, Status: "completed", Conclusion: "success", CreatedAt: baseTime, RunStartedAt: baseTime, Authoritative: true, ExecutedMatrix: false, ReportStatusConclusion: "success"},
					{ID: 21, HeadSHA: shaC, Status: "in_progress", CreatedAt: baseTime.Add(5 * time.Minute), RunStartedAt: baseTime.Add(5 * time.Minute), Authoritative: true},
					{ID: 22, HeadSHA: shaC, Status: "completed", Conclusion: conclusionCanceled, CreatedAt: baseTime.Add(6 * time.Minute), RunStartedAt: baseTime.Add(6 * time.Minute), Authoritative: true},
				},
				Ancestry: anc,
				Now:      baseTime.Add(10 * time.Minute),
			},
			wantState: HealthUnknown,
		},
		{
			name: "24. retry failure of older run ID without run_started_at is NOT masked by newer run ID pass -> red",
			in: HealthInput{
				MainSHA:                  shaB,
				VerifiedSHA:              shaB,
				VerifiedIsAncestorOfMain: true,
				Runs: []WorkflowRun{
					{ID: 10, RunAttempt: 2, HeadSHA: shaB, Status: "completed", Conclusion: "failure", CreatedAt: baseTime, Authoritative: true, ExecutedMatrix: true, AnyLaneFailed: true, ReportStatusConclusion: "success"},
					{ID: 11, RunAttempt: 1, HeadSHA: shaB, Status: "completed", Conclusion: "success", CreatedAt: baseTime.Add(5 * time.Minute), RunStartedAt: baseTime.Add(5 * time.Minute), Authoritative: true, ExecutedMatrix: true, MatrixAllSucceeded: true, ReportStatusConclusion: "success"},
				},
				Ancestry: anc,
				Now:      baseTime.Add(10 * time.Minute),
			},
			wantState: HealthRed,
		},
		{
			name: "25. verified head: canceled untimed retry vs competing pass -> unknown",
			in: HealthInput{
				MainSHA:                  shaB,
				VerifiedSHA:              shaB,
				VerifiedIsAncestorOfMain: true,
				Runs: []WorkflowRun{
					{ID: 10, RunAttempt: 2, HeadSHA: shaB, Status: "completed", Conclusion: conclusionCanceled, CreatedAt: baseTime, Authoritative: true},
					{ID: 11, RunAttempt: 1, HeadSHA: shaB, Status: "completed", Conclusion: "success", CreatedAt: baseTime.Add(5 * time.Minute), RunStartedAt: baseTime.Add(5 * time.Minute), Authoritative: true, ExecutedMatrix: true, MatrixAllSucceeded: true, ReportStatusConclusion: "success"},
				},
				Ancestry: anc,
				Now:      baseTime.Add(10 * time.Minute),
			},
			wantState: HealthUnknown,
		},
		{
			name: "26. verified head: canceled untimed retry vs competing active run -> unknown",
			in: HealthInput{
				MainSHA:                  shaB,
				VerifiedSHA:              shaB,
				VerifiedIsAncestorOfMain: true,
				Runs: []WorkflowRun{
					{ID: 10, RunAttempt: 2, HeadSHA: shaB, Status: "completed", Conclusion: conclusionCanceled, CreatedAt: baseTime, Authoritative: true},
					{ID: 11, RunAttempt: 1, HeadSHA: shaB, Status: "in_progress", CreatedAt: baseTime.Add(5 * time.Minute), RunStartedAt: baseTime.Add(5 * time.Minute), Authoritative: true},
				},
				Ancestry: anc,
				Now:      baseTime.Add(10 * time.Minute),
			},
			wantState: HealthUnknown,
		},
		{
			name: "27. docs-only head: canceled untimed retry vs competing pass -> unknown",
			in: HealthInput{
				MainSHA:                  shaC,
				VerifiedSHA:              shaB,
				VerifiedIsAncestorOfMain: true,
				DocsOnlySinceVerified:    true,
				UnverifiedCommits:        1,
				Runs: []WorkflowRun{
					{ID: 20, RunAttempt: 2, HeadSHA: shaC, Status: "completed", Conclusion: conclusionCanceled, CreatedAt: baseTime, Authoritative: true},
					{ID: 21, RunAttempt: 1, HeadSHA: shaC, Status: "completed", Conclusion: "success", CreatedAt: baseTime.Add(5 * time.Minute), RunStartedAt: baseTime.Add(5 * time.Minute), Authoritative: true, ExecutedMatrix: false, ReportStatusConclusion: "success"},
				},
				Ancestry: anc,
				Now:      baseTime.Add(10 * time.Minute),
			},
			wantState: HealthUnknown,
		},
		{
			name: "28. docs-only head: canceled untimed retry vs competing active run -> unknown",
			in: HealthInput{
				MainSHA:                  shaC,
				VerifiedSHA:              shaB,
				VerifiedIsAncestorOfMain: true,
				DocsOnlySinceVerified:    true,
				UnverifiedCommits:        1,
				Runs: []WorkflowRun{
					{ID: 20, RunAttempt: 2, HeadSHA: shaC, Status: "completed", Conclusion: conclusionCanceled, CreatedAt: baseTime, Authoritative: true},
					{ID: 21, RunAttempt: 1, HeadSHA: shaC, Status: "in_progress", CreatedAt: baseTime.Add(5 * time.Minute), RunStartedAt: baseTime.Add(5 * time.Minute), Authoritative: true},
				},
				Ancestry: anc,
				Now:      baseTime.Add(10 * time.Minute),
			},
			wantState: HealthUnknown,
		},
		{
			name: "29. future commit timestamp (+72h) without registered run -> unknown",
			in: HealthInput{
				MainSHA:                  shaB,
				MainHeadCommitTime:       baseTime.Add(72 * time.Hour),
				VerifiedSHA:              shaA,
				VerifiedIsAncestorOfMain: true,
				UnverifiedCommits:        1,
				Ancestry:                 anc,
				Now:                      baseTime,
				RegistrationGrace:        2 * time.Minute,
			},
			wantState: HealthUnknown,
		},
		{
			name: "30. exact grace boundary without registered run -> pending",
			in: HealthInput{
				Runs:                     []WorkflowRun{verified(shaA)},
				MainSHA:                  shaB,
				MainHeadCommitTime:       baseTime.Add(-2 * time.Minute),
				VerifiedSHA:              shaA,
				VerifiedIsAncestorOfMain: true,
				UnverifiedCommits:        1,
				Ancestry:                 anc,
				Now:                      baseTime,
				RegistrationGrace:        2 * time.Minute,
			},
			wantState: HealthPending,
		},
		{
			name: "31. zero commit timestamp without registered run -> unknown",
			in: HealthInput{
				MainSHA:                  shaB,
				VerifiedSHA:              shaA,
				VerifiedIsAncestorOfMain: true,
				UnverifiedCommits:        1,
				Ancestry:                 anc,
				Now:                      baseTime,
				RegistrationGrace:        2 * time.Minute,
			},
			wantState: HealthUnknown,
		},
		{
			name: "32. tied retry start time vs competing active replacement of canceled run -> unknown",
			in: HealthInput{
				MainSHA:                  shaB,
				VerifiedSHA:              shaB,
				VerifiedIsAncestorOfMain: true,
				Runs: []WorkflowRun{
					{ID: 10, RunAttempt: 2, HeadSHA: shaB, Status: "completed", Conclusion: conclusionCanceled, CreatedAt: baseTime, RunStartedAt: baseTime.Add(5 * time.Minute), Authoritative: true},
					{ID: 11, RunAttempt: 1, HeadSHA: shaB, Status: "in_progress", CreatedAt: baseTime.Add(5 * time.Minute), RunStartedAt: baseTime.Add(5 * time.Minute), Authoritative: true},
				},
				Ancestry: anc,
				Now:      baseTime.Add(10 * time.Minute),
			},
			wantState: HealthUnknown,
		},
		{
			name: "33. tied retry start time vs competing successful pass over failed retry -> red",
			in: HealthInput{
				MainSHA:                  shaB,
				VerifiedSHA:              shaB,
				VerifiedIsAncestorOfMain: true,
				Runs: []WorkflowRun{
					{ID: 10, RunAttempt: 2, HeadSHA: shaB, Status: "completed", Conclusion: "failure", CreatedAt: baseTime, RunStartedAt: baseTime.Add(5 * time.Minute), Authoritative: true, ExecutedMatrix: true, AnyLaneFailed: true, ReportStatusConclusion: "success"},
					{ID: 11, RunAttempt: 1, HeadSHA: shaB, Status: "completed", Conclusion: "success", CreatedAt: baseTime.Add(5 * time.Minute), RunStartedAt: baseTime.Add(5 * time.Minute), Authoritative: true, ExecutedMatrix: true, MatrixAllSucceeded: true, ReportStatusConclusion: "success"},
				},
				Ancestry: anc,
				Now:      baseTime.Add(10 * time.Minute),
			},
			wantState: HealthRed,
		},
		{
			name: "34. tied retry start time vs competing failed initial run over retried pass -> red",
			in: HealthInput{
				MainSHA:                  shaB,
				VerifiedSHA:              shaB,
				VerifiedIsAncestorOfMain: true,
				Runs: []WorkflowRun{
					{ID: 10, RunAttempt: 2, HeadSHA: shaB, Status: "completed", Conclusion: "success", CreatedAt: baseTime, RunStartedAt: baseTime.Add(5 * time.Minute), Authoritative: true, ExecutedMatrix: true, MatrixAllSucceeded: true, ReportStatusConclusion: "success"},
					{ID: 11, RunAttempt: 1, HeadSHA: shaB, Status: "completed", Conclusion: "failure", CreatedAt: baseTime.Add(5 * time.Minute), RunStartedAt: baseTime.Add(5 * time.Minute), Authoritative: true, ExecutedMatrix: true, AnyLaneFailed: true, ReportStatusConclusion: "success"},
				},
				Ancestry: anc,
				Now:      baseTime.Add(10 * time.Minute),
			},
			wantState: HealthRed,
		},
		{
			name: "35. earlier docs-only descendant reporter cannot reconcile later delayed ancestor reporter failure (canceled overall) -> unknown",
			in: HealthInput{
				MainSHA:                  shaC,
				VerifiedSHA:              shaB,
				VerifiedIsAncestorOfMain: true,
				DocsOnlySinceVerified:    true,
				UnverifiedCommits:        1,
				Runs: []WorkflowRun{
					{ID: 20, RunAttempt: 1, HeadSHA: shaC, Status: "completed", Conclusion: "success", CreatedAt: baseTime.Add(5 * time.Minute), RunStartedAt: baseTime.Add(5 * time.Minute), Authoritative: true, ExecutedMatrix: false, ReportStatusConclusion: "success"},
					{ID: 21, RunAttempt: 1, HeadSHA: shaB, Status: "completed", Conclusion: conclusionCanceled, CreatedAt: baseTime.Add(10 * time.Minute), RunStartedAt: baseTime.Add(10 * time.Minute), Authoritative: true, ReportStatusConclusion: "failure"},
				},
				Ancestry: anc,
				Now:      baseTime.Add(15 * time.Minute),
			},
			wantState: HealthUnknown,
		},
		{
			name: "36. earlier docs-only descendant reporter cannot reconcile later delayed ancestor reporter failure (failed overall) -> unknown",
			in: HealthInput{
				MainSHA:                  shaC,
				VerifiedSHA:              shaB,
				VerifiedIsAncestorOfMain: true,
				DocsOnlySinceVerified:    true,
				UnverifiedCommits:        1,
				Runs: []WorkflowRun{
					{ID: 20, RunAttempt: 1, HeadSHA: shaC, Status: "completed", Conclusion: "success", CreatedAt: baseTime.Add(5 * time.Minute), RunStartedAt: baseTime.Add(5 * time.Minute), Authoritative: true, ExecutedMatrix: false, ReportStatusConclusion: "success"},
					{ID: 21, RunAttempt: 1, HeadSHA: shaB, Status: "completed", Conclusion: "failure", CreatedAt: baseTime.Add(10 * time.Minute), RunStartedAt: baseTime.Add(10 * time.Minute), Authoritative: true, ExecutedMatrix: true, MatrixAllSucceeded: true, ReportStatusConclusion: "failure"},
				},
				Ancestry: anc,
				Now:      baseTime.Add(15 * time.Minute),
			},
			wantState: HealthUnknown,
		},
	}

	for _, tc := range tests {
		t.Run(tc.name, func(t *testing.T) {
			got := EvaluateHealth(tc.in)
			if got.State != tc.wantState {
				t.Fatalf("got state=%s (reason: %s), want %s", got.State, got.Reason, tc.wantState)
			}
		})
	}
}

func TestEvaluateExactRelease(t *testing.T) {
	t0 := time.Date(2026, 12, 14, 10, 0, 0, 0, time.UTC)

	tests := []struct {
		name          string
		in            ExactReleaseInput
		wantQualified bool
		wantMode      ExecutionMode
	}{
		{
			name: "qualified by continuous main run executing all configured lanes",
			in: ExactReleaseInput{
				TargetSHA:              shaB,
				MainSHA:                shaE,
				TargetIsAncestorOfMain: true,
				Runs: []WorkflowRun{
					{ID: 10, HeadSHA: shaB, Status: "completed", Conclusion: "success", CreatedAt: t0, Authoritative: true, ExecutedMatrix: true, MatrixAllSucceeded: true, ReportStatusConclusion: "success"},
				},
			},
			wantQualified: true,
			wantMode:      ModeContinuous,
		},
		{
			name: "docs-only continuous run at B does not qualify B for release",
			in: ExactReleaseInput{
				TargetSHA:              shaB,
				MainSHA:                shaE,
				TargetIsAncestorOfMain: true,
				Runs: []WorkflowRun{
					{ID: 11, HeadSHA: shaB, Status: "completed", Conclusion: "success", CreatedAt: t0, Authoritative: true, ExecutedMatrix: false},
				},
			},
			wantQualified: false,
		},
		{
			name: "coalesced commit B qualified by explicit release-verify run after main moved to E",
			in: ExactReleaseInput{
				TargetSHA:              shaB,
				MainSHA:                shaE,
				TargetIsAncestorOfMain: true,
				Runs: []WorkflowRun{
					{ID: 12, HeadSHA: shaE, Status: "completed", Conclusion: "success", CreatedAt: t0, Authoritative: false, IsReleaseVerify: true, VerifiedTargetSHA: shaB, ExecutedMatrix: true, MatrixAllSucceeded: true},
				},
			},
			wantQualified: true,
			wantMode:      ModeReleaseVerify,
		},
		{
			name: "feature-branch diagnostic run never qualifies release",
			in: ExactReleaseInput{
				TargetSHA:              shaB,
				MainSHA:                shaE,
				TargetIsAncestorOfMain: true,
				Runs: []WorkflowRun{
					{ID: 13, HeadSHA: shaB, Status: "completed", Conclusion: "success", CreatedAt: t0, Authoritative: false, IsReleaseVerify: false, ExecutedMatrix: true, MatrixAllSucceeded: true},
				},
			},
			wantQualified: false,
		},
		{
			name: "commit not on main is rejected",
			in: ExactReleaseInput{
				TargetSHA:              shaX,
				MainSHA:                shaE,
				TargetIsAncestorOfMain: false,
				Runs: []WorkflowRun{
					{ID: 14, HeadSHA: shaX, Status: "completed", Conclusion: "success", CreatedAt: t0, IsReleaseVerify: true, VerifiedTargetSHA: shaX, ExecutedMatrix: true, MatrixAllSucceeded: true},
				},
			},
			wantQualified: false,
		},
		{
			name: "reporter-only failure on authoritative run does not qualify release under conservative policy",
			in: ExactReleaseInput{
				TargetSHA:              shaB,
				MainSHA:                shaE,
				TargetIsAncestorOfMain: true,
				Runs: []WorkflowRun{
					{ID: 15, HeadSHA: shaB, Status: "completed", Conclusion: "failure", CreatedAt: t0, Authoritative: true, ExecutedMatrix: true, MatrixAllSucceeded: true, ReportStatusConclusion: "failure"},
				},
			},
			wantQualified: false,
		},
		{
			name: "failed classify or missing lane or wrong target does not qualify release",
			in: ExactReleaseInput{
				TargetSHA:              shaB,
				MainSHA:                shaE,
				TargetIsAncestorOfMain: true,
				Runs: []WorkflowRun{
					{ID: 16, HeadSHA: shaB, Status: "completed", Conclusion: "failure", CreatedAt: t0, Authoritative: true, ExecutedMatrix: false, AnyLaneFailed: true},
					{ID: 17, HeadSHA: shaE, Status: "completed", Conclusion: "success", CreatedAt: t0, IsReleaseVerify: true, VerifiedTargetSHA: shaC, ExecutedMatrix: true, MatrixAllSucceeded: true},
				},
			},
			wantQualified: false,
		},
	}

	for _, tc := range tests {
		t.Run(tc.name, func(t *testing.T) {
			got := EvaluateExactRelease(tc.in)
			if got.Qualified != tc.wantQualified || got.Mode != tc.wantMode {
				t.Fatalf("got %+v, want qualified=%v mode=%q", got, tc.wantQualified, tc.wantMode)
			}
		})
	}
}

func TestEvaluateStatusSameSHAFailureAndCaseVariantRefIsolation(t *testing.T) {
	anc := linearAncestry(shaA, shaB, shaC)
	t0 := time.Date(2026, 12, 14, 10, 0, 0, 0, time.UTC)

	// failure at equal ci/green SHA must record failure (not stale no-op).
	lanes := allLanes("success")
	lanes["main-race"] = "failure"
	dec, err := EvaluateStatus(StatusInput{
		Event:          "workflow_dispatch",
		Ref:            "refs/heads/main",
		Mode:           ModeContinuous,
		Authoritative:  true,
		RunMatrix:      true,
		HeadSHA:        shaB,
		MainSHA:        shaB,
		VerifiedSHA:    shaB,
		CurrentRunID:   20,
		ClassifyResult: "success",
		LaneResults:    lanes,
		Runs: []WorkflowRun{
			{ID: 10, RunAttempt: 1, HeadSHA: shaB, Status: "completed", Conclusion: "success", CreatedAt: t0, Authoritative: true, ExecutedMatrix: true, MatrixAllSucceeded: true},
		},
		Ancestry: anc,
	})
	if err != nil {
		t.Fatalf("unexpected error: %v", err)
	}
	if dec.Action != StatusRecordFailure {
		t.Fatalf("same-SHA failure after earlier pass must record failure, got %+v", dec)
	}

	// older failed run at verified SHA superseded by strictly newer pass -> no-op.
	dec, err = EvaluateStatus(StatusInput{
		Event:               "workflow_dispatch",
		Ref:                 "refs/heads/main",
		Mode:                ModeContinuous,
		Authoritative:       true,
		RunMatrix:           true,
		HeadSHA:             shaB,
		MainSHA:             shaB,
		VerifiedSHA:         shaB,
		CurrentRunCreatedAt: t0,
		CurrentRunID:        10,
		ClassifyResult:      "success",
		LaneResults:         lanes,
		Runs: []WorkflowRun{
			{ID: 20, RunAttempt: 1, HeadSHA: shaB, Status: "completed", Conclusion: "success", CreatedAt: t0.Add(5 * time.Minute), Authoritative: true, ExecutedMatrix: true, MatrixAllSucceeded: true},
		},
		Ancestry: anc,
	})
	if err != nil {
		t.Fatalf("unexpected error: %v", err)
	}
	if dec.Action != StatusNoOp {
		t.Fatalf("older same-SHA failure after strictly newer comprehensive pass must be no-op, got %+v", dec)
	}

	// case-variant refs/heads/Main with failed classify must NEVER mutate trunk health.
	dec, err = EvaluateStatus(StatusInput{
		Event:          "workflow_dispatch",
		Ref:            "refs/heads/Main",
		Mode:           ModeContinuous,
		Authoritative:  true,
		RunMatrix:      true,
		HeadSHA:        shaB,
		MainSHA:        shaB,
		VerifiedSHA:    shaA,
		ClassifyResult: "failure",
		Ancestry:       anc,
	})
	if err != nil {
		t.Fatalf("unexpected error: %v", err)
	}
	if dec.Action != StatusNoOp {
		t.Fatalf("case-variant ref refs/heads/Main must always no-op even on failed classify, got %+v", dec)
	}

	// Missing summary output (empty classify_result) must return a reporting
	// error rather than fabricating a classify failure incident.
	if _, err := EvaluateStatus(StatusInput{
		Event:          "push",
		Ref:            "refs/heads/main",
		Mode:           ModeContinuous,
		Authoritative:  true,
		RunMatrix:      true,
		HeadSHA:        shaB,
		MainSHA:        shaB,
		VerifiedSHA:    shaA,
		ClassifyResult: "",
		Ancestry:       anc,
	}); err == nil {
		t.Fatalf("empty classify_result (summarize failure) must return reporting error rather than classify failure")
	}
}

// Historical examples exercise a multi-platform profile. Deployed code
// always takes its lane set from the adopting repository.
func init() {
	defaultBranch = "main"
	redispatch = true
	ValidationLanes = []string{"main-race", "main-linux", "main-macos", "main-windows", "main-browser", "main-integration", "main-ui"}
	DefaultDocsGlobs = []string{"*.md", "docs/*", "LICENSE", "LICENSE.*"}
}
