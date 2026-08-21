package main

import (
	"os"
	"os/exec"
	"path/filepath"
	"reflect"
	"strings"
	"testing"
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

func TestUniqueSorted(t *testing.T) {
	actual := uniqueSorted([]string{"b/repo", "", "a/repo", "b/repo"})
	if len(actual) != 2 || actual[0] != "a/repo" || actual[1] != "b/repo" {
		t.Fatalf("uniqueSorted() = %#v", actual)
	}
}

func TestCompletionNotificationArgs(t *testing.T) {
	item := WorkflowRun{
		Repo: "owner/project", Workflow: "Deploy", State: "success",
		URL: "https://github.com/owner/project/actions/runs/123",
	}
	want := []string{
		"notification", "send",
		"--app-name", "GitHub Actions Status",
		"--glyph", "\uf841",
		"--urgency", "normal",
		"--exec", "xdg-open 'https://github.com/owner/project/actions/runs/123'",
		"GitHub Actions Status: Passed", "owner/project · Deploy",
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
	actual := managedHookContent("/tmp/backend go", "owner/project")
	want := "#!/bin/sh\n# omarchy-ci-monitor-managed\n'/tmp/backend go' trigger 'owner/project'\n"
	if actual != want {
		t.Fatalf("managedHookContent() = %q, want %q", actual, want)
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
		Selected: []string{"owner/managed", "owner/conflict"},
		LocalRepos: map[string]string{
			"owner/managed": managedRepo, "owner/conflict": conflictRepo,
		},
		MonitoringMode: "hybrid",
	}
	status, err := syncHooks(config)
	if err != nil {
		t.Fatal(err)
	}
	if !reflect.DeepEqual(status.Installed, []string{"owner/managed"}) ||
		!reflect.DeepEqual(status.Conflicts, []string{"owner/conflict"}) {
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
	config.Selected = []string{"owner/project"}
	config.LocalRepos = map[string]string{"owner/project": repositoryPath}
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
