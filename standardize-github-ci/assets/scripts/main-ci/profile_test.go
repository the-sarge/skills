package main

import (
	"context"
	"fmt"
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
		{"failed Task during cleanup", "in_progress", "", "", false, HealthRed},
		{"waiting sibling", "waiting", "", "", true, HealthRed},
		{"pending sibling", "pending", "", "", true, HealthRed},
		{"queued sibling", "queued", "", "", true, HealthRed},
		{"requested sibling", "requested", "", "", true, HealthRed},
		{"active sibling", "in_progress", "", "", true, HealthRed},
		{"failed incident write", "completed", "failure", "failure", true, HealthUnknown},
		{"closed incident", "completed", "failure", "success", true, HealthRed},
		{"unreadable ancestry", "completed", "failure", "", true, HealthUnknown},
		{"missing checkpoint", "in_progress", "", "", false, HealthUnknown},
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
					{ID: 1, RunAttempt: 1, Event: "push", HeadSHA: shaA, HeadBranch: "trunk", Status: "completed", Conclusion: "success"},
					{ID: 3, RunAttempt: 1, Event: "push", HeadSHA: shaC, HeadBranch: "trunk", Status: "queued"},
					{ID: 2, RunAttempt: 1, Event: "push", HeadSHA: shaB, HeadBranch: "trunk", Status: tc.status, Conclusion: tc.conclusion},
				},
				jobsByRun: map[int64][]rawJob{1: allSuccessJobs("success"), 2: {{Name: "main-api", Conclusion: lane}, {Name: "main-ui", Status: tc.status}, {Name: "report-status", Conclusion: tc.report}}},
			}
			if tc.name == "failed Task during cleanup" {
				gh.jobsByRun[2][0] = rawJob{Name: "main-api", Status: "in_progress", Steps: []rawStep{{Name: "Checkout " + shaB, Conclusion: "success"}, {Name: "Task", Conclusion: "failure"}}}
			}
			if tc.name == "unreadable ancestry" {
				gh.compares[shaB+"..."+shaC] = CompareResult{}
			}
			if tc.name == "missing checkpoint" {
				delete(gh.jobsByRun, 1)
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
	r := EvaluateHealth(HealthInput{MainSHA: shaB, VerifiedSHA: shaA, VerifiedIsAncestorOfMain: true, MainHeadCommitTime: time.Now().Add(-time.Hour)})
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
	incident := IncidentSummary{Number: 123, Title: incidentTitle, RunID: 42, Attempt: 1, FailedSHA: shaA}
	input := HealthInput{MainSHA: shaB, OpenIncidents: []IncidentSummary{incident}, Ancestry: linearAncestry(shaA, shaB, shaC)}
	hold := EvaluateHealth(input)
	if hold.State != HealthRed || hold.RecoveryKey != shaA || allowGroup(ctx, hold) {
		t.Fatal(hold)
	}
	t.Setenv("CI_MAIN_RECOVERY", shaB+":"+shaA+":"+shaC)
	if !allowGroup(ctx, hold) {
		t.Fatal("lost exact recovery after history expiry")
	}
	input.OpenIncidents[0].FailedSHA = shaC
	if got := EvaluateHealth(input); got.RecoveryKey != "" {
		t.Fatal("future failure authorized", got)
	}
	input.OpenIncidents[0] = incident
	input.Runs = []WorkflowRun{{ID: 42, HeadSHA: shaB, Authoritative: true, Status: "queued"}}
	if got := EvaluateHealth(input); got.RecoveryKey != "" {
		t.Fatal("conflicting evidence authorized", got)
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

func TestCheckpointSelectionAcrossCallers(t *testing.T) {
	useProfile(t)
	ctx := context.Background()
	now := time.Now()
	old := rawWorkflowRun{ID: 10, RunAttempt: 1, HeadBranch: "trunk", Event: "push", HeadSHA: shaB, Status: "completed", Conclusion: "success", CreatedAt: now.Add(-time.Hour)}
	latest := old
	latest.ID, latest.CreatedAt = 11, now
	gh := &fakeGH{refs: map[string]string{"trunk": shaB, "ci/green": shaB}, jobsByRun: map[int64][]rawJob{10: allSuccessJobs("success"), 11: allSuccessJobs("success")}}
	check := func(want HealthState, qualifies bool) {
		t.Helper()
		health := executeHealth(ctx, gh, now, 0)
		exact, err := executeExactRelease(ctx, gh, shaB)
		if err != nil || health.State != want || exact.Qualified != qualifies || (qualifies && exact.RunID != 11) {
			t.Fatalf("health=%+v exact=%+v err=%v", health, exact, err)
		}
	}
	check(HealthUnknown, false)
	latest.Conclusion = "failure"
	gh.runs = []rawWorkflowRun{old, latest}
	check(HealthRed, false)
	if selectedRun(gh.runs, old) {
		t.Fatal("accepted superseded publisher")
	}
	latest.Conclusion = "success"
	gh.runs = []rawWorkflowRun{latest, old}
	check(HealthGreen, true)
	gh.jobsByRun[11] = gh.jobsByRun[11][:2]
	check(HealthUnknown, false)
	gh.jobsByRun[11] = allSuccessJobs("success")
	latest.CreatedAt = old.CreatedAt
	gh.runs = []rawWorkflowRun{old, latest}
	check(HealthUnknown, false)
	if selectedRun(gh.runs, latest) {
		t.Fatal("accepted tied publisher")
	}
}

func TestIncompleteAPIResponses(t *testing.T) {
	useProfile(t)
	dir := t.TempDir()
	if err := os.WriteFile(dir+"/gh", []byte("#!/bin/sh\nprintf 'HTTP/2 200\\r\\n\\r\\n%s' \"$RESPONSE\"\n"), 0700); err != nil {
		t.Fatal(err)
	}
	t.Setenv("PATH", dir)
	gh := &ghCLI{repo: "example/project"}
	ctx := context.Background()
	for _, s := range []string{`{"workflow_runs":[]}`, `{"total_count":1,"workflow_runs":[]}`, `{"total_count":0,"workflow_runs":[{}]}`} {
		t.Setenv("RESPONSE", s)
		if _, err := gh.ListWorkflowRuns(ctx, mainCIWorkflowFile, RunListOptions{}); err == nil {
			t.Fatalf("accepted ambiguous history %s", s)
		}
	}
	for _, title := range []string{"null", `""`, `"main-ci / continuous / ` + shaC + `"`, `"main-ci / diagnostic / test"`, `"main-ci / continuous / ` + shaB + `"`} {
		t.Setenv("RESPONSE", fmt.Sprintf(`{"total_count":1,"workflow_runs":[{"path":".github/workflows/main-ci.yml","id":44,"run_attempt":1,"event":"workflow_dispatch","head_branch":"trunk","head_sha":"%s","display_title":%s,"name":"main-ci","created_at":"2026-01-01T00:00:00Z","status":"completed","conclusion":"failure"}]}`, shaB, title))
		runs, err := gh.ListWorkflowRuns(ctx, mainCIWorkflowFile, RunListOptions{})
		if title == `"main-ci / continuous / `+shaB+`"` {
			if err != nil || len(runs) != 1 || !rawToWorkflowRun(runs[0]).Authoritative {
				t.Fatal("valid dispatch rejected", err)
			}
		} else if err == nil {
			t.Fatalf("accepted malformed dispatch %s", title)
		}
	}
	t.Setenv("RESPONSE", fmt.Sprintf(`{"status":"ahead","total_commits":2,"ahead_by":2,"commits":[{"sha":"%s"},{"sha":"%s"}]}`, shaC, shaC))
	if _, err := gh.Compare(ctx, shaA, shaC); err == nil {
		t.Fatal("duplicate commit masked a failure")
	}
	t.Setenv("RESPONSE", fmt.Sprintf(`{"total_count":1,"workflow_runs":[{"path":".github/workflows/main-ci.yml","id":44,"run_attempt":1,"event":"push","head_branch":"trunk","head_sha":"%s","display_title":"main-ci / continuous / %s","created_at":"2026-01-01T00:00:00Z","status":"in_progress","conclusion":"failure"}]}`, shaB, shaB))
	if _, err := gh.ListWorkflowRuns(ctx, mainCIWorkflowFile, RunListOptions{}); err == nil {
		t.Fatal("active workflow with final conclusion")
	}
	t.Setenv("RESPONSE", fmt.Sprintf(`{"total_count":1,"jobs":[{"run_id":44,"run_attempt":1,"name":"main-api","head_sha":"%s","status":"queued","conclusion":"failure"}]}`, shaB))
	if _, err := gh.ListRunJobs(ctx, 44, 1); err == nil {
		t.Fatal("active job with final conclusion")
	}
	for _, files := range []struct {
		items string
		docs  bool
	}{
		{`{"status":"renamed","filename":"docs/x.md"}`, false},
		{`{"status":"renamed","filename":"docs/x.md","previous_filename":"app.go"}`, false},
		{`{"status":"renamed","filename":"docs/x.md","previous_filename":"docs/y.md"}`, true},
		{`{"status":"added","filename":"docs/x.md"},{}`, false},
	} {
		t.Setenv("RESPONSE", fmt.Sprintf(`{"status":"ahead","total_commits":1,"ahead_by":1,"commits":[{"sha":"%s"}],"files":[%s]}`, shaB, files.items))
		cmp, err := gh.Compare(ctx, shaA, shaB)
		if err != nil || isDocsOnlyFiles(cmp.Files, cmp.Truncated, []string{"docs/*"}) != files.docs {
			t.Fatalf("%s: %+v %v", files.items, cmp, err)
		}
	}
	issue := fmt.Sprintf(`{"number":123,"title":"%s","user":{"login":"github-actions[bot]"},"body":"%s"}`, incidentTitle, fmt.Sprintf(incidentMarker, shaB, 42, 1))
	t.Setenv("RESPONSE", "["+issue+"]")
	items, err := gh.ListOpenIncidents(ctx, incidentLabel)
	if err != nil || len(items) != 1 || items[0].FailedSHA != shaB || items[0].RunID != 42 {
		t.Fatal(items, err)
	}
	for _, bad := range []string{issue + "," + issue, strings.Replace(issue, "github-actions[bot]", "other", 1), strings.Replace(issue, shaB, "unknown", 1)} {
		t.Setenv("RESPONSE", "["+bad+"]")
		if _, err := gh.ListOpenIncidents(ctx, incidentLabel); err == nil {
			t.Fatal("accepted ambiguous incident")
		}
	}
}

func TestOnlyCoveringPassClosesIncident(t *testing.T) {
	useProfile(t)
	inc := IncidentSummary{Number: 50, Title: incidentTitle, FailedSHA: shaC, RunID: 10, Attempt: 1}
	for _, tc := range []struct {
		incidents     []IncidentSummary
		reject, close bool
	}{
		{[]IncidentSummary{inc, inc}, true, false},
		{[]IncidentSummary{{Number: 51}}, true, false},
		{[]IncidentSummary{inc}, false, false},
		{[]IncidentSummary{{Number: 52, Title: incidentTitle, FailedSHA: shaA, RunID: 9, Attempt: 1}}, false, true},
	} {
		gh := &fakeGH{refs: map[string]string{"trunk": shaB, "ci/green": shaA}, incidents: tc.incidents}
		_, err := executeStatus(context.Background(), gh, StatusExecParams{Mode: ModeContinuous, Authoritative: true, HeadSHA: shaB, RunMatrix: true, ClassifyResult: "success", LaneResults: allLanes("success")}, linearAncestry(shaA, shaB, shaC))
		if (err != nil) != tc.reject || (len(gh.closedIssues) > 0) != tc.close || (tc.reject && len(gh.updatedRefs) > 0) {
			t.Fatalf("%+v err=%v closed=%v", tc, err, gh.closedIssues)
		}
	}
}

func TestMissingRegistrationRequiresReadableTime(t *testing.T) {
	useProfile(t)
	now := time.Now()
	gh := &fakeGH{refs: map[string]string{"trunk": shaB, "ci/green": shaA}, compares: map[string]CompareResult{shaA + "..." + shaB: {Status: "ahead", Commits: []string{shaB}, TotalCommits: 1}},
		runs:      []rawWorkflowRun{{ID: 1, RunAttempt: 1, Event: "push", HeadSHA: shaA, HeadBranch: "trunk", Status: "completed", Conclusion: "success"}},
		jobsByRun: map[int64][]rawJob{1: allSuccessJobs("success")}}
	for _, tc := range []struct {
		stamp time.Time
		want  HealthState
		key   string
	}{
		{time.Time{}, HealthUnknown, ""},
		{now.Add(-time.Second), HealthPending, ""},
		{now.Add(-time.Hour), HealthUnknown, "unknown"},
	} {
		gh.commitTimes = map[string]time.Time{shaB: tc.stamp}
		got := executeHealth(context.Background(), gh, now, DefaultRegistrationGrace)
		if got.State != tc.want || got.RecoveryKey != tc.key {
			t.Fatalf("%+v: %+v", tc, got)
		}
	}
}

func TestCheckpointBeforeAndAfterNextPush(t *testing.T) {
	useProfile(t)
	ctx := context.Background()
	now := time.Now()
	t.Setenv("GITHUB_EVENT_NAME", "merge_group")
	t.Setenv("CI_GROUP_BASE", shaC)
	t.Setenv("CI_MAIN_RECOVERY", "")
	old := rawWorkflowRun{ID: 10, RunAttempt: 1, HeadBranch: "trunk", Event: "push", HeadSHA: shaA, Status: "completed", Conclusion: "success", CreatedAt: now.Add(-time.Hour)}
	tip := rawWorkflowRun{ID: 12, RunAttempt: 1, HeadBranch: "trunk", Event: "push", HeadSHA: shaC, Status: "queued", CreatedAt: now}
	for _, tc := range []struct {
		name, conclusion string
		tied, allow      bool
	}{
		{"new receipt", "success", false, true},
		{"cancelled", conclusionCanceled, false, false},
		{"ambiguous", "success", true, false},
		{"failed", "failure", false, false},
	} {
		t.Run(tc.name, func(t *testing.T) {
			latest := old
			latest.ID, latest.Conclusion = 11, tc.conclusion
			if !tc.tied {
				latest.CreatedAt = now.Add(-time.Minute)
			}
			gh := &fakeGH{refs: map[string]string{"trunk": shaC, "ci/green": shaA},
				compares: map[string]CompareResult{shaA + "..." + shaC: {Status: "ahead", Commits: []string{shaC}, TotalCommits: 1}},
				runs:     []rawWorkflowRun{tip, latest, old}, jobsByRun: map[int64][]rawJob{10: allSuccessJobs("success"), 11: allSuccessJobs("success")}}
			health := executeHealth(ctx, gh, now, 0)
			exact, err := executeExactRelease(ctx, gh, shaA)
			if err != nil || (health.State == HealthPending) != tc.allow || allowGroup(ctx, health) != tc.allow || exact.Qualified != tc.allow {
				t.Fatalf("pending=%+v exact=%+v err=%v", health, exact, err)
			}
			gh.refs["trunk"] = shaA
			gh.runs = gh.runs[1:]
			if (executeHealth(ctx, gh, now, 0).State == HealthGreen) != tc.allow {
				t.Fatal("same checkpoint changed verdict after push")
			}
		})
	}
}

func TestRecoveryAuthorization(t *testing.T) {
	useProfile(t)
	now := time.Now()
	pass := WorkflowRun{ID: 10, RunAttempt: 1, Authoritative: true, HeadSHA: shaA, Status: "completed", Conclusion: "success", CreatedAt: now.Add(-time.Hour), ExecutedMatrix: true, MatrixAllSucceeded: true, ReportStatusConclusion: "success"}
	cancel := WorkflowRun{ID: 11, RunAttempt: 1, Authoritative: true, HeadSHA: shaB, Status: "completed", Conclusion: conclusionCanceled, CreatedAt: now}
	active := WorkflowRun{ID: 12, RunAttempt: 1, Authoritative: true, HeadSHA: shaB, Status: "queued", CreatedAt: now}
	fail := cancel
	fail.Conclusion = "failure"
	incident := IncidentSummary{Number: 8, Title: incidentTitle, FailedSHA: shaB, RunID: 11, Attempt: 1}
	wrongRun, wrongAttempt := incident, incident
	wrongRun.RunID = 10
	wrongAttempt.Attempt = 2
	for _, tc := range []struct {
		name     string
		tip      string
		runs     []WorkflowRun
		incident *IncidentSummary
		key      string
	}{
		{"missing matching checkpoint", shaA, nil, nil, "unknown"},
		{"missing later tip", shaB, []WorkflowRun{pass}, nil, "unknown"},
		{"cancelled", shaB, []WorkflowRun{pass, cancel}, nil, "unknown"},
		{"ambiguous", shaB, []WorkflowRun{pass, cancel, active}, nil, ""},
		{"ambiguous reversed", shaB, []WorkflowRun{active, cancel, pass}, nil, ""},
		{"matched failure", shaB, []WorkflowRun{pass, fail}, &incident, shaB},
		{"contradictory incident", shaB, []WorkflowRun{pass, fail}, &wrongRun, ""},
		{"contradictory attempt", shaB, []WorkflowRun{pass, fail}, &wrongAttempt, ""},
		{"expired incident history", shaB, []WorkflowRun{pass}, &incident, shaB},
	} {
		t.Run(tc.name, func(t *testing.T) {
			in := HealthInput{MainSHA: tc.tip, VerifiedSHA: shaA, VerifiedIsAncestorOfMain: true, MainHeadCommitTime: now.Add(-time.Hour), Now: now, Ancestry: linearAncestry(shaA, shaB), Runs: tc.runs}
			if tc.incident != nil {
				in.OpenIncidents = []IncidentSummary{*tc.incident}
			}
			got := EvaluateHealth(in)
			if got.RecoveryKey != tc.key || (got.State != HealthUnknown && got.State != HealthRed) {
				t.Fatalf("unexpected recovery decision: %+v", got)
			}
		})
	}
	gh := &fakeGH{refs: map[string]string{"trunk": shaA, "ci/green": shaA}, commitTimes: map[string]time.Time{shaA: now.Add(-time.Hour)}}
	if h := executeHealth(context.Background(), gh, now, 0); h.RecoveryKey != "unknown" || h.State != HealthUnknown {
		t.Fatal(h)
	}
	gh.commitTimes[shaA] = now
	if h := executeHealth(context.Background(), gh, now, 0); h.RecoveryKey != "" || h.State != HealthUnknown {
		t.Fatal(h)
	}
}

func TestDocsReceipt(t *testing.T) {
	useProfile(t)
	run := rawWorkflowRun{ID: 12, RunAttempt: 1, Event: "push", HeadSHA: shaB, HeadBranch: "trunk", Status: "completed", Conclusion: "success"}
	job := func(name, conclusion string) rawJob {
		return rawJob{Name: name, RunID: 12, RunAttempt: 1, HeadSHA: shaB, Status: "completed", Conclusion: conclusion}
	}
	jobs := []rawJob{job("classify", "success"), job("main-api", "skipped"), job("main-ui", "skipped"), job("report-status", "success")}
	if !docsReceipt(run, jobs) || docsReceipt(run, jobs[3:]) || docsReceipt(run, jobs[1:]) {
		t.Fatal("incorrect docs evidence")
	}
	for i := range jobs {
		bad := append([]rawJob{}, jobs...)
		bad[i].RunAttempt++
		if docsReceipt(run, bad) {
			t.Fatalf("stale job %s", bad[i].Name)
		}
	}
	jobs[2].Conclusion = "success"
	if docsReceipt(run, jobs) {
		t.Fatal("accepted incomplete shortcut")
	}
}

func TestStatusSupersededDuringHistoryRead(t *testing.T) {
	useProfile(t)
	now := time.Now()
	current := rawWorkflowRun{ID: 11, RunAttempt: 1, HeadSHA: shaB, HeadBranch: "trunk", Event: "push", Status: "in_progress", CreatedAt: now.Add(-time.Minute)}
	next := current
	next.ID, next.Status, next.CreatedAt = 12, "queued", now
	if !selectedRun([]rawWorkflowRun{current}, current) {
		t.Fatal("initial selection")
	}
	gh := &fakeGH{refs: map[string]string{"trunk": shaB, "ci/green": shaA}, runs: []rawWorkflowRun{current, next}, incidents: []IncidentSummary{{Number: 123, Title: incidentTitle, FailedSHA: shaA, RunID: 10, Attempt: 1}}}
	decision, err := executeStatus(context.Background(), gh, StatusExecParams{Mode: ModeContinuous, Authoritative: true, HeadSHA: shaB, CurrentRunID: 11, CurrentRunAttempt: 1, RunMatrix: true, ClassifyResult: "success", LaneResults: allLanes("success")}, linearAncestry(shaA, shaB))
	if err != nil || decision.Action != StatusNoOp || len(gh.updatedRefs) != 0 || len(gh.closedIssues) != 0 {
		t.Fatal(decision, err)
	}
}
