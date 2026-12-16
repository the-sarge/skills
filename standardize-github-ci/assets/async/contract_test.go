package main

import (
	"testing"
	"time"
)

const (
	base = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
	head = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
)

func TestExportedProfile(t *testing.T) {
	if len(ValidationLanes) != 1 || ValidationLanes[0] != "main-full" || len(DefaultDocsGlobs) != 0 {
		t.Fatal("expected the single comprehensive target and no automatic shortcuts")
	}
	in := StatusInput{
		Event: "push", Ref: "refs/heads/main", Mode: ModeContinuous, Authoritative: true,
		HeadSHA: head, MainSHA: head, RunMatrix: true, ClassifyResult: "success",
		LaneResults: map[string]string{"main-full": "success"},
	}
	d, err := EvaluateStatus(in)
	if err != nil || d.Action != StatusAdvanceAndClose || !d.CreateVerified {
		t.Fatalf("first complete pass must create the checkpoint: %+v %v", d, err)
	}
	in.ClassifyResult = ""
	if _, err := EvaluateStatus(in); err == nil {
		t.Fatal("missing summary must fail reporting without attributing a lane failure")
	}
	in.ClassifyResult = "success"
	in.LaneResults["main-full"] = "failure"
	d, err = EvaluateStatus(in)
	if err != nil || d.Action != StatusRecordFailure {
		t.Fatalf("failure must record an incident: %+v %v", d, err)
	}
	for _, result := range []string{"skipped", "cancelled", ""} {
		in.LaneResults["main-full"] = result
		if d, _ := EvaluateStatus(in); d.Action == StatusAdvanceAndClose {
			t.Fatalf("incomplete execution advanced checkpoint: %q", result)
		}
	}
	in.LaneResults["main-full"] = "success"
	in.VerifiedSHA = head
	in.HeadSHA = base
	in.Ancestry = func(a, b string) (bool, error) { return a == b || a == base && b == head, nil }
	if d, err := EvaluateStatus(in); err != nil || d.Action != StatusNoOp {
		t.Fatalf("older pass must not rewind checkpoint: %+v %v", d, err)
	}
}

func TestAdmissionAndRelease(t *testing.T) {
	run := WorkflowRun{ID: 10, HeadSHA: head, Authoritative: true, Status: "in_progress"}
	in := HealthInput{MainSHA: head, VerifiedSHA: base, VerifiedIsAncestorOfMain: true, Runs: []WorkflowRun{run}}
	if got := EvaluateHealth(in); got.State != HealthPending {
		t.Fatalf("genuine work in progress must allow admission: %+v", got)
	}
	in.Runs = nil
	if got := EvaluateHealth(in); got.State != HealthUnknown {
		t.Fatalf("missing evidence without a registration time: %+v", got)
	}
	run.Status, run.Conclusion = "completed", "success"
	run.ExecutedMatrix, run.MatrixAllSucceeded = true, true
	release := ExactReleaseInput{MainSHA: head, TargetSHA: base, TargetIsAncestorOfMain: true, Runs: []WorkflowRun{run}}
	if EvaluateExactRelease(release).Qualified {
		t.Fatal("a newer green commit cannot qualify the requested SHA")
	}
	run.Authoritative = false
	release.Runs[0] = run
	release.TargetSHA = head
	if EvaluateExactRelease(release).Qualified {
		t.Fatal("a diagnostic cannot qualify a release")
	}
	release.TargetSHA = base
	release.Runs[0].IsReleaseVerify = true
	release.Runs[0].VerifiedTargetSHA = base
	if !EvaluateExactRelease(release).Qualified {
		t.Fatal("missing exact release evidence")
	}
	release.Runs[0].ExecutedMatrix = false
	if EvaluateExactRelease(release).Qualified {
		t.Fatal("skipped work cannot qualify a release")
	}
}

func TestRegistrationGrace(t *testing.T) {
	now := time.Unix(1000, 0)
	in := HealthInput{MainSHA: head, VerifiedSHA: base, VerifiedIsAncestorOfMain: true, Now: now}
	in.MainHeadCommitTime = now.Add(-DefaultRegistrationGrace)
	if got := EvaluateHealth(in); got.State != HealthPending {
		t.Fatalf("registration grace must allow a recent tip: %+v", got)
	}
	for _, age := range []time.Duration{-time.Second, DefaultRegistrationGrace + time.Second} {
		in.MainHeadCommitTime = now.Add(-age)
		if got := EvaluateHealth(in); got.State != HealthUnknown {
			t.Fatalf("missing run with tip age %v: %+v", age, got)
		}
	}
}

func TestRecoveryBinding(t *testing.T) {
	when := time.Unix(1000, 0)
	report := HealthReport{State: HealthRed, Incident: &IncidentSummary{Number: 5}, FailingRunBound: true,
		AuthoritativeRunID: 42, LatestUnresolvedFailureAt: when}
	candidate := RecoveryCandidate{PR: 3, HeadSHA: head, BaseSHA: base}
	pr := PRRecoveryContext{Number: 3, HeadRefOID: head, State: "OPEN", RepoOwnerType: "Organization", RepoOwnerLogin: "example",
		Comments: []PRComment{{Body: "<!-- mq-health-recovery:v1 pr=3 head=" + head + " incident=5 run=42 -->",
			CreatedAt: when.Add(time.Minute), AuthorType: "User", AuthorLogin: "owner",
			LastEditedAt: NullableTimestamp{Present: true, IsNull: true}}}}
	check := func(want bool) {
		t.Helper()
		if ok, reason := EvaluateRecoveryAuthorization(report, 1, candidate, pr); ok != want {
			t.Fatalf("expected authorization %v: %s", want, reason)
		}
	}
	check(false)
	candidate.AuthLogin = "owner"
	check(true)
	report.AuthoritativeRunID++
	check(false)
	report.AuthoritativeRunID--
	pr.Comments[0].LastEditedAt.IsNull = false
	check(false)
}
