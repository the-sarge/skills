package main

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"regexp"
	"slices"
	"strings"
)

// The helper is a single-command process. Load exactly one profile at startup.
// Local admission and queue guards evaluate the landed revision, even during
// changes to the candidate's lane set. Workflow jobs use their own checkout.
type profile struct {
	Redispatch bool                       `json:"redispatch"`
	Branch     string                     `json:"branch"`
	Async      map[string]json.RawMessage `json:"async"`
	Docs       []string                   `json:"async_docs"`
}

var redispatch bool
var laneName = regexp.MustCompile("^main-[a-z0-9][a-z0-9-]*$")

func configure(data []byte, branch string) error {
	var p profile
	if err := json.Unmarshal(data, &p); err != nil {
		return err
	}
	if branch == "" || p.Branch != branch || len(p.Async) == 0 {
		return errors.New("expected async lanes and the live default branch in .github/ci-pipeline.json")
	}
	var lanes []string
	for name := range p.Async {
		if !laneName.MatchString(name) {
			return fmt.Errorf("invalid validation lane %q", name)
		}
		lanes = append(lanes, name)
	}
	slices.Sort(lanes)
	ValidationLanes, defaultBranch, DefaultDocsGlobs = lanes, branch, p.Docs
	redispatch = p.Redispatch
	return nil
}

func (g *ghCLI) fileAt(ctx context.Context, sha, path string) ([]byte, error) {
	if !hex40Pattern.MatchString(sha) {
		return nil, errors.New("missing or invalid profile revision")
	}
	data, _, _, err := g.api(ctx, "repos/"+g.repo+"/contents/"+path+"?ref="+sha, "-H", "Accept: application/vnd.github.raw+json")
	return data, err
}

func newGHCLI(ctx context.Context, expected string, landed bool) (*ghCLI, error) {
	origin, err := runCmd(ctx, "git", "remote", "get-url", "origin")
	if err != nil {
		return nil, err
	}
	repo := parseRepoSlug(origin)
	if !regexp.MustCompile(`^[A-Za-z0-9_-]+/[A-Za-z0-9._-]+$`).MatchString(repo) ||
		(expected != "" && !strings.EqualFold(repo, expected)) {
		return nil, errors.New("expected a github.com origin matching the requested repository")
	}
	if strings.EqualFold(os.Getenv("GITHUB_ACTIONS"), "true") && !strings.EqualFold(repo, os.Getenv("GITHUB_REPOSITORY")) {
		return nil, errors.New("Actions repository does not match checkout origin")
	}
	g := &ghCLI{repo: repo}
	data, _, _, err := g.api(ctx, "repos/"+repo)
	if err != nil {
		return nil, err
	}
	var info struct {
		Default string `json:"default_branch"`
	}
	if err = json.Unmarshal(data, &info); err != nil || info.Default == "" {
		return nil, errors.New("cannot establish default branch")
	}
	const path = ".github/ci-pipeline.json"
	if landed {
		sha, ok, err := g.GetRefSHA(ctx, info.Default)
		if err != nil || !ok {
			return nil, errors.New("cannot resolve landed profile")
		}
		g.profileSHA = sha
		data, err = g.fileAt(ctx, sha, path)
		if err != nil {
			return nil, err
		}
	} else {
		sha, err := runCmd(ctx, "git", "rev-parse", "HEAD")
		if err != nil || !strings.EqualFold(repo, os.Getenv("GITHUB_REPOSITORY")) ||
			strings.TrimSpace(sha) != os.Getenv("GITHUB_SHA") ||
			os.Getenv("GITHUB_WORKFLOW_REF") != os.Getenv("GITHUB_REPOSITORY")+"/.github/workflows/main-ci.yml@refs/heads/"+info.Default {
			return nil, errors.New("expected the default-branch workflow and its exact checkout")
		}
		s, err := runCmd(ctx, "git", "show", "HEAD:"+path)
		if err != nil {
			return nil, err
		}
		data = []byte(s)
	}
	if err := configure(data, info.Default); err != nil {
		return nil, err
	}
	return g, nil
}

func (g *ghCLI) stableTip(ctx context.Context) bool {
	tip, ok, err := g.GetRefSHA(ctx, defaultBranch)
	return err == nil && ok && tip == g.profileSHA
}

// The dispatch runs on the default branch but checks out the requested revision.
// Require the same reviewed workflow definition and a successful, per-lane
// checkout assertion naming the exact target, in addition to the matching title.
func (g *ghCLI) verifyDispatch(ctx context.Context, target string, id int64) (ExactReleaseReport, error) {
	rep := ExactReleaseReport{TargetSHA: target, MainSHA: g.profileSHA, RunID: id, Mode: ModeReleaseVerify}
	if id <= 0 || !hex40Pattern.MatchString(target) {
		return rep, errors.New("invalid dispatch ID or target")
	}
	ok, err := cachedCompareAncestry(ctx, g)(target, g.profileSHA)
	if err != nil || !ok {
		return rep, errors.New("cannot establish release ancestry")
	}
	data, _, _, err := g.api(ctx, fmt.Sprintf("repos/%s/actions/runs/%d", g.repo, id))
	if err != nil {
		return rep, err
	}
	var r rawWorkflowRun
	if err = json.Unmarshal(data, &r); err != nil {
		return rep, err
	}
	const path = ".github/workflows/verify-ci.yml"
	if r.ID != id || r.RunAttempt < 1 || r.Path != path || r.Event != "workflow_dispatch" ||
		r.HeadBranch != defaultBranch || r.Status != "completed" || r.Conclusion != "success" ||
		r.DisplayTitle != "verify "+target+" all" {
		return rep, errors.New("expected a successful full verification for this target")
	}
	approved, err := g.fileAt(ctx, g.profileSHA, path)
	if err != nil {
		return rep, err
	}
	actual, err := g.fileAt(ctx, r.HeadSHA, path)
	if err != nil || len(approved) == 0 || !bytes.Equal(approved, actual) {
		return rep, errors.New("verification workflow has changed")
	}
	jobs, err := g.ListRunJobs(ctx, id, r.RunAttempt)
	if err != nil {
		return rep, err
	}
	if err = verifyJobs(r, jobs, target); err != nil {
		return rep, err
	}
	rep.Qualified = true
	rep.RunURL = r.HTMLURL
	rep.RunAttempt = r.RunAttempt
	rep.Reason = "full verification of the exact revision"
	return rep, nil
}

func verifyJobs(run rawWorkflowRun, jobs []rawJob, target string) error {
	if len(jobs) != len(ValidationLanes)+1 {
		return errors.New("incomplete verification job set")
	}
	byName := indexJobsByName(jobs)
	for _, name := range append([]string{"resolve"}, ValidationLanes...) {
		j := byName[name]
		if !j.successFor(run) {
			return fmt.Errorf("missing successful %s job for attempt", name)
		}
		if name == "resolve" {
			if !j.stepPassed("Resolve revision") {
				return errors.New("missing resolution proof")
			}
		} else if !j.stepPassed("Checkout "+target) || !j.stepPassed("Task") {
			return fmt.Errorf("missing checkout or Task proof for %s", name)
		}
	}
	return nil
}

func (j rawJob) stepPassed(name string) bool {
	matches := 0
	for _, s := range j.Steps {
		if s.Name == name {
			if s.Conclusion != "success" {
				return false
			}
			matches++
		}
	}
	return matches == 1
}

func (j rawJob) successFor(r rawWorkflowRun) bool {
	return !j.failed() && j.Status == "completed" && j.Conclusion == "success" && j.HeadSHA == r.HeadSHA &&
		j.RunID == r.ID && j.RunAttempt == r.RunAttempt &&
		(r.RunAttempt == 1 || (!r.RunStartedAt.IsZero() && !j.StartedAt.Before(r.RunStartedAt)))
}
