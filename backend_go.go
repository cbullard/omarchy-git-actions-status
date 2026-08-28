package main

import (
	"bufio"
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"io/fs"
	"net/http"
	"net/url"
	"os"
	"os/exec"
	"path"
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
	Paused                []string          `json:"paused"`
	LocalRepos            map[string]string `json:"localRepos"`
	Sources               []Source          `json:"sources"`
	MonitoringMode        string            `json:"monitoringMode"`
	PollingInterval       int               `json:"pollingInterval"`
	ActivePollingInterval int               `json:"activePollingInterval"`
	PushDetectionTimeout  int               `json:"pushDetectionTimeout"`
}

type Source struct {
	ID       string `json:"id"`
	Type     string `json:"type"`
	Name     string `json:"name"`
	BaseURL  string `json:"baseUrl,omitempty"`
	AuthMode string `json:"authMode,omitempty"`
	APIURL   string `json:"apiUrl,omitempty"`
}

type SourceStatus struct {
	Source
	State string `json:"state"`
	User  string `json:"user,omitempty"`
	Error string `json:"error,omitempty"`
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
	Name      string `json:"full_name"`
	Private   bool   `json:"private"`
	Archived  bool   `json:"archived"`
	PushedAt  string `json:"pushed_at"`
	UpdatedAt string `json:"updated_at"`
}

type repoRecord struct {
	ID         string
	Name       string
	SourceID   string
	SourceName string
	Private    bool
	PushedAt   string
}

type WorkflowRun struct {
	RepoID     string `json:"repoId"`
	Repo       string `json:"repo"`
	SourceID   string `json:"sourceId"`
	SourceName string `json:"sourceName"`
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

type hostedActionsWorkflowRun struct {
	ID           int64  `json:"id"`
	Title        string `json:"title"`
	DisplayTitle string `json:"display_title"`
	WorkflowID   string `json:"workflow_id"`
	Name         string `json:"name"`
	Path         string `json:"path"`
	PrettyRef    string `json:"prettyref"`
	HeadBranch   string `json:"head_branch"`
	Status       string `json:"status"`
	Conclusion   string `json:"conclusion"`
	Started      string `json:"started"`
	StartedAt    string `json:"started_at"`
	Stopped      string `json:"stopped"`
	CompletedAt  string `json:"completed_at"`
	Created      string `json:"created"`
	CreatedAt    string `json:"created_at"`
	Updated      string `json:"updated"`
	UpdatedAt    string `json:"updated_at"`
	HTMLURL      string `json:"html_url"`
	URL          string `json:"url"`
}

type hostedActionsRunsResponse struct {
	Runs []hostedActionsWorkflowRun `json:"workflow_runs"`
}

type hostedGitUser struct {
	Login    string `json:"login"`
	Username string `json:"username"`
}

type gitlabUser struct {
	Username string `json:"username"`
}

type gitlabProject struct {
	PathWithNamespace string `json:"path_with_namespace"`
	Visibility        string `json:"visibility"`
	Archived          bool   `json:"archived"`
	LastActivityAt    string `json:"last_activity_at"`
	UpdatedAt         string `json:"updated_at"`
}

type gitlabPipeline struct {
	ID        int64  `json:"id"`
	Status    string `json:"status"`
	Ref       string `json:"ref"`
	Name      string `json:"name"`
	WebURL    string `json:"web_url"`
	CreatedAt string `json:"created_at"`
	UpdatedAt string `json:"updated_at"`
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

type githubAPIWorkflowRun struct {
	ID           int64  `json:"id"`
	Status       string `json:"status"`
	Conclusion   string `json:"conclusion"`
	Name         string `json:"name"`
	HeadBranch   string `json:"head_branch"`
	HTMLURL      string `json:"html_url"`
	DisplayTitle string `json:"display_title"`
	UpdatedAt    string `json:"updated_at"`
}

type githubAPIRunsResponse struct {
	WorkflowRuns []githubAPIWorkflowRun `json:"workflow_runs"`
}

type githubAPIUser struct {
	Login string `json:"login"`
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

type UpdateCheckCache struct {
	Schema           int      `json:"schema"`
	CheckedAt        int64    `json:"checkedAt"`
	CheckState       string   `json:"checkState,omitempty"`
	ReleaseTag       string   `json:"releaseTag,omitempty"`
	ReleaseName      string   `json:"releaseName,omitempty"`
	ReleaseURL       string   `json:"releaseUrl,omitempty"`
	ReleaseNotes     []string `json:"releaseNotes,omitempty"`
	PublishedAt      string   `json:"publishedAt,omitempty"`
	AvailableVersion string   `json:"availableVersion,omitempty"`
}

type PluginUpdateStatus struct {
	State            string   `json:"state"`
	InstalledVersion string   `json:"installedVersion,omitempty"`
	AvailableVersion string   `json:"availableVersion,omitempty"`
	LocalCommit      string   `json:"localCommit,omitempty"`
	ReleaseTag       string   `json:"releaseTag,omitempty"`
	ReleaseName      string   `json:"releaseName,omitempty"`
	ReleaseURL       string   `json:"releaseUrl,omitempty"`
	ReleaseNotes     []string `json:"releaseNotes,omitempty"`
	PublishedAt      string   `json:"publishedAt,omitempty"`
	CheckedAt        int64    `json:"checkedAt,omitempty"`
	Cached           bool     `json:"cached,omitempty"`
}

type pluginManifest struct {
	Version string `json:"version"`
}

type githubPluginRelease struct {
	TagName     string `json:"tag_name"`
	Name        string `json:"name"`
	Body        string `json:"body"`
	HTMLURL     string `json:"html_url"`
	PublishedAt string `json:"published_at"`
	Draft       bool   `json:"draft"`
	Prerelease  bool   `json:"prerelease"`
}

const updateCheckInterval = 24 * time.Hour
const updateCacheSchema = 3

const remoteManifestURL = "https://raw.githubusercontent.com/cbullard/omarchy-git-actions-status/%s/manifest.json"
const latestPluginReleaseURL = "https://api.github.com/repos/cbullard/omarchy-git-actions-status/releases/latest"

var pluginVersionPattern = regexp.MustCompile(`^v?([0-9]+)\.([0-9]+)\.([0-9]+)$`)
var gitCommitPattern = regexp.MustCompile(`^[0-9a-fA-F]{40}$`)
var markdownLinkPattern = regexp.MustCompile(`\[([^]]+)\]\([^)]+\)`)
var numberedReleaseItemPattern = regexp.MustCompile(`^[0-9]+[.)]\s+(.+)$`)
var errNoPublishedPluginRelease = errors.New("no published plugin release")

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

func updateCheckPath() string {
	return filepath.Join(xdgPath("XDG_STATE_HOME", filepath.Join(".local", "state")), "omarchy", "github-actions", "update-check.json")
}

func defaultConfig() Config {
	return Config{
		Roots: []string{}, Selected: []string{}, Paused: []string{}, LocalRepos: map[string]string{},
		Sources:        []Source{{ID: "github", Type: "github", Name: "GitHub", AuthMode: "cli"}},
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
	if value.Paused == nil {
		value.Paused = []string{}
	}
	if value.LocalRepos == nil {
		value.LocalRepos = map[string]string{}
	}
	if value.Sources == nil {
		value.Sources = []Source{}
	}
	hasGitHub := false
	for index := range value.Sources {
		if value.Sources[index].ID == "github" {
			value.Sources[index].Type = "github"
			value.Sources[index].Name = "GitHub"
			value.Sources[index].AuthMode = "cli"
			value.Sources[index].BaseURL = ""
			value.Sources[index].APIURL = ""
			hasGitHub = true
		} else if value.Sources[index].Type == "github" {
			if value.Sources[index].AuthMode == "" {
				value.Sources[index].AuthMode = "token"
			}
			if value.Sources[index].AuthMode == "token" {
				if value.Sources[index].BaseURL == "" {
					value.Sources[index].BaseURL = "https://github.com"
				}
				if value.Sources[index].APIURL == "" {
					value.Sources[index].APIURL = "https://api.github.com"
				}
			}
		}
	}
	if !hasGitHub {
		value.Sources = append([]Source{{ID: "github", Type: "github", Name: "GitHub", AuthMode: "cli"}}, value.Sources...)
	}
	for index, repository := range value.Selected {
		if !strings.Contains(repository, ":") {
			value.Selected[index] = "github:" + repository
		}
	}
	for index, repository := range value.Paused {
		if !strings.Contains(repository, ":") {
			value.Paused[index] = "github:" + repository
		}
	}
	value.Paused = selectedSubset(value.Paused, value.Selected)
	migratedLocal := map[string]string{}
	for repository, path := range value.LocalRepos {
		if !strings.Contains(repository, ":") {
			repository = "github:" + repository
		}
		migratedLocal[repository] = path
	}
	value.LocalRepos = migratedLocal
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
	if err := os.Chmod(path, 0o600); err != nil {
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
	if err := os.WriteFile(temporary, data, 0o600); err != nil {
		return err
	}
	if err := os.Chmod(temporary, 0o600); err != nil {
		return err
	}
	if err := os.Rename(temporary, path); err != nil {
		return err
	}
	return os.Chmod(path, 0o600)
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

func updateCheckDue(checkedAt int64, now time.Time) bool {
	return checkedAt <= 0 || now.Unix()-checkedAt >= int64(updateCheckInterval/time.Second)
}

func shouldUseUpdateCache(cache UpdateCheckCache, now time.Time, force bool) bool {
	return !force && cache.Schema == updateCacheSchema && !updateCheckDue(cache.CheckedAt, now)
}

func readPluginVersion(manifestPath string) string {
	data, err := os.ReadFile(manifestPath)
	if err != nil || len(data) > 64<<10 {
		return ""
	}
	var manifest pluginManifest
	if json.Unmarshal(data, &manifest) != nil {
		return ""
	}
	version := strings.TrimSpace(manifest.Version)
	if len(version) > 64 {
		return ""
	}
	return version
}

func normalizePluginVersion(value string) (string, bool) {
	match := pluginVersionPattern.FindStringSubmatch(strings.TrimSpace(value))
	if len(match) != 4 {
		return "", false
	}
	parts := make([]string, 3)
	for index := 1; index < len(match); index++ {
		number, err := strconv.ParseUint(match[index], 10, 32)
		if err != nil {
			return "", false
		}
		parts[index-1] = strconv.FormatUint(number, 10)
	}
	return strings.Join(parts, "."), true
}

func comparePluginVersions(left, right string) (int, bool) {
	leftVersion, leftOK := normalizePluginVersion(left)
	rightVersion, rightOK := normalizePluginVersion(right)
	if !leftOK || !rightOK {
		return 0, false
	}
	leftParts := strings.Split(leftVersion, ".")
	rightParts := strings.Split(rightVersion, ".")
	for index := range leftParts {
		leftNumber, _ := strconv.Atoi(leftParts[index])
		rightNumber, _ := strconv.Atoi(rightParts[index])
		if leftNumber < rightNumber {
			return -1, true
		}
		if leftNumber > rightNumber {
			return 1, true
		}
	}
	return 0, true
}

func cleanReleaseHighlight(value string) string {
	value = markdownLinkPattern.ReplaceAllString(value, "$1")
	value = strings.NewReplacer("**", "", "__", "", "`", "").Replace(value)
	value = strings.Join(strings.Fields(value), " ")
	runes := []rune(value)
	if len(runes) > 220 {
		value = strings.TrimSpace(string(runes[:219])) + "…"
	}
	return value
}

func releaseHighlights(body string) []string {
	highlights := []string{}
	for _, line := range strings.Split(strings.ReplaceAll(body, "\r\n", "\n"), "\n") {
		line = strings.TrimSpace(line)
		if len(line) < 3 {
			continue
		}
		var value string
		if strings.HasPrefix(line, "- ") || strings.HasPrefix(line, "* ") || strings.HasPrefix(line, "+ ") {
			value = line[2:]
		} else if match := numberedReleaseItemPattern.FindStringSubmatch(line); len(match) == 2 {
			value = match[1]
		} else {
			continue
		}
		value = cleanReleaseHighlight(value)
		if value == "" {
			continue
		}
		highlights = append(highlights, value)
		if len(highlights) == 4 {
			break
		}
	}
	return highlights
}

func fetchLatestPluginRelease(endpoint string) (githubPluginRelease, error) {
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	request, err := http.NewRequestWithContext(ctx, http.MethodGet, endpoint, nil)
	if err != nil {
		return githubPluginRelease{}, err
	}
	request.Header.Set("Accept", "application/vnd.github+json")
	request.Header.Set("User-Agent", "GAS-Omarchy-plugin")
	response, err := http.DefaultClient.Do(request)
	if err != nil {
		return githubPluginRelease{}, err
	}
	defer response.Body.Close()
	if response.StatusCode == http.StatusNotFound {
		return githubPluginRelease{}, errNoPublishedPluginRelease
	}
	if response.StatusCode != http.StatusOK {
		return githubPluginRelease{}, fmt.Errorf("GitHub releases returned HTTP %d", response.StatusCode)
	}
	data, err := io.ReadAll(io.LimitReader(response.Body, 512<<10))
	if err != nil {
		return githubPluginRelease{}, err
	}
	var release githubPluginRelease
	if err := json.Unmarshal(data, &release); err != nil {
		return githubPluginRelease{}, err
	}
	if release.Draft || release.Prerelease {
		return githubPluginRelease{}, errors.New("latest plugin release is not stable")
	}
	if _, valid := normalizePluginVersion(release.TagName); !valid {
		return githubPluginRelease{}, errors.New("latest plugin release has an invalid version tag")
	}
	if release.HTMLURL == "" {
		return githubPluginRelease{}, errors.New("latest plugin release has no web URL")
	}
	return release, nil
}

func fetchRemoteVersion(reference string) string {
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	request, err := http.NewRequestWithContext(ctx, http.MethodGet, fmt.Sprintf(remoteManifestURL, reference), nil)
	if err != nil {
		return ""
	}
	response, err := http.DefaultClient.Do(request)
	if err != nil {
		return ""
	}
	defer response.Body.Close()
	if response.StatusCode != http.StatusOK {
		return ""
	}
	data, err := io.ReadAll(io.LimitReader(response.Body, 64<<10))
	if err != nil {
		return ""
	}
	var manifest pluginManifest
	if json.Unmarshal(data, &manifest) != nil {
		return ""
	}
	version := strings.TrimSpace(manifest.Version)
	if len(version) > 64 {
		return ""
	}
	return version
}

func updateStatusFromCache(localCommit, installedVersion string, cache UpdateCheckCache, cached bool) PluginUpdateStatus {
	state := cache.CheckState
	if state == "" {
		state = "unavailable"
	}
	if comparison, valid := comparePluginVersions(cache.AvailableVersion, installedVersion); valid {
		state = "current"
		if comparison > 0 {
			state = "available"
		}
	}
	return PluginUpdateStatus{
		State: state, InstalledVersion: installedVersion, AvailableVersion: cache.AvailableVersion,
		LocalCommit: localCommit, ReleaseTag: cache.ReleaseTag, ReleaseName: cache.ReleaseName,
		ReleaseURL: cache.ReleaseURL, ReleaseNotes: cache.ReleaseNotes, PublishedAt: cache.PublishedAt,
		CheckedAt: cache.CheckedAt, Cached: cached,
	}
}

func pluginUpdateStatus(now time.Time, force bool) PluginUpdateStatus {
	launcherPath, err := backendLauncherPath()
	if err != nil {
		return PluginUpdateStatus{State: "unavailable"}
	}
	pluginDirectory := filepath.Dir(launcherPath)
	installedVersion := readPluginVersion(filepath.Join(pluginDirectory, "manifest.json"))
	stdout, _, err := runCommand(5*time.Second, "git", "-C", pluginDirectory, "rev-parse", "HEAD")
	if err != nil {
		return PluginUpdateStatus{State: "unavailable", InstalledVersion: installedVersion}
	}
	localCommit := strings.ToLower(strings.TrimSpace(stdout))
	if !gitCommitPattern.MatchString(localCommit) {
		return PluginUpdateStatus{State: "unavailable", InstalledVersion: installedVersion}
	}
	dirty, _, err := runCommand(5*time.Second, "git", "-C", pluginDirectory, "status", "--porcelain", "--untracked-files=no")
	if err != nil || strings.TrimSpace(dirty) != "" {
		return PluginUpdateStatus{State: "development", InstalledVersion: installedVersion, LocalCommit: localCommit}
	}

	var cache UpdateCheckCache
	_ = loadJSON(updateCheckPath(), &cache)
	if shouldUseUpdateCache(cache, now, force) {
		return updateStatusFromCache(localCommit, installedVersion, cache, true)
	}

	cache = UpdateCheckCache{
		Schema: updateCacheSchema, CheckedAt: now.Unix(), CheckState: "unavailable",
	}
	release, err := fetchLatestPluginRelease(latestPluginReleaseURL)
	if errors.Is(err, errNoPublishedPluginRelease) {
		cache.CheckState = "no-releases"
	} else if err == nil {
		releaseVersion, _ := normalizePluginVersion(release.TagName)
		manifestVersion, manifestValid := normalizePluginVersion(fetchRemoteVersion(release.TagName))
		if manifestValid && manifestVersion == releaseVersion {
			cache.ReleaseTag = release.TagName
			cache.ReleaseName = strings.TrimSpace(release.Name)
			cache.ReleaseURL = release.HTMLURL
			cache.ReleaseNotes = releaseHighlights(release.Body)
			cache.PublishedAt = release.PublishedAt
			cache.AvailableVersion = manifestVersion
		}
	}
	_ = saveJSON(updateCheckPath(), cache)
	return updateStatusFromCache(localCommit, installedVersion, cache, false)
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

func repositoryID(sourceID, repository string) string {
	return sourceID + ":" + strings.TrimSpace(repository)
}

func splitRepositoryID(value string) (string, string) {
	parts := strings.SplitN(value, ":", 2)
	if len(parts) != 2 {
		return "github", strings.TrimSpace(value)
	}
	return parts[0], parts[1]
}

func sourceByID(current Config, sourceID string) (Source, bool) {
	for _, source := range current.Sources {
		if source.ID == sourceID {
			return source, true
		}
	}
	return Source{}, false
}

func remoteLocation(remote string) (string, string) {
	value := strings.TrimSpace(remote)
	if strings.Contains(value, "://") {
		parsed, err := url.Parse(value)
		if err != nil || parsed.Hostname() == "" {
			return "", ""
		}
		return strings.ToLower(parsed.Hostname()), strings.TrimSuffix(strings.Trim(parsed.Path, "/"), ".git")
	}
	if match := regexp.MustCompile(`^[^@]+@([^:]+):(.+)$`).FindStringSubmatch(value); len(match) == 3 {
		return strings.ToLower(match[1]), strings.TrimSuffix(strings.Trim(match[2], "/"), ".git")
	}
	return "", ""
}

func hostedGitName(source Source, remote string) string {
	base, err := url.Parse(source.BaseURL)
	if err != nil || base.Hostname() == "" {
		return ""
	}
	host, repositoryPath := remoteLocation(remote)
	if host == "" || !strings.EqualFold(host, base.Hostname()) {
		return ""
	}
	basePath := strings.Trim(base.Path, "/")
	if basePath != "" {
		if repositoryPath == basePath || !strings.HasPrefix(repositoryPath, basePath+"/") {
			return ""
		}
		repositoryPath = strings.TrimPrefix(repositoryPath, basePath+"/")
	}
	if len(strings.Split(repositoryPath, "/")) < 2 {
		return ""
	}
	return repositoryPath
}

func repositoryIDsForRemote(current Config, remote string) []string {
	result := []string{}
	if name := githubName(remote); name != "" {
		for _, source := range current.Sources {
			if source.Type == "github" {
				result = append(result, repositoryID(source.ID, name))
			}
		}
	}
	for _, source := range current.Sources {
		if source.Type != "forgejo" && source.Type != "gitea" && source.Type != "gitlab" {
			continue
		}
		if name := hostedGitName(source, remote); name != "" {
			result = append(result, repositoryID(source.ID, name))
		}
	}
	return uniqueSorted(result)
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

func scanRoot(current Config, root string, maxDepth int) map[string]string {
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

		stdout, _, err := runCommand(4*time.Second, "git", "-C", path, "remote", "-v")
		if err == nil {
			for _, line := range strings.Split(stdout, "\n") {
				fields := strings.Fields(line)
				if len(fields) < 2 {
					continue
				}
				for _, repository := range repositoryIDsForRemote(current, fields[1]) {
					found[repository] = path
				}
			}
		}
		if path != base {
			return filepath.SkipDir
		}
		return nil
	})
	return found
}

func githubAccessibleRepositories() ([]RemoteRepo, error) {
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

func githubURL(source Source, path string) (string, error) {
	apiURL := strings.TrimSpace(source.APIURL)
	if apiURL == "" {
		apiURL = "https://api.github.com"
	}
	base, err := url.Parse(strings.TrimRight(apiURL, "/"))
	if err != nil || base.Scheme == "" || base.Host == "" {
		return "", errors.New("GitHub API URL must be an absolute HTTP or HTTPS URL")
	}
	if base.Scheme != "http" && base.Scheme != "https" {
		return "", errors.New("GitHub API URL must use HTTP or HTTPS")
	}
	relative, err := url.Parse(strings.TrimLeft(path, "/"))
	if err != nil {
		return "", err
	}
	base.Path = strings.TrimRight(base.Path, "/") + "/" + relative.Path
	base.RawQuery = relative.RawQuery
	base.Fragment = ""
	return base.String(), nil
}

func githubRequest(source Source, token, path string, target any) error {
	requestURL, err := githubURL(source, path)
	if err != nil {
		return err
	}
	ctx, cancel := context.WithTimeout(context.Background(), 25*time.Second)
	defer cancel()
	request, err := http.NewRequestWithContext(ctx, http.MethodGet, requestURL, nil)
	if err != nil {
		return err
	}
	request.Header.Set("Accept", "application/vnd.github+json")
	request.Header.Set("Authorization", "Bearer "+token)
	request.Header.Set("X-GitHub-Api-Version", "2022-11-28")
	response, err := http.DefaultClient.Do(request)
	if err != nil {
		return err
	}
	defer response.Body.Close()
	if response.StatusCode < 200 || response.StatusCode >= 300 {
		body, _ := io.ReadAll(io.LimitReader(response.Body, 4096))
		message := strings.TrimSpace(string(body))
		if message == "" {
			message = response.Status
		}
		return fmt.Errorf("GitHub request failed: %s", message)
	}
	return json.NewDecoder(io.LimitReader(response.Body, 8<<20)).Decode(target)
}

func githubTokenAccessibleRepositoriesWithToken(source Source, token string) ([]RemoteRepo, error) {
	repositories := []RemoteRepo{}
	for page := 1; page <= 20; page++ {
		var items []RemoteRepo
		path := fmt.Sprintf("user/repos?affiliation=owner%%2Ccollaborator%%2Corganization_member&sort=pushed&direction=desc&per_page=100&page=%d", page)
		if err := githubRequest(source, token, path, &items); err != nil {
			return nil, err
		}
		for _, repository := range items {
			if !repository.Archived && repository.Name != "" {
				repositories = append(repositories, repository)
			}
		}
		if len(items) < 100 {
			break
		}
	}
	return repositories, nil
}

func githubTokenAccessibleRepositories(source Source) ([]RemoteRepo, error) {
	token, err := lookupSourceToken(source.ID)
	if err != nil {
		return nil, err
	}
	return githubTokenAccessibleRepositoriesWithToken(source, token)
}

func sourceTokenEnvironmentName(sourceID string) string {
	var builder strings.Builder
	builder.WriteString("OMARCHY_ACTIONS_TOKEN_")
	for _, character := range strings.ToUpper(sourceID) {
		if character >= 'A' && character <= 'Z' || character >= '0' && character <= '9' {
			builder.WriteRune(character)
		} else {
			builder.WriteByte('_')
		}
	}
	return builder.String()
}

func lookupSourceToken(sourceID string) (string, error) {
	if token := strings.TrimSpace(os.Getenv(sourceTokenEnvironmentName(sourceID))); token != "" {
		return token, nil
	}
	stdout, stderr, err := runCommand(5*time.Second, "secret-tool", "lookup",
		"application", "io.github.cbullard.github-actions", "source", sourceID)
	if err != nil || strings.TrimSpace(stdout) == "" {
		message := strings.TrimSpace(stderr)
		if message == "" {
			message = "No access token is stored for this source"
		}
		return "", errors.New(message)
	}
	return strings.TrimSpace(stdout), nil
}

func storeSourceToken(sourceID, sourceName, token string) error {
	command := exec.Command("secret-tool", "store",
		"--label", "Git Actions Status · "+sourceName,
		"application", "io.github.cbullard.github-actions", "source", sourceID)
	command.Stdin = strings.NewReader(strings.TrimSpace(token) + "\n")
	var stderr bytes.Buffer
	command.Stderr = &stderr
	if err := command.Run(); err != nil {
		message := strings.TrimSpace(stderr.String())
		if message == "" {
			message = err.Error()
		}
		return errors.New(message)
	}
	return nil
}

func clearSourceToken(sourceID string) {
	_, _, _ = runCommand(5*time.Second, "secret-tool", "clear",
		"application", "io.github.cbullard.github-actions", "source", sourceID)
}

func sourceTypeLabel(sourceType string) string {
	switch sourceType {
	case "gitea":
		return "Gitea"
	case "gitlab":
		return "GitLab"
	default:
		return "Forgejo"
	}
}

func hostedActionsURL(source Source, path string) (string, error) {
	provider := sourceTypeLabel(source.Type)
	base, err := url.Parse(strings.TrimRight(source.BaseURL, "/"))
	if err != nil || base.Scheme == "" || base.Host == "" {
		return "", fmt.Errorf("%s instance URL must be an absolute HTTP or HTTPS URL", provider)
	}
	if base.Scheme != "http" && base.Scheme != "https" {
		return "", fmt.Errorf("%s instance URL must use HTTP or HTTPS", provider)
	}
	relative, err := url.Parse(strings.TrimLeft(path, "/"))
	if err != nil {
		return "", err
	}
	base.Path = strings.TrimRight(base.Path, "/") + "/api/v1/" + relative.Path
	base.RawQuery = relative.RawQuery
	base.Fragment = ""
	return base.String(), nil
}

func hostedActionsRequest(source Source, token, path string, target any) error {
	requestURL, err := hostedActionsURL(source, path)
	if err != nil {
		return err
	}
	ctx, cancel := context.WithTimeout(context.Background(), 25*time.Second)
	defer cancel()
	request, err := http.NewRequestWithContext(ctx, http.MethodGet, requestURL, nil)
	if err != nil {
		return err
	}
	request.Header.Set("Accept", "application/json")
	request.Header.Set("Authorization", "token "+token)
	response, err := http.DefaultClient.Do(request)
	if err != nil {
		return err
	}
	defer response.Body.Close()
	if response.StatusCode < 200 || response.StatusCode >= 300 {
		body, _ := io.ReadAll(io.LimitReader(response.Body, 4096))
		message := strings.TrimSpace(string(body))
		if message == "" {
			message = response.Status
		}
		return fmt.Errorf("%s request failed: %s", sourceTypeLabel(source.Type), message)
	}
	return json.NewDecoder(io.LimitReader(response.Body, 8<<20)).Decode(target)
}

func hostedActionsAccessibleRepositories(source Source) ([]RemoteRepo, error) {
	token, err := lookupSourceToken(source.ID)
	if err != nil {
		return nil, err
	}
	repositories := []RemoteRepo{}
	for page := 1; page <= 20; page++ {
		var items []RemoteRepo
		path := fmt.Sprintf("user/repos?limit=50&page=%d", page)
		if err := hostedActionsRequest(source, token, path, &items); err != nil {
			return nil, err
		}
		for _, repository := range items {
			if !repository.Archived && repository.Name != "" {
				repositories = append(repositories, repository)
			}
		}
		if len(items) < 50 {
			break
		}
	}
	return repositories, nil
}

func gitlabURL(source Source, requestPath string) (string, error) {
	base, err := url.Parse(strings.TrimRight(source.BaseURL, "/"))
	if err != nil || base.Scheme == "" || base.Host == "" {
		return "", errors.New("GitLab instance URL must be an absolute HTTP or HTTPS URL")
	}
	if base.Scheme != "http" && base.Scheme != "https" {
		return "", errors.New("GitLab instance URL must use HTTP or HTTPS")
	}
	relative, err := url.Parse(strings.TrimLeft(requestPath, "/"))
	if err != nil {
		return "", err
	}
	escapedPath := strings.TrimRight(base.EscapedPath(), "/") + "/api/v4/" + strings.TrimLeft(relative.EscapedPath(), "/")
	decodedPath, err := url.PathUnescape(escapedPath)
	if err != nil {
		return "", err
	}
	base.Path = decodedPath
	base.RawPath = escapedPath
	base.RawQuery = relative.RawQuery
	base.Fragment = ""
	return base.String(), nil
}

func gitlabRequest(source Source, token, requestPath string, target any) error {
	requestURL, err := gitlabURL(source, requestPath)
	if err != nil {
		return err
	}
	ctx, cancel := context.WithTimeout(context.Background(), 25*time.Second)
	defer cancel()
	request, err := http.NewRequestWithContext(ctx, http.MethodGet, requestURL, nil)
	if err != nil {
		return err
	}
	request.Header.Set("Accept", "application/json")
	request.Header.Set("PRIVATE-TOKEN", token)
	response, err := http.DefaultClient.Do(request)
	if err != nil {
		return err
	}
	defer response.Body.Close()
	if response.StatusCode < 200 || response.StatusCode >= 300 {
		body, _ := io.ReadAll(io.LimitReader(response.Body, 4096))
		message := strings.TrimSpace(string(body))
		if message == "" {
			message = response.Status
		}
		return fmt.Errorf("GitLab request failed: %s", message)
	}
	return json.NewDecoder(io.LimitReader(response.Body, 8<<20)).Decode(target)
}

func gitlabAccessibleRepositories(source Source) ([]RemoteRepo, error) {
	token, err := lookupSourceToken(source.ID)
	if err != nil {
		return nil, err
	}
	repositories := []RemoteRepo{}
	for page := 1; page <= 20; page++ {
		query := url.Values{
			"archived":   []string{"false"},
			"membership": []string{"true"},
			"order_by":   []string{"last_activity_at"},
			"page":       []string{strconv.Itoa(page)},
			"per_page":   []string{"100"},
			"simple":     []string{"true"},
			"sort":       []string{"desc"},
		}
		var items []gitlabProject
		if err := gitlabRequest(source, token, "projects?"+query.Encode(), &items); err != nil {
			return nil, err
		}
		for _, project := range items {
			if project.Archived || project.PathWithNamespace == "" {
				continue
			}
			pushedAt := project.LastActivityAt
			if pushedAt == "" {
				pushedAt = project.UpdatedAt
			}
			repositories = append(repositories, RemoteRepo{
				Name: project.PathWithNamespace, Private: project.Visibility != "public",
				PushedAt: pushedAt, UpdatedAt: project.UpdatedAt,
			})
		}
		if len(items) < 100 {
			break
		}
	}
	return repositories, nil
}

func repositoriesForSource(source Source) ([]RemoteRepo, error) {
	switch source.Type {
	case "github":
		if source.AuthMode == "token" {
			return githubTokenAccessibleRepositories(source)
		}
		return githubAccessibleRepositories()
	case "forgejo", "gitea":
		return hostedActionsAccessibleRepositories(source)
	case "gitlab":
		return gitlabAccessibleRepositories(source)
	default:
		return nil, fmt.Errorf("unsupported source type: %s", source.Type)
	}
}

func githubCLIConnectionError(stderr string, err error) string {
	detail := strings.TrimSpace(stderr)
	if errors.Is(err, exec.ErrNotFound) {
		return "GitHub CLI is not installed. Install gh, then run gh auth login."
	}
	lower := strings.ToLower(detail)
	if detail == "" || strings.Contains(lower, "gh auth login") ||
		strings.Contains(lower, "not authenticated") || strings.Contains(lower, "not logged") ||
		strings.Contains(lower, "no hosts configured") || strings.Contains(lower, "bad credentials") ||
		strings.Contains(lower, "http 401") {
		return "GitHub CLI is not authenticated. Run gh auth login in a terminal."
	}
	return detail
}

func testSource(source Source, token string) SourceStatus {
	result := SourceStatus{Source: source, State: "error"}
	if source.Type == "github" {
		if source.AuthMode == "token" {
			if token == "" {
				var err error
				token, err = lookupSourceToken(source.ID)
				if err != nil {
					result.Error = err.Error()
					return result
				}
			}
			var user githubAPIUser
			if err := githubRequest(source, token, "user", &user); err != nil {
				result.Error = err.Error()
				return result
			}
			result.State = "connected"
			result.User = user.Login
			return result
		}
		stdout, stderr, err := runCommand(15*time.Second, "gh", "api", "user", "--jq", ".login")
		if err != nil {
			result.Error = githubCLIConnectionError(stderr, err)
			return result
		}
		result.State = "connected"
		result.User = strings.TrimSpace(stdout)
		return result
	}
	if source.Type == "gitlab" {
		if token == "" {
			var err error
			token, err = lookupSourceToken(source.ID)
			if err != nil {
				result.Error = err.Error()
				return result
			}
		}
		var user gitlabUser
		if err := gitlabRequest(source, token, "user", &user); err != nil {
			result.Error = err.Error()
			return result
		}
		result.State = "connected"
		result.User = user.Username
		return result
	}
	if source.Type != "forgejo" && source.Type != "gitea" {
		result.Error = "Unsupported source type"
		return result
	}
	if token == "" {
		var err error
		token, err = lookupSourceToken(source.ID)
		if err != nil {
			result.Error = err.Error()
			return result
		}
	}
	var user hostedGitUser
	if err := hostedActionsRequest(source, token, "user", &user); err != nil {
		result.Error = err.Error()
		return result
	}
	result.State = "connected"
	result.User = user.Login
	if result.User == "" {
		result.User = user.Username
	}
	return result
}

func sourceStatuses(current Config) []SourceStatus {
	statuses := make([]SourceStatus, len(current.Sources))
	var group sync.WaitGroup
	for index, source := range current.Sources {
		group.Add(1)
		go func(index int, source Source) {
			defer group.Done()
			statuses[index] = testSource(source, "")
		}(index, source)
	}
	group.Wait()
	return statuses
}

func normalizeHostedSourceURL(sourceType, value string) (string, error) {
	provider := sourceTypeLabel(sourceType)
	parsed, err := url.Parse(strings.TrimSpace(value))
	if err != nil || parsed.Scheme == "" || parsed.Host == "" {
		return "", fmt.Errorf("%s instance URL must be an absolute HTTP or HTTPS URL", provider)
	}
	if parsed.Scheme != "http" && parsed.Scheme != "https" {
		return "", fmt.Errorf("%s instance URL must use HTTP or HTTPS", provider)
	}
	if parsed.User != nil || parsed.RawQuery != "" || parsed.Fragment != "" {
		return "", fmt.Errorf("%s instance URL cannot contain credentials, a query, or a fragment", provider)
	}
	parsed.Path = strings.TrimRight(parsed.Path, "/")
	return parsed.String(), nil
}

func sourceSlug(prefix, value string) string {
	value = strings.ToLower(strings.TrimSpace(value))
	value = strings.TrimSuffix(value, " "+prefix)
	var builder strings.Builder
	lastDash := false
	for _, character := range value {
		if (character >= 'a' && character <= 'z') || (character >= '0' && character <= '9') {
			builder.WriteRune(character)
			lastDash = false
		} else if !lastDash && builder.Len() > 0 {
			builder.WriteByte('-')
			lastDash = true
		}
	}
	result := strings.Trim(builder.String(), "-")
	if result == "" {
		result = "source"
	}
	return prefix + "-" + result
}

func saveHostedActionsSource(current *Config, sourceType, sourceID, name, baseURL, token string) (SourceStatus, error) {
	if sourceType != "forgejo" && sourceType != "gitea" && sourceType != "gitlab" {
		return SourceStatus{}, errors.New("Unsupported hosted CI source type")
	}
	provider := sourceTypeLabel(sourceType)
	name = strings.TrimSpace(name)
	if name == "" {
		return SourceStatus{}, errors.New("Source name is required")
	}
	normalizedURL, err := normalizeHostedSourceURL(sourceType, baseURL)
	if err != nil {
		return SourceStatus{}, err
	}
	index := -1
	if sourceID != "" {
		for candidate := range current.Sources {
			if current.Sources[candidate].ID == sourceID && current.Sources[candidate].Type == sourceType {
				index = candidate
				break
			}
		}
		if index < 0 {
			return SourceStatus{}, fmt.Errorf("%s source was not found", provider)
		}
	} else {
		baseID := sourceSlug(sourceType, name)
		sourceID = baseID
		for suffix := 2; ; suffix++ {
			if _, exists := sourceByID(*current, sourceID); !exists {
				break
			}
			sourceID = fmt.Sprintf("%s-%d", baseID, suffix)
		}
	}
	source := Source{ID: sourceID, Type: sourceType, Name: name, BaseURL: normalizedURL}
	if strings.TrimSpace(token) == "" {
		token, err = lookupSourceToken(sourceID)
		if err != nil {
			return SourceStatus{}, err
		}
	}
	status := testSource(source, token)
	if status.State != "connected" {
		return status, errors.New(status.Error)
	}
	if err := storeSourceToken(sourceID, name, token); err != nil {
		return SourceStatus{}, err
	}
	if index >= 0 {
		current.Sources[index] = source
	} else {
		current.Sources = append(current.Sources, source)
	}
	if err := saveJSON(configPath(), *current); err != nil {
		return SourceStatus{}, err
	}
	return status, nil
}

func saveGitHubTokenSource(current *Config, sourceID, name, token string) (SourceStatus, error) {
	name = strings.TrimSpace(name)
	if name == "" {
		return SourceStatus{}, errors.New("Source name is required")
	}
	index := -1
	if sourceID != "" {
		for candidate := range current.Sources {
			source := current.Sources[candidate]
			if source.ID == sourceID && source.Type == "github" && source.AuthMode == "token" {
				index = candidate
				break
			}
		}
		if index < 0 {
			return SourceStatus{}, errors.New("GitHub token source was not found")
		}
	} else {
		baseID := sourceSlug("github", name)
		sourceID = baseID
		for suffix := 2; ; suffix++ {
			if _, exists := sourceByID(*current, sourceID); !exists {
				break
			}
			sourceID = fmt.Sprintf("%s-%d", baseID, suffix)
		}
	}
	source := Source{
		ID: sourceID, Type: "github", Name: name, AuthMode: "token",
		BaseURL: "https://github.com", APIURL: "https://api.github.com",
	}
	var err error
	if strings.TrimSpace(token) == "" {
		token, err = lookupSourceToken(sourceID)
		if err != nil {
			return SourceStatus{}, err
		}
	}
	status := testSource(source, token)
	if status.State != "connected" {
		return status, errors.New(status.Error)
	}
	if err := storeSourceToken(sourceID, name, token); err != nil {
		return SourceStatus{}, err
	}
	if index >= 0 {
		current.Sources[index] = source
	} else {
		current.Sources = append(current.Sources, source)
	}
	if err := saveJSON(configPath(), *current); err != nil {
		return SourceStatus{}, err
	}
	return status, nil
}

func removeSource(current *Config, sourceID string) error {
	if sourceID == "github" {
		return errors.New("The built-in GitHub source cannot be removed")
	}
	sources := current.Sources[:0]
	found := false
	for _, source := range current.Sources {
		if source.ID == sourceID {
			found = true
			continue
		}
		sources = append(sources, source)
	}
	if !found {
		return errors.New("Source was not found")
	}
	current.Sources = sources
	selected := current.Selected[:0]
	prefix := sourceID + ":"
	for _, repository := range current.Selected {
		if !strings.HasPrefix(repository, prefix) {
			selected = append(selected, repository)
		}
	}
	current.Selected = selected
	paused := current.Paused[:0]
	for _, repository := range current.Paused {
		if !strings.HasPrefix(repository, prefix) {
			paused = append(paused, repository)
		}
	}
	current.Paused = paused
	for repository := range current.LocalRepos {
		if strings.HasPrefix(repository, prefix) {
			delete(current.LocalRepos, repository)
		}
	}
	if err := saveJSON(configPath(), *current); err != nil {
		return err
	}
	clearSourceToken(sourceID)
	return nil
}

func allowsLocalRepositoryFallback(current Config, repositoryID string) bool {
	sourceID, _ := splitRepositoryID(repositoryID)
	source, exists := sourceByID(current, sourceID)
	if !exists {
		return false
	}
	return source.Type != "github" || source.AuthMode != "token"
}

func repositoryOptions() ([]RepoOption, error) {
	current := loadConfig()
	local := map[string]string{}
	for _, root := range current.Roots {
		for name, path := range scanRoot(current, root, 6) {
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

	byName := map[string]repoRecord{}
	errorsBySource := []string{}
	for _, source := range current.Sources {
		remote, err := repositoriesForSource(source)
		if err != nil {
			errorsBySource = append(errorsBySource, source.Name+": "+err.Error())
			continue
		}
		for _, repository := range remote {
			id := repositoryID(source.ID, repository.Name)
			pushedAt := repository.PushedAt
			if pushedAt == "" {
				pushedAt = repository.UpdatedAt
			}
			byName[id] = repoRecord{
				ID: id, Name: repository.Name, SourceID: source.ID, SourceName: source.Name,
				Private: repository.Private, PushedAt: pushedAt,
			}
		}
	}
	for id := range local {
		if _, exists := byName[id]; !exists {
			if !allowsLocalRepositoryFallback(current, id) {
				continue
			}
			sourceID, repository := splitRepositoryID(id)
			source, _ := sourceByID(current, sourceID)
			byName[id] = repoRecord{ID: id, Name: repository, SourceID: sourceID, SourceName: source.Name}
		}
	}
	if len(byName) == 0 && len(errorsBySource) == len(current.Sources) {
		return nil, errors.New(strings.Join(errorsBySource, "; "))
	}

	records := make([]repoRecord, 0, len(byName))
	for _, record := range byName {
		records = append(records, record)
	}
	sort.Slice(records, func(left, right int) bool {
		_, leftLocal := local[records[left].ID]
		_, rightLocal := local[records[right].ID]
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
		description := repository.SourceName + " · public"
		if path, exists := local[repository.ID]; exists {
			description = repository.SourceName + " · On this computer · " + path
		} else if repository.Private {
			description = repository.SourceName + " · private"
		}
		options = append(options, RepoOption{Value: repository.ID, Label: repository.Name, Description: description})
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

func githubLatestRun(source Source, repoID, repository, localPath string) WorkflowRun {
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
		return WorkflowRun{RepoID: repoID, Repo: repository, SourceID: source.ID, SourceName: source.Name,
			State: "error", Error: strings.TrimSpace(stderr), Branch: branch}
	}
	var items []ghWorkflowRun
	if err := json.Unmarshal([]byte(stdout), &items); err != nil {
		return WorkflowRun{RepoID: repoID, Repo: repository, SourceID: source.ID, SourceName: source.Name,
			State: "error", Error: err.Error(), Branch: branch}
	}
	if len(items) == 0 {
		return WorkflowRun{RepoID: repoID, Repo: repository, SourceID: source.ID, SourceName: source.Name,
			State: "none", Branch: branch}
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
		RepoID: repoID, Repo: repository, SourceID: source.ID, SourceName: source.Name,
		ID: item.DatabaseID, State: state, Status: item.Status,
		Conclusion: item.Conclusion, Workflow: workflow, Branch: branch, Title: item.Title,
		URL: item.URL, UpdatedAt: item.UpdatedAt,
	}
}

func githubRunState(status, conclusion string) string {
	if status != "completed" {
		return "running"
	}
	if conclusion == "" {
		return "completed"
	}
	return conclusion
}

func githubTokenLatestRunWithToken(source Source, repoID, repository, localPath, token string) WorkflowRun {
	branch := currentBranch(localPath)
	parts := strings.SplitN(repository, "/", 2)
	if len(parts) != 2 {
		return WorkflowRun{RepoID: repoID, Repo: repository, SourceID: source.ID, SourceName: source.Name,
			State: "error", Error: "Repository must use owner/name format", Branch: branch}
	}
	query := url.Values{"per_page": []string{"1"}}
	if branch != "" {
		query.Set("branch", branch)
	}
	path := fmt.Sprintf("repos/%s/%s/actions/runs?%s",
		url.PathEscape(parts[0]), url.PathEscape(parts[1]), query.Encode())
	var response githubAPIRunsResponse
	if err := githubRequest(source, token, path, &response); err != nil {
		return WorkflowRun{RepoID: repoID, Repo: repository, SourceID: source.ID, SourceName: source.Name,
			State: "error", Error: err.Error(), Branch: branch}
	}
	if len(response.WorkflowRuns) == 0 {
		return WorkflowRun{RepoID: repoID, Repo: repository, SourceID: source.ID, SourceName: source.Name,
			State: "none", Branch: branch}
	}
	item := response.WorkflowRuns[0]
	if item.HeadBranch != "" {
		branch = item.HeadBranch
	}
	workflow := item.Name
	if workflow == "" {
		workflow = "Workflow"
	}
	return WorkflowRun{
		RepoID: repoID, Repo: repository, SourceID: source.ID, SourceName: source.Name,
		ID: item.ID, State: githubRunState(item.Status, item.Conclusion), Status: item.Status,
		Conclusion: item.Conclusion, Workflow: workflow, Branch: branch, Title: item.DisplayTitle,
		URL: item.HTMLURL, UpdatedAt: item.UpdatedAt,
	}
}

func githubTokenLatestRun(source Source, repoID, repository, localPath string) WorkflowRun {
	token, err := lookupSourceToken(source.ID)
	if err != nil {
		return WorkflowRun{RepoID: repoID, Repo: repository, SourceID: source.ID, SourceName: source.Name,
			State: "error", Error: err.Error(), Branch: currentBranch(localPath)}
	}
	return githubTokenLatestRunWithToken(source, repoID, repository, localPath, token)
}

func hostedActionsRunState(status, conclusion string) string {
	status = strings.ToLower(strings.TrimSpace(status))
	conclusion = strings.ToLower(strings.TrimSpace(conclusion))
	if status == "completed" && conclusion != "" {
		status = conclusion
	} else if status == "" && conclusion != "" {
		status = conclusion
	}
	switch status {
	case "waiting", "queued", "pending", "blocked", "running", "in_progress", "requested":
		return "running"
	case "success":
		return "success"
	case "canceled":
		return "cancelled"
	case "failure", "cancelled", "skipped", "timed_out", "action_required", "startup_failure", "completed":
		return status
	case "":
		return "none"
	default:
		return "error"
	}
}

func hostedActionsRunBranch(item hostedActionsWorkflowRun) string {
	if item.HeadBranch != "" {
		return item.HeadBranch
	}
	return item.PrettyRef
}

func hostedActionsRunUpdatedAt(item hostedActionsWorkflowRun) string {
	for _, value := range []string{
		item.UpdatedAt, item.Updated, item.CompletedAt, item.Stopped,
		item.StartedAt, item.Started, item.CreatedAt, item.Created,
	} {
		value = strings.TrimSpace(value)
		if value == "" {
			continue
		}
		if parsed, err := time.Parse(time.RFC3339, value); err == nil && parsed.Unix() <= 0 {
			continue
		}
		return value
	}
	return ""
}

func hostedActionsRunWorkflow(item hostedActionsWorkflowRun) string {
	workflow := item.Name
	if workflow == "" {
		workflow = item.WorkflowID
	}
	if workflow == "" {
		workflowPath := strings.SplitN(item.Path, "@", 2)[0]
		workflow = path.Base(workflowPath)
	}
	workflow = strings.TrimSuffix(strings.TrimSuffix(workflow, ".yaml"), ".yml")
	if workflow == "" || workflow == "." {
		return "Workflow"
	}
	return workflow
}

func hostedActionsLatestRun(source Source, repoID, repository, localPath string) WorkflowRun {
	branch := currentBranch(localPath)
	token, err := lookupSourceToken(source.ID)
	if err != nil {
		return WorkflowRun{RepoID: repoID, Repo: repository, SourceID: source.ID, SourceName: source.Name,
			State: "error", Error: err.Error(), Branch: branch}
	}
	parts := strings.SplitN(repository, "/", 2)
	if len(parts) != 2 {
		return WorkflowRun{RepoID: repoID, Repo: repository, SourceID: source.ID, SourceName: source.Name,
			State: "error", Error: "Repository must use owner/name format", Branch: branch}
	}
	path := fmt.Sprintf("repos/%s/%s/actions/runs?limit=20", url.PathEscape(parts[0]), url.PathEscape(parts[1]))
	var response hostedActionsRunsResponse
	if err := hostedActionsRequest(source, token, path, &response); err != nil {
		return WorkflowRun{RepoID: repoID, Repo: repository, SourceID: source.ID, SourceName: source.Name,
			State: "error", Error: err.Error(), Branch: branch}
	}
	if branch != "" {
		filtered := response.Runs[:0]
		for _, run := range response.Runs {
			if hostedActionsRunBranch(run) == branch {
				filtered = append(filtered, run)
			}
		}
		response.Runs = filtered
	}
	if len(response.Runs) == 0 {
		return WorkflowRun{RepoID: repoID, Repo: repository, SourceID: source.ID, SourceName: source.Name,
			State: "none", Branch: branch}
	}
	sort.SliceStable(response.Runs, func(left, right int) bool {
		if response.Runs[left].ID != response.Runs[right].ID {
			return response.Runs[left].ID > response.Runs[right].ID
		}
		leftUpdated := hostedActionsRunUpdatedAt(response.Runs[left])
		rightUpdated := hostedActionsRunUpdatedAt(response.Runs[right])
		return leftUpdated > rightUpdated
	})
	item := response.Runs[0]
	if runBranch := hostedActionsRunBranch(item); runBranch != "" {
		branch = runBranch
	}
	title := item.DisplayTitle
	if title == "" {
		title = item.Title
	}
	runURL := item.HTMLURL
	if runURL == "" {
		runURL = item.URL
	}
	state := hostedActionsRunState(item.Status, item.Conclusion)
	conclusion := item.Conclusion
	if conclusion == "" && state != "running" && state != "none" {
		conclusion = item.Status
	}
	return WorkflowRun{
		RepoID: repoID, Repo: repository, SourceID: source.ID, SourceName: source.Name,
		ID: item.ID, State: state, Status: item.Status, Conclusion: conclusion,
		Workflow: hostedActionsRunWorkflow(item), Branch: branch, Title: title,
		URL: runURL, UpdatedAt: hostedActionsRunUpdatedAt(item),
	}
}

func gitlabPipelineState(status string) string {
	status = strings.ToLower(strings.TrimSpace(status))
	switch status {
	case "created", "waiting_for_resource", "preparing", "waiting_for_callback", "pending", "running", "scheduled", "manual", "canceling":
		return "running"
	case "success":
		return "success"
	case "failed":
		return "failure"
	case "canceled":
		return "cancelled"
	case "skipped":
		return "skipped"
	case "":
		return "none"
	default:
		return "error"
	}
}

func gitlabLatestPipeline(source Source, repoID, repository, localPath string) WorkflowRun {
	branch := currentBranch(localPath)
	token, err := lookupSourceToken(source.ID)
	if err != nil {
		return WorkflowRun{RepoID: repoID, Repo: repository, SourceID: source.ID, SourceName: source.Name,
			State: "error", Error: err.Error(), Branch: branch}
	}
	if len(strings.Split(repository, "/")) < 2 {
		return WorkflowRun{RepoID: repoID, Repo: repository, SourceID: source.ID, SourceName: source.Name,
			State: "error", Error: "Project must use namespace/path format", Branch: branch}
	}
	query := url.Values{
		"order_by": []string{"id"},
		"per_page": []string{"1"},
		"sort":     []string{"desc"},
	}
	if branch != "" {
		query.Set("ref", branch)
	}
	requestPath := fmt.Sprintf("projects/%s/pipelines?%s", url.PathEscape(repository), query.Encode())
	var pipelines []gitlabPipeline
	if err := gitlabRequest(source, token, requestPath, &pipelines); err != nil {
		return WorkflowRun{RepoID: repoID, Repo: repository, SourceID: source.ID, SourceName: source.Name,
			State: "error", Error: err.Error(), Branch: branch}
	}
	if len(pipelines) == 0 {
		return WorkflowRun{RepoID: repoID, Repo: repository, SourceID: source.ID, SourceName: source.Name,
			State: "none", Branch: branch}
	}
	pipeline := pipelines[0]
	if pipeline.Ref != "" {
		branch = pipeline.Ref
	}
	workflow := pipeline.Name
	if workflow == "" {
		workflow = "Pipeline"
	}
	updatedAt := pipeline.UpdatedAt
	if updatedAt == "" {
		updatedAt = pipeline.CreatedAt
	}
	state := gitlabPipelineState(pipeline.Status)
	conclusion := ""
	if state != "running" && state != "none" {
		conclusion = pipeline.Status
	}
	return WorkflowRun{
		RepoID: repoID, Repo: repository, SourceID: source.ID, SourceName: source.Name,
		ID: pipeline.ID, State: state, Status: pipeline.Status, Conclusion: conclusion,
		Workflow: workflow, Branch: branch, Title: pipeline.Name,
		URL: pipeline.WebURL, UpdatedAt: updatedAt,
	}
}

func latestRun(current Config, repoID, localPath string) WorkflowRun {
	sourceID, repository := splitRepositoryID(repoID)
	source, exists := sourceByID(current, sourceID)
	if !exists {
		return WorkflowRun{RepoID: repoID, Repo: repository, SourceID: sourceID,
			State: "error", Error: "Source is not configured"}
	}
	switch source.Type {
	case "github":
		if source.AuthMode == "token" {
			return githubTokenLatestRun(source, repoID, repository, localPath)
		}
		return githubLatestRun(source, repoID, repository, localPath)
	case "forgejo", "gitea":
		return hostedActionsLatestRun(source, repoID, repository, localPath)
	case "gitlab":
		return gitlabLatestPipeline(source, repoID, repository, localPath)
	default:
		return WorkflowRun{RepoID: repoID, Repo: repository, SourceID: sourceID, SourceName: source.Name,
			State: "error", Error: "Unsupported source type"}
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

func pausedRepositorySet(current Config) map[string]bool {
	paused := map[string]bool{}
	for _, repository := range current.Paused {
		paused[repository] = true
	}
	return paused
}

func activeRepositoryIDs(current Config) []string {
	paused := pausedRepositorySet(current)
	active := make([]string, 0, len(current.Selected))
	for _, repository := range current.Selected {
		if !paused[repository] {
			active = append(active, repository)
		}
	}
	return active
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

func managedHookContent(backendPath, repositoryPath string) string {
	return "#!/bin/sh\n" + managedHookMarker + "\n" +
		shellQuote(backendPath) + " trigger-remote " + shellQuote(repositoryPath) + " \"$1\" \"$2\"\n"
}

func backendLauncherPath() (string, error) {
	backendPath := strings.TrimSpace(os.Getenv("GAS_BACKEND_LAUNCHER"))
	if backendPath == "" {
		var err error
		backendPath, err = os.Executable()
		if err != nil {
			return "", err
		}
	}
	return filepath.Abs(backendPath)
}

func inspectHooks(current Config) HookStatus {
	result := HookStatus{Installed: []string{}, Conflicts: []string{}}
	selected := map[string]bool{}
	for _, repository := range activeRepositoryIDs(current) {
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
	backendPath, err := backendLauncherPath()
	if err != nil {
		return HookStatus{}, err
	}
	selected := map[string]bool{}
	for _, repository := range activeRepositoryIDs(current) {
		selected[repository] = true
	}
	repositoriesByPath := map[string][]string{}
	for repository, repositoryPath := range current.LocalRepos {
		repositoriesByPath[repositoryPath] = append(repositoriesByPath[repositoryPath], repository)
	}
	for repositoryPath, repositories := range repositoriesByPath {
		hookPath := prePushHookPath(repositoryPath)
		if hookPath == "" {
			continue
		}
		data, readErr := os.ReadFile(hookPath)
		managed := readErr == nil && strings.Contains(string(data), managedHookMarker)
		wanted := false
		if pushMonitoringEnabled(current) {
			for _, repository := range repositories {
				wanted = wanted || selected[repository]
			}
		}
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
		if err := os.WriteFile(hookPath, []byte(managedHookContent(backendPath, repositoryPath)), 0o755); err != nil {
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

func triggerRemote(current Config, repositoryPath, remoteName, remoteURL string) error {
	if remoteURL == "" && remoteName != "" {
		stdout, _, err := runCommand(4*time.Second, "git", "-C", repositoryPath, "remote", "get-url", "--push", remoteName)
		if err == nil {
			remoteURL = strings.TrimSpace(stdout)
		}
	}
	selected := map[string]bool{}
	for _, repository := range activeRepositoryIDs(current) {
		selected[repository] = true
	}
	for _, repository := range repositoryIDsForRemote(current, remoteURL) {
		if selected[repository] {
			return writePushTrigger(repository)
		}
	}
	return fmt.Errorf("pushed remote is not a selected repository: %s", remoteURL)
}

func ensurePushTriggerFile() {
	path := triggerPath()
	if _, err := os.Stat(path); errors.Is(err, os.ErrNotExist) {
		_ = saveJSON(path, PushTrigger{Timestamp: 0})
	} else if err == nil {
		_ = os.Chmod(path, 0o600)
	}
}

func configOutput(current Config) ConfigOutput {
	ensurePushTriggerFile()
	return ConfigOutput{Config: current, TriggerPath: triggerPath(), Hooks: inspectHooks(current)}
}

func completionNotificationArgs(item WorkflowRun) []string {
	urgency := "critical"
	title := "GAS: Failed"
	if item.State == "success" {
		urgency = "normal"
		title = "GAS: Passed"
	}

	arguments := []string{
		"notification", "send",
		"--app-name", "Git Actions Status",
		"--glyph", "\uf841",
		"--urgency", urgency,
	}
	if item.URL != "" {
		arguments = append(arguments, "--exec", "xdg-open "+shellQuote(item.URL))
	}
	details := item.Repo
	if item.Branch != "" {
		details += " · " + item.Branch
	}
	details += " · " + item.Workflow
	if item.SourceName != "" {
		details = item.SourceName + " · " + details
	}
	return append(arguments, title, details)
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
		current[item.RepoID] = SeenRun{ID: id, State: item.State}
		old := previous[item.RepoID]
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
	active := activeRepositoryIDs(current)
	if len(active) == 0 {
		return StatusResult{State: "idle", Runs: []WorkflowRun{}, Message: "All selected repositories are paused"}
	}

	runs := make([]WorkflowRun, len(active))
	workers := 4
	if len(active) < workers {
		workers = len(active)
	}
	jobs := make(chan int)
	var group sync.WaitGroup
	for worker := 0; worker < workers; worker++ {
		group.Add(1)
		go func() {
			defer group.Done()
			for index := range jobs {
				repository := active[index]
				runs[index] = latestRun(current, repository, current.LocalRepos[repository])
			}
		}()
	}
	for index := range active {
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
		Message: fmt.Sprintf("Watching %d repositories", len(active)),
	}
}

func selectedSubset(values, selected []string) []string {
	allowed := map[string]bool{}
	for _, repository := range selected {
		allowed[repository] = true
	}
	subset := make([]string, 0, len(values))
	for _, repository := range values {
		if allowed[repository] {
			subset = append(subset, repository)
		}
	}
	return uniqueSorted(subset)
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

func readSecret(reader io.Reader) (string, error) {
	line, err := bufio.NewReader(io.LimitReader(reader, 16<<10)).ReadString('\n')
	if err != nil && !errors.Is(err, io.EOF) {
		return "", err
	}
	return strings.TrimSpace(line), nil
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
	case "sources":
		return printJSON(sourceStatuses(current))
	case "update-status":
		force := false
		if len(arguments) > 1 {
			if len(arguments) != 2 || arguments[1] != "--force" {
				return errors.New("update-status only accepts --force")
			}
			force = true
		}
		return printJSON(pluginUpdateStatus(time.Now(), force))
	case "save-source":
		if len(arguments) < 4 {
			return errors.New("source id, name, and instance URL are required")
		}
		token, err := readSecret(os.Stdin)
		if err != nil {
			return err
		}
		status, err := saveHostedActionsSource(&current, "forgejo", arguments[1], arguments[2], arguments[3], token)
		if err != nil {
			return err
		}
		return printJSON(status)
	case "save-gitea-source":
		if len(arguments) < 4 {
			return errors.New("source id, name, and instance URL are required")
		}
		token, err := readSecret(os.Stdin)
		if err != nil {
			return err
		}
		status, err := saveHostedActionsSource(&current, "gitea", arguments[1], arguments[2], arguments[3], token)
		if err != nil {
			return err
		}
		return printJSON(status)
	case "save-gitlab-source":
		if len(arguments) < 4 {
			return errors.New("source id, name, and instance URL are required")
		}
		token, err := readSecret(os.Stdin)
		if err != nil {
			return err
		}
		status, err := saveHostedActionsSource(&current, "gitlab", arguments[1], arguments[2], arguments[3], token)
		if err != nil {
			return err
		}
		return printJSON(status)
	case "save-github-source":
		if len(arguments) < 3 {
			return errors.New("source id and name are required")
		}
		token, err := readSecret(os.Stdin)
		if err != nil {
			return err
		}
		status, err := saveGitHubTokenSource(&current, arguments[1], arguments[2], token)
		if err != nil {
			return err
		}
		return printJSON(status)
	case "test-source":
		if len(arguments) < 2 {
			return errors.New("source id is required")
		}
		source, exists := sourceByID(current, arguments[1])
		if !exists {
			return errors.New("source was not found")
		}
		return printJSON(testSource(source, ""))
	case "remove-source":
		if len(arguments) < 2 {
			return errors.New("source id is required")
		}
		cleanup := current
		cleanup.MonitoringMode = "interval"
		if _, err := syncHooks(cleanup); err != nil {
			return err
		}
		if err := removeSource(&current, arguments[1]); err != nil {
			return err
		}
		_, err := syncHooks(current)
		if err != nil {
			return err
		}
		return printJSON(configOutput(current))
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
		current.Paused = selectedSubset(current.Paused, current.Selected)
		if err := saveJSON(configPath(), current); err != nil {
			return err
		}
		_, err := syncHooks(current)
		return err
	case "set-paused":
		var values []string
		if len(arguments) > 1 {
			if err := json.Unmarshal([]byte(arguments[1]), &values); err != nil {
				return err
			}
		}
		current.Paused = selectedSubset(values, current.Selected)
		if err := saveJSON(configPath(), current); err != nil {
			return err
		}
		if _, err := syncHooks(current); err != nil {
			return err
		}
		return printJSON(configOutput(current))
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
		repository := arguments[1]
		if !strings.Contains(repository, ":") {
			repository = repositoryID("github", repository)
		}
		if pausedRepositorySet(current)[repository] {
			return errors.New("repository is paused")
		}
		return writePushTrigger(repository)
	case "trigger-remote":
		if len(arguments) < 3 {
			return errors.New("repository path and remote name are required")
		}
		remoteURL := ""
		if len(arguments) > 3 {
			remoteURL = arguments[3]
		}
		return triggerRemote(current, arguments[1], arguments[2], remoteURL)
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
