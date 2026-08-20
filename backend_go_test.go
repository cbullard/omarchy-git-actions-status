package main

import "testing"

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
