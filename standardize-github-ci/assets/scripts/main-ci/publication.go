package main

import (
	"context"
	"errors"
	"fmt"
	"os"
	"strings"
)

// Use job records from this exact attempt for both publication and qualification.
// The reporter itself is still running at publication time.
func checkLanes(run rawWorkflowRun, jobs []rawJob) error {
	byName := indexJobsByName(jobs)
	if len(byName) != len(jobs) || !byName["classify"].successFor(run) {
		return errors.New("expected unique jobs and successful classification on this attempt")
	}
	for _, lane := range ValidationLanes {
		j := byName[lane]
		if !j.successFor(run) || !j.stepPassed("Task") || !j.stepPassed("Checkout "+run.HeadSHA) {
			return fmt.Errorf("incomplete %s evidence, rerun the full workflow", lane)
		}
	}
	return nil
}

func (g *ghCLI) checkPublication(ctx context.Context, event, ref, head string, id int64, attempt int, classify string, matrix bool, lanes map[string]string) error {
	if !isAuthoritativeTrigger(event, ref, "") || event != os.Getenv("GITHUB_EVENT_NAME") ||
		ref != os.Getenv("GITHUB_REF") || head != os.Getenv("GITHUB_SHA") || id <= 0 || attempt <= 0 ||
		id != parseEnvInt64("GITHUB_RUN_ID") || attempt != parseEnvInt("GITHUB_RUN_ATTEMPT") {
		return errors.New("publication requires an authoritative workflow on the exact revision")
	}
	current, err := g.GetWorkflowRunAttempt(ctx, id, attempt)
	if err != nil {
		return err
	}
	if !currentRun(current, event, head, id, attempt) {
		return errors.New("unexpected reporting attempt")
	}
	// An older dispatch at this same SHA cannot override a newer run.
	history, err := g.ListWorkflowRuns(ctx, mainCIWorkflowFile, RunListOptions{HeadSHA: head})
	if err != nil {
		return err
	}
	if !selectedRun(history, current) {
		return errors.New("superseded or unconfirmed reporting attempt")
	}
	if classify != "success" || !matrix || hasAnyCanceledLane(lanes) || hasAnyFailedLane(lanes) {
		return nil
	}
	jobs, err := g.ListRunJobs(ctx, id, attempt)
	if err != nil {
		return err
	}
	return checkLanes(current, jobs)
}

func currentRun(r rawWorkflowRun, event, head string, id int64, attempt int) bool {
	auth, _, _ := parseRunTitle(r)
	return auth && r.Path == ".github/workflows/main-ci.yml" && r.Event == event && r.HeadSHA == head &&
		r.ID == id && r.RunAttempt == attempt && r.Status == "in_progress"
}

func selectedRun(history []rawWorkflowRun, current rawWorkflowRun) bool {
	runs := make([]WorkflowRun, 0, len(history))
	for _, r := range history {
		runs = append(runs, rawToWorkflowRun(r))
	}
	checkpoint := assessCheckpoint(runs, current.HeadSHA)
	selected := checkpoint.run
	return checkpoint.selected && selected.ID == current.ID && selected.RunAttempt == current.RunAttempt && selected.CreatedAt.Equal(current.CreatedAt) && selected.RunStartedAt.Equal(current.RunStartedAt)
}

func allowGroup(ctx context.Context, r HealthReport) bool {
	if os.Getenv("GITHUB_EVENT_NAME") != "merge_group" || !hex40Pattern.MatchString(r.MainSHA) ||
		os.Getenv("CI_GROUP_BASE") != r.MainSHA {
		return false
	}
	if r.State == HealthGreen || r.State == HealthPending {
		return true
	}
	if r.RecoveryKey == "" {
		return false
	}
	tree, err := runCmd(ctx, "git", "rev-parse", "HEAD^{tree}")
	return err == nil && os.Getenv("CI_MAIN_RECOVERY") == r.MainSHA+":"+r.RecoveryKey+":"+strings.TrimSpace(tree)
}
