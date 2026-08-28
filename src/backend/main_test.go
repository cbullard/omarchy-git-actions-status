package main

import (
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"os/exec"
	"path/filepath"
	"reflect"
	"strings"
	"testing"
	"time"
)

func TestGitHubName(t *testing.T) {
	tests := map[string]string{
		"git@github.com:cbullard/example.git":       "cbullard/example",
		"ssh://git@github.com/cbullard/example.git": "cbullard/example",
		"https://github.com/cbullard/example.git":   "cbullard/example",
		"https://github.com/cbullard/example/":      "cbullard/example",
		"https://gitlab.com/cbullard/example.git":   "",
		"not a remote": "",
	}
	for remote, expected := range tests {
		if actual := githubName(remote); actual != expected {
			t.Errorf("githubName(%q) = %q, want %q", remote, actual, expected)
		}
	}
}

func TestGitHubCLIConnectionError(t *testing.T) {
	tests := []struct {
		name   string
		stderr string
		err    error
		want   string
	}{
		{
			name: "missing CLI", err: exec.ErrNotFound,
			want: "GitHub CLI is not installed. Install gh, then run gh auth login.",
		},
		{
			name: "login required", stderr: "To get started with GitHub CLI, run gh auth login",
			want: "GitHub CLI is not authenticated. Run gh auth login in a terminal.",
		},
		{
			name: "empty authentication failure", err: errors.New("exit status 1"),
			want: "GitHub CLI is not authenticated. Run gh auth login in a terminal.",
		},
		{
			name: "expired login", stderr: "gh: Bad credentials (HTTP 401)",
			want: "GitHub CLI is not authenticated. Run gh auth login in a terminal.",
		},
		{
			name: "network failure", stderr: "error connecting to api.github.com",
			want: "error connecting to api.github.com",
		},
	}
	for _, test := range tests {
		t.Run(test.name, func(t *testing.T) {
			if actual := githubCLIConnectionError(test.stderr, test.err); actual != test.want {
				t.Fatalf("githubCLIConnectionError() = %q, want %q", actual, test.want)
			}
		})
	}
}

func TestUpdateCheckDue(t *testing.T) {
	now := time.Unix(2_000_000, 0)
	if !updateCheckDue(0, now) {
		t.Fatal("a missing update check timestamp should be due")
	}
	if updateCheckDue(now.Add(-23*time.Hour).Unix(), now) {
		t.Fatal("an update check less than 24 hours old should remain cached")
	}
	if !updateCheckDue(now.Add(-24*time.Hour).Unix(), now) {
		t.Fatal("an update check 24 hours old should be due")
	}
}

func TestShouldUseUpdateCache(t *testing.T) {
	now := time.Unix(2_000_000, 0)
	cache := UpdateCheckCache{
		Schema:    updateCacheSchema,
		CheckedAt: now.Add(-time.Hour).Unix(),
	}
	if !shouldUseUpdateCache(cache, now, false) {
		t.Fatal("a recent matching cache should be used for an automatic check")
	}
	if shouldUseUpdateCache(cache, now, true) {
		t.Fatal("a manual check should bypass a recent cache")
	}
	cache.Schema = updateCacheSchema - 1
	if shouldUseUpdateCache(cache, now, false) {
		t.Fatal("an old cache schema should not be used")
	}
}

func TestUpdateStatusFromCache(t *testing.T) {
	local := "0123456789abcdef0123456789abcdef01234567"
	cache := UpdateCheckCache{
		Schema: updateCacheSchema, CheckedAt: 123, ReleaseTag: "v1.6.2",
		ReleaseURL:   "https://github.com/cbullard/omarchy-git-actions-status/releases/tag/v1.6.2",
		ReleaseNotes: []string{"Added update notifications"}, AvailableVersion: "1.6.2",
	}
	available := updateStatusFromCache(local, "1.6.1", cache, true)
	if available.State != "available" || available.AvailableVersion != "1.6.2" ||
		available.ReleaseTag != "v1.6.2" || len(available.ReleaseNotes) != 1 || !available.Cached {
		t.Fatalf("available status = %#v", available)
	}
	current := updateStatusFromCache(local, "1.6.2", cache, false)
	if current.State != "current" {
		t.Fatalf("current status = %#v", current)
	}
	newer := updateStatusFromCache(local, "1.7.0", cache, false)
	if newer.State != "current" {
		t.Fatalf("newer installed status = %#v", newer)
	}
	invalid := updateStatusFromCache(local, "development", cache, false)
	if invalid.State != "unavailable" {
		t.Fatalf("invalid version status = %#v", invalid)
	}
	noReleases := updateStatusFromCache(local, "1.6.1", UpdateCheckCache{
		Schema: updateCacheSchema, CheckState: "no-releases",
	}, false)
	if noReleases.State != "no-releases" {
		t.Fatalf("no releases status = %#v", noReleases)
	}
}

func TestNormalizeAndComparePluginVersions(t *testing.T) {
	for input, expected := range map[string]string{
		"1.6.2":        "1.6.2",
		"v1.6.2":       "1.6.2",
		"v01.006.0002": "1.6.2",
	} {
		actual, valid := normalizePluginVersion(input)
		if !valid || actual != expected {
			t.Fatalf("normalizePluginVersion(%q) = %q, %v; want %q", input, actual, valid, expected)
		}
	}
	for _, invalid := range []string{"", "1.6", "release-1.6.2", "1.6.2-beta.1"} {
		if _, valid := normalizePluginVersion(invalid); valid {
			t.Fatalf("normalizePluginVersion(%q) unexpectedly succeeded", invalid)
		}
	}
	for _, test := range []struct {
		left  string
		right string
		want  int
	}{
		{left: "1.6.2", right: "1.6.1", want: 1},
		{left: "v1.6.2", right: "1.6.2", want: 0},
		{left: "1.6.2", right: "1.7.0", want: -1},
		{left: "2.0.0", right: "1.99.99", want: 1},
	} {
		actual, valid := comparePluginVersions(test.left, test.right)
		if !valid || actual != test.want {
			t.Fatalf("comparePluginVersions(%q, %q) = %d, %v; want %d", test.left, test.right, actual, valid, test.want)
		}
	}
}

func TestReleaseHighlights(t *testing.T) {
	body := `## What's new

- Fixed the [folder picker](https://example.com/fix) crash.
* **Improved:** GitHub CLI setup guidance.
1. Added daily update notifications.
+ Added release-note details.
- This fifth item should not be displayed.

**Full Changelog**: https://example.com/changelog`
	want := []string{
		"Fixed the folder picker crash.",
		"Improved: GitHub CLI setup guidance.",
		"Added daily update notifications.",
		"Added release-note details.",
	}
	if actual := releaseHighlights(body); !reflect.DeepEqual(actual, want) {
		t.Fatalf("releaseHighlights() = %#v, want %#v", actual, want)
	}
}

func TestFetchLatestPluginRelease(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(writer http.ResponseWriter, request *http.Request) {
		if request.Header.Get("Accept") != "application/vnd.github+json" {
			t.Errorf("Accept header = %q", request.Header.Get("Accept"))
		}
		if request.Header.Get("User-Agent") == "" {
			t.Error("User-Agent header is missing")
		}
		writer.Header().Set("Content-Type", "application/json")
		_, _ = writer.Write([]byte(`{
			"tag_name":"v1.6.2",
			"name":"GAS v1.6.2",
			"body":"- Fixed folder selection",
			"html_url":"https://github.com/cbullard/omarchy-git-actions-status/releases/tag/v1.6.2",
			"published_at":"2026-08-27T12:00:00Z"
		}`))
	}))
	defer server.Close()

	release, err := fetchLatestPluginRelease(server.URL)
	if err != nil {
		t.Fatal(err)
	}
	if release.TagName != "v1.6.2" || release.Name != "GAS v1.6.2" {
		t.Fatalf("release = %#v", release)
	}

	notFoundServer := httptest.NewServer(http.NotFoundHandler())
	defer notFoundServer.Close()
	if _, err := fetchLatestPluginRelease(notFoundServer.URL); !errors.Is(err, errNoPublishedPluginRelease) {
		t.Fatalf("404 error = %v, want errNoPublishedPluginRelease", err)
	}
}

func TestReadPluginVersion(t *testing.T) {
	path := filepath.Join(t.TempDir(), "manifest.json")
	if err := os.WriteFile(path, []byte(`{"version":"1.6.2"}`), 0o600); err != nil {
		t.Fatal(err)
	}
	if actual := readPluginVersion(path); actual != "1.6.2" {
		t.Fatalf("readPluginVersion() = %q", actual)
	}
}

func TestAggregateState(t *testing.T) {
	tests := []struct {
		name string
		runs []WorkflowRun
		want string
	}{
		{name: "empty", runs: nil, want: "idle"},
		{name: "success", runs: []WorkflowRun{{State: "success"}}, want: "success"},
		{name: "failure", runs: []WorkflowRun{{State: "success"}, {State: "failure"}}, want: "failure"},
		{name: "running wins", runs: []WorkflowRun{{State: "failure"}, {State: "running"}}, want: "running"},
		{name: "no runs", runs: []WorkflowRun{{State: "none"}}, want: "idle"},
	}
	for _, test := range tests {
		t.Run(test.name, func(t *testing.T) {
			if actual := aggregateState(test.runs); actual != test.want {
				t.Fatalf("aggregateState() = %q, want %q", actual, test.want)
			}
		})
	}
}

func TestNormalizeConfigMigratesGitHubRepositories(t *testing.T) {
	value := Config{
		Selected:   []string{"owner/project"},
		Paused:     []string{"owner/project", "owner/not-selected"},
		LocalRepos: map[string]string{"owner/project": "/tmp/project"},
	}
	normalizeConfig(&value)
	if !reflect.DeepEqual(value.Selected, []string{"github:owner/project"}) {
		t.Fatalf("Selected = %#v", value.Selected)
	}
	if !reflect.DeepEqual(value.Paused, []string{"github:owner/project"}) {
		t.Fatalf("Paused = %#v", value.Paused)
	}
	if value.LocalRepos["github:owner/project"] != "/tmp/project" {
		t.Fatalf("LocalRepos = %#v", value.LocalRepos)
	}
	if len(value.Sources) != 1 || value.Sources[0].ID != "github" {
		t.Fatalf("Sources = %#v", value.Sources)
	}
	if value.Sources[0].AuthMode != "cli" {
		t.Fatalf("GitHub auth mode = %q", value.Sources[0].AuthMode)
	}
}

func TestActiveRepositoryIDsExcludesPausedSelections(t *testing.T) {
	config := Config{
		Selected: []string{"github:owner/one", "forgejo:owner/two", "github:owner/three"},
		Paused:   []string{"forgejo:owner/two"},
	}
	want := []string{"github:owner/one", "github:owner/three"}
	if actual := activeRepositoryIDs(config); !reflect.DeepEqual(actual, want) {
		t.Fatalf("activeRepositoryIDs() = %#v, want %#v", actual, want)
	}
}

func TestNormalizeConfigPreservesGitHubTokenSource(t *testing.T) {
	value := Config{Sources: []Source{{ID: "github-work", Type: "github", Name: "Work"}}}
	normalizeConfig(&value)
	if len(value.Sources) != 2 {
		t.Fatalf("Sources = %#v", value.Sources)
	}
	tokenSource := value.Sources[1]
	if tokenSource.AuthMode != "token" || tokenSource.BaseURL != "https://github.com" ||
		tokenSource.APIURL != "https://api.github.com" {
		t.Fatalf("token source = %#v", tokenSource)
	}
}

func TestSaveJSONUsesPrivatePermissions(t *testing.T) {
	path := filepath.Join(t.TempDir(), "nested", "config.json")
	if err := saveJSON(path, map[string]string{"source": "forgejo"}); err != nil {
		t.Fatal(err)
	}
	info, err := os.Stat(path)
	if err != nil {
		t.Fatal(err)
	}
	if mode := info.Mode().Perm(); mode != 0o600 {
		t.Fatalf("saved file mode = %#o, want 0600", mode)
	}
}

func TestLoadJSONTightensExistingPermissions(t *testing.T) {
	path := filepath.Join(t.TempDir(), "config.json")
	if err := os.WriteFile(path, []byte("{\"source\":\"github\"}\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	var value map[string]string
	if err := loadJSON(path, &value); err != nil {
		t.Fatal(err)
	}
	info, err := os.Stat(path)
	if err != nil {
		t.Fatal(err)
	}
	if mode := info.Mode().Perm(); mode != 0o600 {
		t.Fatalf("loaded file mode = %#o, want 0600", mode)
	}
}

func TestEnsurePushTriggerFileTightensExistingPermissions(t *testing.T) {
	stateHome := t.TempDir()
	t.Setenv("XDG_STATE_HOME", stateHome)
	path := triggerPath()
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(path, []byte("{\"timestamp\":0}\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	ensurePushTriggerFile()
	info, err := os.Stat(path)
	if err != nil {
		t.Fatal(err)
	}
	if mode := info.Mode().Perm(); mode != 0o600 {
		t.Fatalf("push trigger file mode = %#o, want 0600", mode)
	}
}

func TestHostedGitName(t *testing.T) {
	source := Source{ID: "forgejo-local", Type: "forgejo", BaseURL: "http://forgejo.localhost:3000"}
	tests := map[string]string{
		"ssh://git@forgejo.localhost:2222/owner/project.git": "owner/project",
		"git@forgejo.localhost:owner/project.git":            "owner/project",
		"http://forgejo.localhost:3000/owner/project.git":    "owner/project",
		"https://github.com/owner/project.git":               "",
	}
	for remote, expected := range tests {
		if actual := hostedGitName(source, remote); actual != expected {
			t.Errorf("hostedGitName(%q) = %q, want %q", remote, actual, expected)
		}
	}
	gitea := Source{ID: "gitea-local", Type: "gitea", BaseURL: "http://gitea.localhost:3100/git"}
	if actual := hostedGitName(gitea, "ssh://git@gitea.localhost:2223/git/owner/project.git"); actual != "owner/project" {
		t.Fatalf("hostedGitName() for Gitea = %q, want owner/project", actual)
	}
}

func TestRepositoryIDsForRemote(t *testing.T) {
	config := defaultConfig()
	config.Sources = append(config.Sources, Source{
		ID: "forgejo-local", Type: "forgejo", Name: "Local Forgejo",
		BaseURL: "http://forgejo.localhost:3000",
	})
	actual := repositoryIDsForRemote(config, "ssh://git@forgejo.localhost:2222/owner/project.git")
	if !reflect.DeepEqual(actual, []string{"forgejo-local:owner/project"}) {
		t.Fatalf("repositoryIDsForRemote() = %#v", actual)
	}
}

func TestRepositoryIDsForGiteaRemote(t *testing.T) {
	config := defaultConfig()
	config.Sources = append(config.Sources, Source{
		ID: "gitea-local", Type: "gitea", Name: "Local Gitea",
		BaseURL: "http://gitea.localhost:3100",
	})
	actual := repositoryIDsForRemote(config, "ssh://git@gitea.localhost:2223/owner/project.git")
	if !reflect.DeepEqual(actual, []string{"gitea-local:owner/project"}) {
		t.Fatalf("repositoryIDsForRemote() = %#v", actual)
	}
}

func TestRepositoryIDsForGitLabRemoteWithNestedGroupAndBasePath(t *testing.T) {
	config := defaultConfig()
	config.Sources = append(config.Sources, Source{
		ID: "gitlab-work", Type: "gitlab", Name: "Work GitLab",
		BaseURL: "https://code.example.com/gitlab",
	})
	actual := repositoryIDsForRemote(config, "git@code.example.com:gitlab/group/subgroup/project.git")
	if !reflect.DeepEqual(actual, []string{"gitlab-work:group/subgroup/project"}) {
		t.Fatalf("repositoryIDsForRemote() = %#v", actual)
	}
}

func TestRepositoryIDsForGitHubRemoteIncludesEveryGitHubSource(t *testing.T) {
	config := defaultConfig()
	config.Sources = append(config.Sources, Source{
		ID: "github-work", Type: "github", Name: "Work", AuthMode: "token",
	})
	actual := repositoryIDsForRemote(config, "git@github.com:owner/project.git")
	want := []string{"github-work:owner/project", "github:owner/project"}
	if !reflect.DeepEqual(actual, want) {
		t.Fatalf("repositoryIDsForRemote() = %#v, want %#v", actual, want)
	}
}

func TestHostedActionsRunState(t *testing.T) {
	tests := []struct {
		status     string
		conclusion string
		expected   string
	}{
		{status: "waiting", expected: "running"},
		{status: "pending", expected: "running"},
		{status: "in_progress", expected: "running"},
		{status: "running", expected: "running"},
		{status: "success", expected: "success"},
		{status: "completed", conclusion: "success", expected: "success"},
		{status: "failure", expected: "failure"},
		{status: "canceled", expected: "cancelled"},
		{status: "cancelled", expected: "cancelled"},
		{expected: "none"},
		{status: "future", expected: "error"},
	}
	for _, test := range tests {
		if actual := hostedActionsRunState(test.status, test.conclusion); actual != test.expected {
			t.Errorf("hostedActionsRunState(%q, %q) = %q, want %q",
				test.status, test.conclusion, actual, test.expected)
		}
	}
}

func TestHostedActionsRequest(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(response http.ResponseWriter, request *http.Request) {
		if request.URL.Path != "/forge/api/v1/user/repos" || request.URL.Query().Get("page") != "2" {
			t.Errorf("unexpected URL: %s", request.URL.String())
		}
		if request.Header.Get("Authorization") != "token test-token" {
			t.Errorf("Authorization = %q", request.Header.Get("Authorization"))
		}
		_ = json.NewEncoder(response).Encode([]RemoteRepo{{Name: "owner/project"}})
	}))
	defer server.Close()

	var repositories []RemoteRepo
	source := Source{Type: "forgejo", BaseURL: server.URL + "/forge"}
	if err := hostedActionsRequest(source, "test-token", "user/repos?page=2", &repositories); err != nil {
		t.Fatal(err)
	}
	if len(repositories) != 1 || repositories[0].Name != "owner/project" {
		t.Fatalf("repositories = %#v", repositories)
	}
}

func TestGitLabRequestPreservesEncodedProjectPath(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(response http.ResponseWriter, request *http.Request) {
		if request.URL.EscapedPath() != "/gitlab/api/v4/projects/group%2Fsubgroup%2Fproject/pipelines" ||
			request.URL.Query().Get("ref") != "main" {
			t.Errorf("unexpected URL: %s", request.URL.String())
		}
		if request.Header.Get("PRIVATE-TOKEN") != "test-token" {
			t.Errorf("PRIVATE-TOKEN = %q", request.Header.Get("PRIVATE-TOKEN"))
		}
		_ = json.NewEncoder(response).Encode([]gitlabPipeline{})
	}))
	defer server.Close()

	var pipelines []gitlabPipeline
	source := Source{Type: "gitlab", BaseURL: server.URL + "/gitlab"}
	requestPath := "projects/" + url.PathEscape("group/subgroup/project") + "/pipelines?ref=main"
	if err := gitlabRequest(source, "test-token", requestPath, &pipelines); err != nil {
		t.Fatal(err)
	}
}

func TestGitLabAccessibleRepositories(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(response http.ResponseWriter, request *http.Request) {
		query := request.URL.Query()
		if request.URL.Path != "/api/v4/projects" || query.Get("membership") != "true" ||
			query.Get("archived") != "false" || query.Get("simple") != "true" ||
			query.Get("per_page") != "100" || query.Get("page") != "1" {
			t.Errorf("unexpected URL: %s", request.URL.String())
		}
		_ = json.NewEncoder(response).Encode([]gitlabProject{
			{PathWithNamespace: "group/subgroup/project", Visibility: "internal", LastActivityAt: "2026-08-22T10:00:00Z"},
			{PathWithNamespace: "group/archived", Archived: true},
		})
	}))
	defer server.Close()

	source := Source{ID: "gitlab-work", Type: "gitlab", BaseURL: server.URL}
	t.Setenv(sourceTokenEnvironmentName(source.ID), "test-token")
	repositories, err := gitlabAccessibleRepositories(source)
	if err != nil {
		t.Fatal(err)
	}
	if len(repositories) != 1 || repositories[0].Name != "group/subgroup/project" ||
		!repositories[0].Private || repositories[0].PushedAt != "2026-08-22T10:00:00Z" {
		t.Fatalf("repositories = %#v", repositories)
	}
}

func TestGitLabSourceConnection(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(response http.ResponseWriter, request *http.Request) {
		if request.URL.Path != "/api/v4/user" {
			t.Errorf("unexpected URL: %s", request.URL.String())
		}
		_ = json.NewEncoder(response).Encode(gitlabUser{Username: "gitlab-user"})
	}))
	defer server.Close()

	source := Source{ID: "gitlab-work", Type: "gitlab", Name: "Work GitLab", BaseURL: server.URL}
	status := testSource(source, "test-token")
	if status.State != "connected" || status.User != "gitlab-user" {
		t.Fatalf("status = %#v", status)
	}
}

func TestGitLabPipelineState(t *testing.T) {
	tests := map[string]string{
		"created": "running", "waiting_for_resource": "running", "preparing": "running",
		"waiting_for_callback": "running", "pending": "running", "running": "running",
		"scheduled": "running", "manual": "running", "canceling": "running",
		"success": "success", "failed": "failure", "canceled": "cancelled",
		"skipped": "skipped", "": "none", "future": "error",
	}
	for status, expected := range tests {
		if actual := gitlabPipelineState(status); actual != expected {
			t.Errorf("gitlabPipelineState(%q) = %q, want %q", status, actual, expected)
		}
	}
}

func TestGitLabLatestPipeline(t *testing.T) {
	repositoryPath := t.TempDir()
	if output, err := exec.Command("git", "-C", repositoryPath, "init", "--quiet", "--initial-branch=main").CombinedOutput(); err != nil {
		t.Fatalf("git init: %v: %s", err, output)
	}
	server := httptest.NewServer(http.HandlerFunc(func(response http.ResponseWriter, request *http.Request) {
		if request.URL.EscapedPath() != "/api/v4/projects/group%2Fsubgroup%2Fproject/pipelines" ||
			request.URL.Query().Get("ref") != "main" || request.URL.Query().Get("per_page") != "1" ||
			request.URL.Query().Get("order_by") != "id" || request.URL.Query().Get("sort") != "desc" {
			t.Errorf("unexpected URL: %s", request.URL.String())
		}
		_ = json.NewEncoder(response).Encode([]gitlabPipeline{{
			ID: 91, Status: "success", Ref: "main", Name: "Build and test",
			WebURL:    "https://gitlab.example/group/subgroup/project/-/pipelines/91",
			CreatedAt: "2026-08-22T11:00:00Z", UpdatedAt: "2026-08-22T11:02:00Z",
		}})
	}))
	defer server.Close()

	source := Source{ID: "gitlab-work", Type: "gitlab", Name: "Work GitLab", BaseURL: server.URL}
	t.Setenv(sourceTokenEnvironmentName(source.ID), "test-token")
	run := gitlabLatestPipeline(source, "gitlab-work:group/subgroup/project", "group/subgroup/project", repositoryPath)
	if run.State != "success" || run.ID != 91 || run.Workflow != "Build and test" ||
		run.Branch != "main" || run.Conclusion != "success" || run.UpdatedAt != "2026-08-22T11:02:00Z" {
		t.Fatalf("run = %#v", run)
	}
}

func TestGiteaLatestRun(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(response http.ResponseWriter, request *http.Request) {
		if request.URL.Path != "/api/v1/repos/owner/project/actions/runs" || request.URL.Query().Get("limit") != "20" {
			t.Errorf("unexpected URL: %s", request.URL.String())
		}
		_ = json.NewEncoder(response).Encode(hostedActionsRunsResponse{Runs: []hostedActionsWorkflowRun{{
			ID: 73, DisplayTitle: "Test Gitea", Path: "ci.yml@refs/heads/main", HeadBranch: "main",
			Status: "completed", Conclusion: "success", HTMLURL: "https://gitea.example/owner/project/actions/runs/73",
			UpdatedAt: "2026-08-22T12:00:00Z",
		}}})
	}))
	defer server.Close()

	source := Source{ID: "gitea-work", Type: "gitea", Name: "Work Gitea", BaseURL: server.URL}
	t.Setenv(sourceTokenEnvironmentName(source.ID), "test-token")
	run := hostedActionsLatestRun(source, "gitea-work:owner/project", "owner/project", "")
	if run.State != "success" || run.ID != 73 || run.Workflow != "ci" || run.Branch != "main" || run.Title != "Test Gitea" {
		t.Fatalf("run = %#v", run)
	}
}

func TestGiteaLatestRunPrefersNewActiveRunWithEpochCompletion(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(response http.ResponseWriter, request *http.Request) {
		_ = json.NewEncoder(response).Encode(hostedActionsRunsResponse{Runs: []hostedActionsWorkflowRun{
			{
				ID: 74, DisplayTitle: "Running Gitea", Path: "ci.yml@refs/heads/main", HeadBranch: "main",
				Status: "in_progress", StartedAt: "2026-08-22T13:00:00Z",
				CompletedAt: "1970-01-01T00:00:00Z",
			},
			{
				ID: 73, DisplayTitle: "Previous Gitea", Path: "ci.yml@refs/heads/main", HeadBranch: "main",
				Status: "completed", Conclusion: "success", StartedAt: "2026-08-22T12:00:00Z",
				CompletedAt: "2026-08-22T12:01:00Z",
			},
		}})
	}))
	defer server.Close()

	source := Source{ID: "gitea-work", Type: "gitea", Name: "Work Gitea", BaseURL: server.URL}
	t.Setenv(sourceTokenEnvironmentName(source.ID), "test-token")
	run := hostedActionsLatestRun(source, "gitea-work:owner/project", "owner/project", "")
	if run.State != "running" || run.ID != 74 || run.UpdatedAt != "2026-08-22T13:00:00Z" {
		t.Fatalf("run = %#v", run)
	}
}

func TestForgejoLatestRun(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(response http.ResponseWriter, request *http.Request) {
		_ = json.NewEncoder(response).Encode(hostedActionsRunsResponse{Runs: []hostedActionsWorkflowRun{{
			ID: 41, Title: "Test Forgejo", WorkflowID: "smoke.yml", PrettyRef: "main",
			Status: "success", HTMLURL: "https://forgejo.example/owner/project/actions/runs/41",
			Updated: "2026-08-22T11:00:00Z",
		}}})
	}))
	defer server.Close()

	source := Source{ID: "forgejo-work", Type: "forgejo", Name: "Work Forgejo", BaseURL: server.URL}
	t.Setenv(sourceTokenEnvironmentName(source.ID), "test-token")
	run := hostedActionsLatestRun(source, "forgejo-work:owner/project", "owner/project", "")
	if run.State != "success" || run.ID != 41 || run.Workflow != "smoke" || run.Branch != "main" || run.Title != "Test Forgejo" {
		t.Fatalf("run = %#v", run)
	}
}

func TestGitHubRequest(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(response http.ResponseWriter, request *http.Request) {
		if request.URL.Path != "/api/user" {
			t.Errorf("unexpected URL: %s", request.URL.String())
		}
		if request.Header.Get("Authorization") != "Bearer test-token" {
			t.Errorf("Authorization = %q", request.Header.Get("Authorization"))
		}
		if request.Header.Get("Accept") != "application/vnd.github+json" {
			t.Errorf("Accept = %q", request.Header.Get("Accept"))
		}
		_ = json.NewEncoder(response).Encode(githubAPIUser{Login: "octocat"})
	}))
	defer server.Close()

	var user githubAPIUser
	source := Source{APIURL: server.URL + "/api"}
	if err := githubRequest(source, "test-token", "user", &user); err != nil {
		t.Fatal(err)
	}
	if user.Login != "octocat" {
		t.Fatalf("user = %#v", user)
	}
}

func TestGitHubTokenSourceConnection(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(response http.ResponseWriter, request *http.Request) {
		if request.URL.Path != "/user" {
			t.Errorf("unexpected URL: %s", request.URL.String())
		}
		_ = json.NewEncoder(response).Encode(githubAPIUser{Login: "work-user"})
	}))
	defer server.Close()

	source := Source{ID: "github-work", Type: "github", Name: "Work", AuthMode: "token", APIURL: server.URL}
	status := testSource(source, "test-token")
	if status.State != "connected" || status.User != "work-user" {
		t.Fatalf("status = %#v", status)
	}
}

func TestGitHubTokenAccessibleRepositories(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(response http.ResponseWriter, request *http.Request) {
		if request.URL.Path != "/user/repos" || request.URL.Query().Get("affiliation") != "owner,collaborator,organization_member" {
			t.Errorf("unexpected URL: %s", request.URL.String())
		}
		_ = json.NewEncoder(response).Encode([]RemoteRepo{
			{Name: "owner/project"},
			{Name: "owner/archived", Archived: true},
		})
	}))
	defer server.Close()

	source := Source{ID: "github-work", Type: "github", AuthMode: "token", APIURL: server.URL}
	repositories, err := githubTokenAccessibleRepositoriesWithToken(source, "test-token")
	if err != nil {
		t.Fatal(err)
	}
	if len(repositories) != 1 || repositories[0].Name != "owner/project" {
		t.Fatalf("repositories = %#v", repositories)
	}
}

func TestGitHubTokenLatestRun(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(response http.ResponseWriter, request *http.Request) {
		if request.URL.Path != "/repos/owner/project/actions/runs" || request.URL.Query().Get("per_page") != "1" {
			t.Errorf("unexpected URL: %s", request.URL.String())
		}
		_ = json.NewEncoder(response).Encode(githubAPIRunsResponse{WorkflowRuns: []githubAPIWorkflowRun{{
			ID: 42, Status: "completed", Conclusion: "success", Name: "CI", HeadBranch: "main",
			HTMLURL: "https://github.com/owner/project/actions/runs/42", DisplayTitle: "Test", UpdatedAt: "2026-08-21T12:00:00Z",
		}}})
	}))
	defer server.Close()

	source := Source{ID: "github-work", Type: "github", Name: "Work", AuthMode: "token", APIURL: server.URL}
	run := githubTokenLatestRunWithToken(source, "github-work:owner/project", "owner/project", "", "test-token")
	if run.State != "success" || run.ID != 42 || run.Workflow != "CI" || run.Branch != "main" {
		t.Fatalf("run = %#v", run)
	}
}

func TestSourceSlug(t *testing.T) {
	if actual := sourceSlug("github", "Work GitHub"); actual != "github-work" {
		t.Fatalf("sourceSlug() = %q", actual)
	}
}

func TestReadSecretReturnsAfterNewlineWithoutWaitingForEOF(t *testing.T) {
	reader, writer, err := os.Pipe()
	if err != nil {
		t.Fatal(err)
	}
	defer reader.Close()
	defer writer.Close()

	type result struct {
		value string
		err   error
	}
	completed := make(chan result, 1)
	go func() {
		value, readErr := readSecret(reader)
		completed <- result{value: value, err: readErr}
	}()
	if _, err := writer.WriteString("test-token\n"); err != nil {
		t.Fatal(err)
	}

	select {
	case actual := <-completed:
		if actual.err != nil || actual.value != "test-token" {
			t.Fatalf("readSecret() = %q, %v", actual.value, actual.err)
		}
	case <-time.After(time.Second):
		t.Fatal("readSecret waited for EOF after receiving a complete line")
	}
}

func TestGitHubTokenSourceDoesNotExposeInaccessibleLocalRepositories(t *testing.T) {
	config := defaultConfig()
	config.Sources = append(config.Sources, Source{
		ID: "github-work", Type: "github", AuthMode: "token",
	})
	if allowsLocalRepositoryFallback(config, "github-work:owner/private") {
		t.Fatal("token source allowed a local repository missing from its API results")
	}
	if !allowsLocalRepositoryFallback(config, "github:owner/private") {
		t.Fatal("built-in GitHub source no longer allows its existing local fallback")
	}
}

func TestUniqueSorted(t *testing.T) {
	actual := uniqueSorted([]string{"b/repo", "", "a/repo", "b/repo"})
	if len(actual) != 2 || actual[0] != "a/repo" || actual[1] != "b/repo" {
		t.Fatalf("uniqueSorted() = %#v", actual)
	}
}

func TestCompletionNotificationArgs(t *testing.T) {
	item := WorkflowRun{
		Repo: "owner/project", SourceName: "GitHub", Workflow: "Deploy", Branch: "main", State: "success",
		URL: "https://github.com/owner/project/actions/runs/123",
	}
	want := []string{
		"notification", "send",
		"--app-name", "Git Actions Status",
		"--glyph", "\uf841",
		"--urgency", "normal",
		"--exec", "xdg-open 'https://github.com/owner/project/actions/runs/123'",
		"GAS: Passed", "GitHub · owner/project · main · Deploy",
	}
	if actual := completionNotificationArgs(item); !reflect.DeepEqual(actual, want) {
		t.Fatalf("completionNotificationArgs() = %#v, want %#v", actual, want)
	}
}

func TestShellQuote(t *testing.T) {
	if actual, want := shellQuote("it's safe"), `'it'"'"'s safe'`; actual != want {
		t.Fatalf("shellQuote() = %q, want %q", actual, want)
	}
}

func TestNormalizeConfigMonitoringDefaults(t *testing.T) {
	value := Config{}
	normalizeConfig(&value)
	if value.MonitoringMode != "hybrid" || value.PollingInterval != 120 ||
		value.ActivePollingInterval != 15 || value.PushDetectionTimeout != 90 {
		t.Fatalf("normalizeConfig() monitoring defaults = %#v", value)
	}
}

func TestManagedHookContent(t *testing.T) {
	actual := managedHookContent("/tmp/backend go", "/tmp/project path")
	want := "#!/bin/sh\n# omarchy-ci-monitor-managed\n'/tmp/backend go' trigger-remote '/tmp/project path' \"$1\" \"$2\"\n"
	if actual != want {
		t.Fatalf("managedHookContent() = %q, want %q", actual, want)
	}
}

func TestBackendLauncherPathUsesWrapper(t *testing.T) {
	t.Setenv("GAS_BACKEND_LAUNCHER", "/tmp/GAS backend")
	actual, err := backendLauncherPath()
	if err != nil {
		t.Fatal(err)
	}
	if want := "/tmp/GAS backend"; actual != want {
		t.Fatalf("backendLauncherPath() = %q, want %q", actual, want)
	}
}

func TestSyncHooksPreservesExistingHooks(t *testing.T) {
	if _, err := exec.LookPath("git"); err != nil {
		t.Skip("git is not installed")
	}
	managedRepo := filepath.Join(t.TempDir(), "managed")
	conflictRepo := filepath.Join(t.TempDir(), "conflict")
	for _, path := range []string{managedRepo, conflictRepo} {
		if err := os.MkdirAll(path, 0o755); err != nil {
			t.Fatal(err)
		}
		if output, err := exec.Command("git", "-C", path, "init", "--quiet").CombinedOutput(); err != nil {
			t.Fatalf("git init: %v: %s", err, output)
		}
	}
	conflictHook := filepath.Join(conflictRepo, ".git", "hooks", "pre-push")
	if err := os.WriteFile(conflictHook, []byte("#!/bin/sh\necho existing\n"), 0o755); err != nil {
		t.Fatal(err)
	}

	config := Config{
		Selected: []string{"github:owner/managed", "github:owner/conflict"},
		LocalRepos: map[string]string{
			"github:owner/managed": managedRepo, "github:owner/conflict": conflictRepo,
		},
		MonitoringMode: "hybrid",
	}
	status, err := syncHooks(config)
	if err != nil {
		t.Fatal(err)
	}
	if !reflect.DeepEqual(status.Installed, []string{"github:owner/managed"}) ||
		!reflect.DeepEqual(status.Conflicts, []string{"github:owner/conflict"}) {
		t.Fatalf("syncHooks() = %#v", status)
	}
	managedData, err := os.ReadFile(filepath.Join(managedRepo, ".git", "hooks", "pre-push"))
	if err != nil || !strings.Contains(string(managedData), managedHookMarker) {
		t.Fatalf("managed hook not installed: %v, %q", err, managedData)
	}
	conflictData, err := os.ReadFile(conflictHook)
	if err != nil || string(conflictData) != "#!/bin/sh\necho existing\n" {
		t.Fatalf("existing hook changed: %v, %q", err, conflictData)
	}

	config.Paused = []string{"github:owner/managed"}
	if _, err := syncHooks(config); err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(filepath.Join(managedRepo, ".git", "hooks", "pre-push")); !os.IsNotExist(err) {
		t.Fatalf("managed hook remains for paused repository: %v", err)
	}
	if _, err := os.Stat(conflictHook); err != nil {
		t.Fatalf("existing hook was removed while pausing another repository: %v", err)
	}

	config.Paused = nil
	if _, err := syncHooks(config); err != nil {
		t.Fatal(err)
	}
	config.MonitoringMode = "interval"
	if _, err := syncHooks(config); err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(filepath.Join(managedRepo, ".git", "hooks", "pre-push")); !os.IsNotExist(err) {
		t.Fatalf("managed hook was not removed: %v", err)
	}
	if _, err := os.Stat(conflictHook); err != nil {
		t.Fatalf("existing hook was removed: %v", err)
	}
}

func TestSetPausedCommandKeepsOnlySelectedRepositories(t *testing.T) {
	t.Setenv("XDG_CONFIG_HOME", t.TempDir())
	t.Setenv("XDG_STATE_HOME", t.TempDir())
	config := defaultConfig()
	config.Selected = []string{"github:owner/one", "github:owner/two"}
	config.MonitoringMode = "interval"
	if err := saveJSON(configPath(), config); err != nil {
		t.Fatal(err)
	}
	values := `["github:owner/two","github:owner/not-selected"]`
	if err := execute([]string{"set-paused", values}); err != nil {
		t.Fatal(err)
	}
	current := loadConfig()
	want := []string{"github:owner/two"}
	if !reflect.DeepEqual(current.Paused, want) {
		t.Fatalf("Paused = %#v, want %#v", current.Paused, want)
	}
}

func TestUninstallCommandRemovesManagedHooks(t *testing.T) {
	if _, err := exec.LookPath("git"); err != nil {
		t.Skip("git is not installed")
	}
	configRoot := t.TempDir()
	stateRoot := t.TempDir()
	t.Setenv("XDG_CONFIG_HOME", configRoot)
	t.Setenv("XDG_STATE_HOME", stateRoot)

	repositoryPath := filepath.Join(t.TempDir(), "repository")
	if err := os.MkdirAll(repositoryPath, 0o755); err != nil {
		t.Fatal(err)
	}
	if output, err := exec.Command("git", "-C", repositoryPath, "init", "--quiet").CombinedOutput(); err != nil {
		t.Fatalf("git init: %v: %s", err, output)
	}

	config := defaultConfig()
	config.Selected = []string{"github:owner/project"}
	config.LocalRepos = map[string]string{"github:owner/project": repositoryPath}
	if err := saveJSON(configPath(), config); err != nil {
		t.Fatal(err)
	}
	if _, err := syncHooks(config); err != nil {
		t.Fatal(err)
	}

	hookPath := filepath.Join(repositoryPath, ".git", "hooks", "pre-push")
	if _, err := os.Stat(hookPath); err != nil {
		t.Fatalf("managed hook was not installed: %v", err)
	}
	if err := execute([]string{"uninstall"}); err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(hookPath); !os.IsNotExist(err) {
		t.Fatalf("managed hook remains after uninstall: %v", err)
	}
}
