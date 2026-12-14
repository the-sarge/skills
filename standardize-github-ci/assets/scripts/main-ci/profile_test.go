package main

import (
	"context"
	"os"
	"strings"
	"testing"
	"time"
)

func useProfile(t *testing.T) {
	t.Helper()
	branch, lanes, docs, dispatch := defaultBranch, ValidationLanes, DefaultDocsGlobs, redispatch
	t.Cleanup(func() { defaultBranch, ValidationLanes, DefaultDocsGlobs, redispatch = branch, lanes, docs, dispatch })
	if err := configure([]byte(`{"branch":"trunk","async":{"main-api":{},"main-ui":{}}}`), "trunk"); err != nil {
		t.Fatal(err)
	}
}

func TestManagedProfile(t *testing.T) {
	useProfile(t)
	if strings.Join(ValidationLanes, ",") != "main-api,main-ui" || redispatch || len(DefaultDocsGlobs) != 0 {
		t.Fatal("inherited sample profile")
	}
	if !isAuthoritativeTrigger("push", "refs/heads/trunk", "") || isAuthoritativeTrigger("push", "refs/heads/main", "") {
		t.Fatal("default branch mismatch")
	}
	for _, bad := range []string{`{}`, `{"branch":"main","async":{"main-api":{}}}`, `{"branch":"trunk","async":{"ci-test":{}}}`} {
		if configure([]byte(bad), "trunk") == nil {
			t.Fatal(bad)
		}
	}
	status, err := EvaluateStatus(StatusInput{Mode: ModeContinuous, Authoritative: true, Event: "push", Ref: "refs/heads/trunk", MainSHA: shaB, HeadSHA: shaB, VerifiedSHA: shaA, Ancestry: linearAncestry(shaA, shaB), RunMatrix: true, ClassifyResult: "success", LaneResults: map[string]string{"main-api": "success", "main-ui": "failure"}})
	if err != nil || status.Action != StatusRecordFailure || strings.Join(status.FailedLanes, ",") != "main-ui" {
		t.Fatal(status, err)
	}
}

func TestManagedPendingAfterFailure(t *testing.T) {
	useProfile(t)
	for _, tc := range []struct {
		name, status, conclusion, report string
		failed                           bool
		want                             HealthState
	}{
		{"active sibling", "in_progress", "", "", true, HealthRed},
		{"failed incident write", "completed", "failure", "failure", true, HealthUnknown},
		{"closed incident", "completed", "failure", "success", true, HealthRed},
		{"genuine pending", "in_progress", "", "", false, HealthPending},
	} {
		t.Run(tc.name, func(t *testing.T) {
			lane := "success"
			if tc.failed {
				lane = "failure"
			}
			gh := &fakeGH{
				refs: map[string]string{"trunk": shaC, "ci/green": shaA},
				compares: map[string]CompareResult{
					shaA + "..." + shaC: {Status: "ahead", TotalCommits: 2, Commits: []string{shaB, shaC}},
					shaA + "..." + shaB: {Status: "ahead"}, shaB + "..." + shaC: {Status: "ahead"},
				},
				runs: []rawWorkflowRun{
					{ID: 3, RunAttempt: 1, Event: "push", HeadSHA: shaC, HeadBranch: "trunk", Status: "queued"},
					{ID: 2, RunAttempt: 1, Event: "push", HeadSHA: shaB, HeadBranch: "trunk", Status: tc.status, Conclusion: tc.conclusion},
				},
				jobsByRun: map[int64][]rawJob{2: {{Name: "main-api", Conclusion: lane}, {Name: "main-ui", Status: tc.status}, {Name: "report-status", Conclusion: tc.report}}},
			}
			r := executeHealth(context.Background(), gh, time.Now(), 0)
			if r.State != tc.want {
				t.Fatal(r)
			}
		})
	}
}

func TestGroupRecovery(t *testing.T) {
	ctx := context.Background()
	// Model the checked-out group tree without depending on the host Git config.
	dir := t.TempDir()
	if err := os.WriteFile(dir+"/git", []byte("#!/bin/sh\n[ \"$*\" = 'rev-parse HEAD^{tree}' ] || exit 1\necho "+shaC+"\n"), 0o755); err != nil {
		t.Fatal(err)
	}
	t.Setenv("PATH", dir)
	t.Setenv("GITHUB_EVENT_NAME", "merge_group")
	t.Setenv("CI_GROUP_BASE", shaB)
	t.Setenv("CI_MAIN_RECOVERY", shaB+":unknown:"+shaC)
	r := EvaluateHealth(HealthInput{MainSHA: shaB, VerifiedSHA: shaA, VerifiedIsAncestorOfMain: true})
	if r.State != HealthUnknown || !allowGroup(ctx, r) {
		t.Fatal(r)
	}
	if allowGroup(ctx, HealthReport{MainSHA: shaB, State: HealthUnknown, Reason: "API error"}) {
		t.Fatal("unreadable evidence admitted")
	}
	t.Setenv("CI_MAIN_RECOVERY", shaB+":unknown:"+shaA)
	if allowGroup(ctx, r) {
		t.Fatal("wrong tree admitted")
	}
	if !allowGroup(ctx, HealthReport{MainSHA: shaB, State: HealthPending}) {
		t.Fatal("genuine pending rejected")
	}
	t.Setenv("CI_GROUP_BASE", shaC)
	if allowGroup(ctx, HealthReport{MainSHA: shaB, State: HealthGreen}) {
		t.Fatal("old base admitted")
	}
}

func TestManagedAttemptEvidence(t *testing.T) {
	useProfile(t)
	now := time.Now()
	run := rawWorkflowRun{ID: 33, RunAttempt: 2, RunStartedAt: now, CreatedAt: now, HeadBranch: "trunk", HeadSHA: shaB, Event: "push", Path: ".github/workflows/main-ci.yml", Status: "in_progress"}
	job := func(name string, steps ...string) rawJob {
		j := rawJob{Name: name, RunID: run.ID, RunAttempt: run.RunAttempt, HeadSHA: run.HeadSHA, Status: "completed", Conclusion: "success", StartedAt: now}
		for _, s := range steps {
			j.Steps = append(j.Steps, rawStep{Name: s, Conclusion: "success"})
		}
		return j
	}
	jobs := []rawJob{job("classify"), job("main-api", "Checkout "+shaB, "Task"), job("main-ui", "Checkout "+shaB, "Task")}
	if err := checkLanes(run, jobs); err != nil {
		t.Fatal(err)
	}
	if checkLanes(run, jobs[:2]) == nil {
		t.Fatal("missing lane")
	}
	jobs[2].StartedAt = now.Add(-time.Minute)
	if checkLanes(run, jobs) == nil {
		t.Fatal("inherited prior success")
	}
	jobs[2].StartedAt = now
	jobs[1].RunAttempt = 1
	if checkLanes(run, jobs) == nil {
		t.Fatal("prior attempt")
	}
	if !currentRun(run, "push", shaB, 33, 2) || !selectedRun([]rawWorkflowRun{run}, run) {
		t.Fatal("current run rejected")
	}
	newer := run
	newer.ID++
	newer.CreatedAt = now.Add(time.Minute)
	if selectedRun([]rawWorkflowRun{newer, run}, run) {
		t.Fatal("older dispatch superseded same-SHA result")
	}
	jobs = []rawJob{job("resolve", "Resolve revision"), job("main-api", "Checkout "+shaA, "Task"), job("main-ui", "Checkout "+shaA, "Task")}
	if err := verifyJobs(run, jobs, shaA); err != nil {
		t.Fatal(err)
	}
	if verifyJobs(run, jobs, shaB) == nil {
		t.Fatal("dispatch tip credited as target")
	}
	jobs[0].Steps = nil
	if verifyJobs(run, jobs, shaA) == nil {
		t.Fatal("missing resolution accepted")
	}
	for _, id := range []string{"0", "-1"} {
		if runHealthCmd(context.Background(), []string{"--exact", shaA, "--run", id}, os.Stdout, os.Stderr) != 2 {
			t.Fatal("invalid run fell back to automatic qualification")
		}
	}
}
