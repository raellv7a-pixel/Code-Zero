package main

import (
	"fmt"
	"strings"
	"unicode"
)

type externalQuickWorkspace struct {
	App       string `json:"app"`
	Workspace string `json:"workspace"`
	Location  string `json:"location"`
}

// A declaration can route a window without defining a launcher or a shortcut.
// Never turn it into a managed Quick App or change its workspace assignment.
func discoverQuickWorkspaces(path, home string) []externalQuickWorkspace {
	var routes []externalQuickWorkspace
	walkConfigLua(path, home, func(body, label, _ string) []string {
		return scanLuaWindowRules(body, func(rule luaWindowRule) {
			if !rule.complete || !rule.direct {
				return
			}
			if enabled, exists := rule.fields["enabled"]; exists {
				if value, _ := privacyLuaAtom(enabled, 'i'); value != "true" {
					return
				}
			}
			value, _ := privacyLuaAtom(rule.fields["workspace"], 's')
			workspace, suffix, _ := strings.Cut(strings.TrimSpace(value), " ")
			name, special := strings.CutPrefix(workspace, "special:")
			if (workspace != "special" && (!special || name == "")) || !privacyText(workspace, 512) || strings.ContainsFunc(workspace, unicode.IsSpace) || (suffix != "" && strings.TrimSpace(suffix) != "silent") {
				return
			}
			match := rule.fields["match"]
			if len(match) < 2 || match[0].kind != '{' || match[0].end < 0 || &rule.tokens[match[0].end] != &match[len(match)-1] {
				return
			}
			fields, complete := privacyLuaFields(rule.tokens, match[0].end-len(match)+1)
			if !complete {
				return
			}
			pattern, _ := privacyLuaAtom(fields["initial_class"], 's')
			if pattern == "" {
				pattern, _ = privacyLuaAtom(fields["class"], 's')
			}
			if pattern == "" || !privacyText(pattern, 512) {
				return
			}
			app, exact := literalPrivacyPattern(pattern)
			if !exact {
				app = pattern
			}
			if app == "" {
				return
			}
			routes = append(routes, externalQuickWorkspace{App: app, Workspace: workspace, Location: fmt.Sprintf("%s:%d", label, rule.line)})
		})
	})
	return routes
}
