package main

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io/fs"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"
)

type Config struct {
	Roots                 []string          `json:"roots"`
	Selected              []string          `json:"selected"`
	LocalRepos            map[string]string `json:"localRepos"`
	MonitoringMode        string            `json:"monitoringMode"`
	PollingInterval       int               `json:"pollingInterval"`
	ActivePollingInterval int               `json:"activePollingInterval"`
	PushDetectionTimeout  int               `json:"pushDetectionTimeout"`
}

type HookStatus struct {
	Installed []string `json:"installed"`
	Conflicts []string `json:"conflicts"`
}

type ConfigOutput struct {
	Config
	TriggerPath string     `json:"triggerPath"`
	Hooks       HookStatus `json:"hooks"`
}

type PushTrigger struct {
	Repo      string `json:"repo"`
	Timestamp int64  `json:"timestamp"`
}

type RepoOption struct {
	Value       string `json:"value"`
	Label       string `json:"label"`
	Description string `json:"description"`
}

type RemoteRepo struct {
	Name     string `json:"full_name"`
	Private  bool   `json:"private"`
	Archived bool   `json:"archived"`
	PushedAt string `json:"pushed_at"`
}

type repoRecord struct {
	Name     string
	Private  bool
	PushedAt string
}

type WorkflowRun struct {
	Repo       string `json:"repo"`
	ID         int64  `json:"id,omitempty"`
	State      string `json:"state"`
	Status     string `json:"status,omitempty"`
	Conclusion string `json:"conclusion,omitempty"`
	Workflow   string `json:"workflow,omitempty"`
	Branch     string `json:"branch,omitempty"`
	Title      string `json:"title,omitempty"`
	URL        string `json:"url,omitempty"`
	UpdatedAt  string `json:"updatedAt,omitempty"`
	Error      string `json:"error,omitempty"`
}

type ghWorkflowRun struct {
	DatabaseID int64  `json:"databaseId"`
	Status     string `json:"status"`
	Conclusion string `json:"conclusion"`
	Workflow   string `json:"workflowName"`
	HeadBranch string `json:"headBranch"`
	URL        string `json:"url"`
	Title      string `json:"displayTitle"`
	UpdatedAt  string `json:"updatedAt"`
}

type StatusResult struct {
	State   string        `json:"state"`
	Runs    []WorkflowRun `json:"runs"`
	Message string        `json:"message"`
}

type SeenRun struct {
	ID    string `json:"id"`
	State string `json:"state"`
}

var githubRemotePatterns = []*regexp.Regexp{
	regexp.MustCompile(`(?i)^git@github\.com:([^/]+/[^/]+?)(?:\.git)?$`),
	regexp.MustCompile(`(?i)^ssh://git@github\.com/([^/]+/[^/]+?)(?:\.git)?$`),
	regexp.MustCompile(`(?i)^https?://github\.com/([^/]+/[^/]+?)(?:\.git)?/?$`),
}

func xdgPath(envName, fallback string) string {
	if value := os.Getenv(envName); value != "" {
		return value
	}
	home, _ := os.UserHomeDir()
	return filepath.Join(home, fallback)
}

func configPath() string {
	return filepath.Join(xdgPath("XDG_CONFIG_HOME", ".config"), "omarchy", "github-actions.json")
}

func seenPath() string {
	return filepath.Join(xdgPath("XDG_STATE_HOME", filepath.Join(".local", "state")), "omarchy", "github-actions", "seen.json")
}

func triggerPath() string {
	return filepath.Join(xdgPath("XDG_STATE_HOME", filepath.Join(".local", "state")), "omarchy", "github-actions", "push-trigger.json")
}

func defaultConfig() Config {
	return Config{
		Roots: []string{}, Selected: []string{}, LocalRepos: map[string]string{},
		MonitoringMode: "hybrid", PollingInterval: 120,
		ActivePollingInterval: 15, PushDetectionTimeout: 90,
	}
}

func normalizeConfig(value *Config) {
	if value.Roots == nil {
		value.Roots = []string{}
	}
	if value.Selected == nil {
		value.Selected = []string{}
	}
	if value.LocalRepos == nil {
		value.LocalRepos = map[string]string{}
	}
	if value.MonitoringMode != "push" && value.MonitoringMode != "interval" && value.MonitoringMode != "hybrid" {
		value.MonitoringMode = "hybrid"
	}
	if value.PollingInterval < 30 {
		value.PollingInterval = 120
	}
	if value.ActivePollingInterval < 5 {
		value.ActivePollingInterval = 15
	}
	if value.PushDetectionTimeout < 30 {
		value.PushDetectionTimeout = 90
	}
}

func loadJSON(path string, target any) error {
	data, err := os.ReadFile(path)
	if err != nil {
		return err
	}
	return json.Unmarshal(data, target)
}

func loadConfig() Config {
	value := defaultConfig()
	if err := loadJSON(configPath(), &value); err != nil {
		return value
	}
	normalizeConfig(&value)
	return value
}

func saveJSON(path string, value any) error {
	data, err := json.MarshalIndent(value, "", "  ")
	if err != nil {
		return err
	}
	data = append(data, '\n')
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		return err
	}
	temporary := path + ".tmp"
	if err := os.WriteFile(temporary, data, 0o644); err != nil {
		return err
	}
	return os.Rename(temporary, path)
}

func quietEnvironment() []string {
	environment := os.Environ()
	for index, item := range environment {
		if strings.HasPrefix(item, "MISE_QUIET=") {
			environment[index] = "MISE_QUIET=1"
			return environment
		}
	}
	return append(environment, "MISE_QUIET=1")
}

func runCommand(timeout time.Duration, name string, arguments ...string) (string, string, error) {
	ctx, cancel := context.WithTimeout(context.Background(), timeout)
	defer cancel()

	command := exec.CommandContext(ctx, name, arguments...)
	command.Env = quietEnvironment()
	var stdout bytes.Buffer
	var stderr bytes.Buffer
	command.Stdout = &stdout
	command.Stderr = &stderr
	err := command.Run()
	if errors.Is(ctx.Err(), context.DeadlineExceeded) {
		return stdout.String(), stderr.String(), fmt.Errorf("%s timed out", name)
	}
	return stdout.String(), stderr.String(), err
}

func githubName(remote string) string {
	value := strings.TrimSpace(remote)
	for _, pattern := range githubRemotePatterns {
		match := pattern.FindStringSubmatch(value)
		if len(match) == 2 {
			return strings.TrimSuffix(match[1], ".git")
		}
	}
	return ""
}

func expandPath(path string) string {
	if path == "~" || strings.HasPrefix(path, "~/") {
		home, _ := os.UserHomeDir()
		path = filepath.Join(home, strings.TrimPrefix(path, "~/"))
	}
	absolute, err := filepath.Abs(path)
	if err != nil {
		return filepath.Clean(path)
	}
	if resolved, err := filepath.EvalSymlinks(absolute); err == nil {
		return resolved
	}
	return absolute
}

func pathDepth(base, path string) int {
	relative, err := filepath.Rel(base, path)
	if err != nil || relative == "." {
		return 0
	}
	return len(strings.Split(relative, string(filepath.Separator)))
}

func scanRoot(root string, maxDepth int) map[string]string {
	base := expandPath(root)
	info, err := os.Stat(base)
	if err != nil || !info.IsDir() {
		return map[string]string{}
	}

	found := map[string]string{}
	_ = filepath.WalkDir(base, func(path string, entry fs.DirEntry, walkErr error) error {
		if walkErr != nil {
			if entry != nil && entry.IsDir() {
				return filepath.SkipDir
			}
			return nil
		}
		if !entry.IsDir() {
			return nil
		}
		if path != base && strings.HasPrefix(entry.Name(), ".") {
			return filepath.SkipDir
		}
		if pathDepth(base, path) > maxDepth {
			return filepath.SkipDir
		}
		if _, err := os.Stat(filepath.Join(path, ".git")); err != nil {
			return nil
		}

		stdout, _, err := runCommand(4*time.Second, "git", "-C", path, "remote", "get-url", "origin")
		if err == nil {
			if name := githubName(stdout); name != "" {
				found[name] = path
			}
		}
		if path != base {
			return filepath.SkipDir
		}
		return nil
	})
	return found
}

func accessibleRepositories() ([]RemoteRepo, error) {
	stdout, stderr, err := runCommand(
		45*time.Second,
		"gh", "api", "--method", "GET", "user/repos",
		"-f", "affiliation=owner,collaborator,organization_member",
		"-f", "sort=pushed", "-f", "direction=desc", "-f", "per_page=100",
		"--paginate", "--slurp",
	)
	if err != nil {
		message := strings.TrimSpace(stderr)
		if message == "" {
			message = "Unable to list GitHub repositories"
		}
		return nil, errors.New(message)
	}
	var pages [][]RemoteRepo
	if err := json.Unmarshal([]byte(stdout), &pages); err != nil {
		return nil, err
	}
	var repositories []RemoteRepo
	for _, page := range pages {
		for _, repository := range page {
			if !repository.Archived && repository.Name != "" {
				repositories = append(repositories, repository)
			}
		}
	}
	return repositories, nil
}

func repositoryOptions() ([]RepoOption, error) {
	current := loadConfig()
	local := map[string]string{}
	for _, root := range current.Roots {
		for name, path := range scanRoot(root, 6) {
			local[name] = path
		}
	}
	current.LocalRepos = local
	if err := saveJSON(configPath(), current); err != nil {
		return nil, err
	}
	if _, err := syncHooks(current); err != nil {
		return nil, err
	}

	remote, err := accessibleRepositories()
	if err != nil {
		return nil, err
	}
	byName := map[string]repoRecord{}
	for _, repository := range remote {
		byName[repository.Name] = repoRecord{Name: repository.Name, Private: repository.Private, PushedAt: repository.PushedAt}
	}
	for name := range local {
		if _, exists := byName[name]; !exists {
			byName[name] = repoRecord{Name: name}
		}
	}

	records := make([]repoRecord, 0, len(byName))
	for _, record := range byName {
		records = append(records, record)
	}
	sort.Slice(records, func(left, right int) bool {
		_, leftLocal := local[records[left].Name]
		_, rightLocal := local[records[right].Name]
		if leftLocal != rightLocal {
			return leftLocal
		}
		if leftLocal {
			return records[left].Name < records[right].Name
		}
		if records[left].PushedAt != records[right].PushedAt {
			return records[left].PushedAt > records[right].PushedAt
		}
		return records[left].Name < records[right].Name
	})

	options := make([]RepoOption, 0, len(records))
	for _, repository := range records {
		description := "GitHub · public"
		if path, exists := local[repository.Name]; exists {
			description = "On this computer · " + path
		} else if repository.Private {
			description = "GitHub · private"
		}
		options = append(options, RepoOption{Value: repository.Name, Label: repository.Name, Description: description})
	}
	return options, nil
}

func currentBranch(path string) string {
	if path == "" {
		return ""
	}
	stdout, _, err := runCommand(4*time.Second, "git", "-C", path, "branch", "--show-current")
	if err != nil {
		return ""
	}
	return strings.TrimSpace(stdout)
}

func latestRun(repository, localPath string) WorkflowRun {
	branch := currentBranch(localPath)
	arguments := []string{
		"run", "list", "--repo", repository, "--limit", "1",
		"--json", "databaseId,status,conclusion,workflowName,headBranch,url,displayTitle,updatedAt",
	}
	if branch != "" {
		arguments = append(arguments, "--branch", branch)
	}
	stdout, stderr, err := runCommand(25*time.Second, "gh", arguments...)
	if err != nil {
		return WorkflowRun{Repo: repository, State: "error", Error: strings.TrimSpace(stderr), Branch: branch}
	}
	var items []ghWorkflowRun
	if err := json.Unmarshal([]byte(stdout), &items); err != nil {
		return WorkflowRun{Repo: repository, State: "error", Error: err.Error(), Branch: branch}
	}
	if len(items) == 0 {
		return WorkflowRun{Repo: repository, State: "none", Branch: branch}
	}
	item := items[0]
	state := item.Conclusion
	if item.Status != "completed" {
		state = "running"
	} else if state == "" {
		state = "completed"
	}
	workflow := item.Workflow
	if workflow == "" {
		workflow = "Workflow"
	}
	if item.HeadBranch != "" {
		branch = item.HeadBranch
	}
	return WorkflowRun{
		Repo: repository, ID: item.DatabaseID, State: state, Status: item.Status,
		Conclusion: item.Conclusion, Workflow: workflow, Branch: branch, Title: item.Title,
		URL: item.URL, UpdatedAt: item.UpdatedAt,
	}
}

func aggregateState(runs []WorkflowRun) string {
	failures := map[string]bool{
		"failure": true, "cancelled": true, "timed_out": true,
		"action_required": true, "startup_failure": true, "error": true,
	}
	hasFailure := false
	hasSuccess := false
	for _, item := range runs {
		if item.State == "running" {
			return "running"
		}
		hasFailure = hasFailure || failures[item.State]
		hasSuccess = hasSuccess || item.State == "success"
	}
	if hasFailure {
		return "failure"
	}
	if hasSuccess {
		return "success"
	}
	return "idle"
}

func shellQuote(value string) string {
	return "'" + strings.ReplaceAll(value, "'", "'\"'\"'") + "'"
}

const managedHookMarker = "# omarchy-ci-monitor-managed"

func pushMonitoringEnabled(current Config) bool {
	return current.MonitoringMode == "push" || current.MonitoringMode == "hybrid"
}

func prePushHookPath(repositoryPath string) string {
	stdout, _, err := runCommand(4*time.Second, "git", "-C", repositoryPath, "rev-parse", "--git-path", "hooks/pre-push")
	if err != nil {
		return ""
	}
	path := strings.TrimSpace(stdout)
	if path == "" {
		return ""
	}
	if !filepath.IsAbs(path) {
		path = filepath.Join(repositoryPath, path)
	}
	return filepath.Clean(path)
}

func managedHookContent(backendPath, repository string) string {
	return "#!/bin/sh\n" + managedHookMarker + "\n" +
		shellQuote(backendPath) + " trigger " + shellQuote(repository) + "\n"
}

func inspectHooks(current Config) HookStatus {
	result := HookStatus{Installed: []string{}, Conflicts: []string{}}
	selected := map[string]bool{}
	for _, repository := range current.Selected {
		selected[repository] = true
	}
	for repository, repositoryPath := range current.LocalRepos {
		if !selected[repository] {
			continue
		}
		hookPath := prePushHookPath(repositoryPath)
		if hookPath == "" {
			continue
		}
		data, err := os.ReadFile(hookPath)
		if err != nil {
			continue
		}
		if strings.Contains(string(data), managedHookMarker) {
			result.Installed = append(result.Installed, repository)
		} else {
			result.Conflicts = append(result.Conflicts, repository)
		}
	}
	sort.Strings(result.Installed)
	sort.Strings(result.Conflicts)
	return result
}

func syncHooks(current Config) (HookStatus, error) {
	backendPath, err := os.Executable()
	if err != nil {
		return HookStatus{}, err
	}
	backendPath, _ = filepath.Abs(backendPath)
	selected := map[string]bool{}
	for _, repository := range current.Selected {
		selected[repository] = true
	}
	for repository, repositoryPath := range current.LocalRepos {
		hookPath := prePushHookPath(repositoryPath)
		if hookPath == "" {
			continue
		}
		data, readErr := os.ReadFile(hookPath)
		managed := readErr == nil && strings.Contains(string(data), managedHookMarker)
		wanted := pushMonitoringEnabled(current) && selected[repository]
		if !wanted {
			if managed {
				if err := os.Remove(hookPath); err != nil && !errors.Is(err, os.ErrNotExist) {
					return HookStatus{}, err
				}
			}
			continue
		}
		if readErr == nil && !managed {
			continue
		}
		if readErr != nil && !errors.Is(readErr, os.ErrNotExist) {
			return HookStatus{}, readErr
		}
		if err := os.MkdirAll(filepath.Dir(hookPath), 0o755); err != nil {
			return HookStatus{}, err
		}
		if err := os.WriteFile(hookPath, []byte(managedHookContent(backendPath, repository)), 0o755); err != nil {
			return HookStatus{}, err
		}
	}
	return inspectHooks(current), nil
}

func writePushTrigger(repository string) error {
	if strings.TrimSpace(repository) == "" {
		return errors.New("repository is required")
	}
	return saveJSON(triggerPath(), PushTrigger{Repo: repository, Timestamp: time.Now().UnixMilli()})
}

func ensurePushTriggerFile() {
	if _, err := os.Stat(triggerPath()); errors.Is(err, os.ErrNotExist) {
		_ = saveJSON(triggerPath(), PushTrigger{Timestamp: 0})
	}
}

func configOutput(current Config) ConfigOutput {
	ensurePushTriggerFile()
	return ConfigOutput{Config: current, TriggerPath: triggerPath(), Hooks: inspectHooks(current)}
}

func completionNotificationArgs(item WorkflowRun) []string {
	urgency := "critical"
	title := "GitHub Actions Status: Failed"
	if item.State == "success" {
		urgency = "normal"
		title = "GitHub Actions Status: Passed"
	}

	arguments := []string{
		"notification", "send",
		"--app-name", "GitHub Actions Status",
		"--glyph", "\uf841",
		"--urgency", urgency,
	}
	if item.URL != "" {
		arguments = append(arguments, "--exec", "xdg-open "+shellQuote(item.URL))
	}
	return append(arguments, title, fmt.Sprintf("%s · %s", item.Repo, item.Workflow))
}

func sendCompletionNotifications(runs []WorkflowRun) {
	previous := map[string]SeenRun{}
	_ = loadJSON(seenPath(), &previous)
	current := map[string]SeenRun{}
	for _, item := range runs {
		if item.ID == 0 {
			continue
		}
		id := fmt.Sprintf("%d", item.ID)
		current[item.Repo] = SeenRun{ID: id, State: item.State}
		old := previous[item.Repo]
		if old.ID != id || old.State != "running" || item.State == "running" {
			continue
		}
		command := exec.Command("omarchy", completionNotificationArgs(item)...)
		command.Stdout = nil
		command.Stderr = nil
		_ = command.Start()
	}
	_ = saveJSON(seenPath(), current)
}

func status() StatusResult {
	current := loadConfig()
	if len(current.Selected) == 0 {
		return StatusResult{State: "idle", Runs: []WorkflowRun{}, Message: "Choose repositories to watch"}
	}

	runs := make([]WorkflowRun, len(current.Selected))
	workers := 4
	if len(current.Selected) < workers {
		workers = len(current.Selected)
	}
	jobs := make(chan int)
	var group sync.WaitGroup
	for worker := 0; worker < workers; worker++ {
		group.Add(1)
		go func() {
			defer group.Done()
			for index := range jobs {
				repository := current.Selected[index]
				runs[index] = latestRun(repository, current.LocalRepos[repository])
			}
		}()
	}
	for index := range current.Selected {
		jobs <- index
	}
	close(jobs)
	group.Wait()

	sort.SliceStable(runs, func(left, right int) bool {
		return runs[left].UpdatedAt > runs[right].UpdatedAt
	})
	sendCompletionNotifications(runs)
	return StatusResult{
		State: aggregateState(runs), Runs: runs,
		Message: fmt.Sprintf("Watching %d repositories", len(current.Selected)),
	}
}

func uniqueSorted(values []string) []string {
	seen := map[string]bool{}
	for _, value := range values {
		if value != "" {
			seen[value] = true
		}
	}
	result := make([]string, 0, len(seen))
	for value := range seen {
		result = append(result, value)
	}
	sort.Strings(result)
	return result
}

func printJSON(value any) error {
	encoder := json.NewEncoder(os.Stdout)
	encoder.SetEscapeHTML(false)
	return encoder.Encode(value)
}

func positiveSetting(arguments []string, index, fallback int) int {
	if len(arguments) <= index {
		return fallback
	}
	value, err := strconv.Atoi(arguments[index])
	if err != nil || value <= 0 {
		return fallback
	}
	return value
}

func execute(arguments []string) error {
	command := "status"
	if len(arguments) > 0 {
		command = arguments[0]
	}
	current := loadConfig()
	switch command {
	case "config":
		return printJSON(configOutput(current))
	case "options":
		options, err := repositoryOptions()
		if err != nil {
			return err
		}
		return printJSON(options)
	case "set-root":
		cleanup := current
		cleanup.MonitoringMode = "interval"
		if _, err := syncHooks(cleanup); err != nil {
			return err
		}
		root := ""
		if len(arguments) > 1 && arguments[1] != "" {
			root = expandPath(arguments[1])
		}
		current.Roots = []string{}
		if root != "" {
			current.Roots = []string{root}
		}
		return saveJSON(configPath(), current)
	case "set-selections":
		var values []string
		if len(arguments) > 1 {
			if err := json.Unmarshal([]byte(arguments[1]), &values); err != nil {
				return err
			}
		}
		current.Selected = uniqueSorted(values)
		if err := saveJSON(configPath(), current); err != nil {
			return err
		}
		_, err := syncHooks(current)
		return err
	case "set-monitoring":
		if len(arguments) > 1 {
			current.MonitoringMode = arguments[1]
		}
		current.PollingInterval = positiveSetting(arguments, 2, current.PollingInterval)
		current.ActivePollingInterval = positiveSetting(arguments, 3, current.ActivePollingInterval)
		current.PushDetectionTimeout = positiveSetting(arguments, 4, current.PushDetectionTimeout)
		normalizeConfig(&current)
		if err := saveJSON(configPath(), current); err != nil {
			return err
		}
		_, err := syncHooks(current)
		if err != nil {
			return err
		}
		return printJSON(configOutput(current))
	case "sync-hooks":
		hooks, err := syncHooks(current)
		if err != nil {
			return err
		}
		return printJSON(hooks)
	case "uninstall":
		cleanup := current
		cleanup.MonitoringMode = "interval"
		hooks, err := syncHooks(cleanup)
		if err != nil {
			return err
		}
		return printJSON(hooks)
	case "trigger":
		if len(arguments) < 2 {
			return errors.New("repository is required")
		}
		return writePushTrigger(arguments[1])
	case "status":
		return printJSON(status())
	default:
		return fmt.Errorf("unknown command: %s", command)
	}
}

func main() {
	if err := execute(os.Args[1:]); err != nil {
		_ = printJSON(map[string]string{"error": err.Error()})
		os.Exit(1)
	}
}
