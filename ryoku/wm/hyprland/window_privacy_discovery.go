package main

import (
	"fmt"
	"io"
	"os"
	"path/filepath"
	"regexp"
	"regexp/syntax"
	"strconv"
	"strings"
)

// The active provider (0.57.2+) loads Lua, not legacy hyprlang .conf files.
// Follow only literal requires from the running instance's entry file. These
// are source declarations, not a listing of rules registered by Lua at runtime.
func activePrivacyConfig() (path, home string) {
	lock, err := os.ReadFile(filepath.Join(runDir(), os.Getenv("HYPRLAND_INSTANCE_SIGNATURE"), "hyprland.lock"))
	if err != nil {
		return "", ""
	}
	pid, _, _ := strings.Cut(string(lock), "\n")
	if n, err := strconv.ParseUint(pid, 10, 32); err != nil || n == 0 {
		return "", ""
	}
	process := filepath.Join(sessionEnvironmentRoot, pid)
	cmd, err := os.ReadFile(filepath.Join(process, "cmdline"))
	if err != nil {
		return "", ""
	}
	env, err := os.ReadFile(filepath.Join(process, "environ"))
	if err != nil {
		return "", ""
	}
	home = processEnvironmentValue(env, "HOME")
	args := strings.Split(strings.TrimRight(string(cmd), "\x00"), "\x00")
	explicit := false
	for i := 1; i < len(args); i++ {
		if (args[i] == "-c" || args[i] == "--config") && i+1 < len(args) {
			path = args[i+1]
			explicit = true
			i++
		}
	}
	if !explicit {
		path = processEnvironmentValue(env, "HYPRLAND_CONFIG")
	}
	if path != "" {
		if !filepath.IsAbs(path) {
			cwd, err := os.Readlink(filepath.Join(process, "cwd"))
			if err != nil {
				return "", home
			}
			path = filepath.Join(cwd, path)
		}
		if explicit {
			path, _ = filepath.EvalSymlinks(path)
		}
		return path, home
	}
	base := processEnvironmentValue(env, "XDG_CONFIG_HOME")
	if base == "" && home != "" {
		base = filepath.Join(home, ".config")
	}
	if base != "" {
		path = filepath.Join(base, "hypr", "hyprland.lua")
		if firstPrivacyFile(path) != "" {
			return path, home
		}
	}
	dirs := processEnvironmentValue(env, "XDG_CONFIG_DIRS")
	if dirs == "" {
		dirs = "/etc/xdg"
	}
	for _, dir := range filepath.SplitList(dirs) {
		if filepath.IsAbs(dir) {
			if candidate := firstPrivacyFile(filepath.Join(dir, "hypr", "hyprland.lua")); candidate != "" {
				return candidate, home
			}
		}
	}
	return "", home
}

type privacyDiscovery struct {
	rules      []externalPrivacyRule
	readable   bool
	managed    bool
}

type externalPrivacyRule struct {
	name, file, policy, target, appID, initialTitle string
	line                                          int
	// Only class/title predicates can be compared to the live inventory. A
	// failed/unsupported conversion is not equivalent to an empty matcher.
	matches map[string]*regexp.Regexp
}

var privacyLuaModule = regexp.MustCompile(`\A[A-Za-z0-9_][A-Za-z0-9_.-]*\z`)

func walkConfigLua(path, home string, scan func(body, label, module string) []string) {
	if path == "" {
		return
	}
	const maxFile = 1 << 20
	root := filepath.Dir(path)
	seen := make(map[string]bool)
	var visit func(string, string)
	visit = func(path, module string) {
		path, err := filepath.EvalSymlinks(path)
		if err != nil || seen[path] || len(seen) >= 64 {
			return
		}
		info, err := os.Stat(path)
		if err != nil || !info.Mode().IsRegular() || info.Size() > maxFile {
			return
		}
		seen[path] = true
		file, err := os.Open(path)
		if err != nil {
			return
		}
		body, err := io.ReadAll(io.LimitReader(file, maxFile+1))
		file.Close()
		if err != nil || len(body) > maxFile {
			return
		}
		label, err := filepath.Rel(root, path)
		if err != nil || strings.HasPrefix(label, "../") {
			label = filepath.Base(path)
		}
		modules := scan(string(body), label, module)
		for _, name := range modules {
			var base, resolved string
			switch {
			case filepath.IsAbs(name):
				base = name
			case strings.HasPrefix(name, "./") || strings.HasPrefix(name, "../"):
				base = filepath.Join(root, name)
			case strings.HasPrefix(name, "~/") && home != "":
				base = filepath.Join(home, name[2:])
			case privacyLuaModule.MatchString(name):
				module := filepath.Join(root, strings.ReplaceAll(name, ".", "/"))
				resolved = firstPrivacyFile(module+".lua", filepath.Join(module, "init.lua"))
			}
			if base != "" && !strings.ContainsAny(base, "*?[") {
				resolved = firstPrivacyFile(base, base+".lua", filepath.Join(base, "init.lua"))
			}
			if resolved != "" {
				visit(resolved, name)
			}
		}
	}
	visit(path, "")
}

func discoverExternalPrivacy(path, home string) privacyDiscovery {
	var result privacyDiscovery
	walkConfigLua(path, home, func(body, label, module string) []string {
		result.readable = true
		result.managed = result.managed || module == "modules.window_privacy"
		rules, modules := parsePrivacyLua(body, label)
		result.rules = append(result.rules, rules...)
		return modules
	})
	// A named hl.window_rule call can update an existing rule in place. Two
	// declarations cannot be treated as two independently covering selectors.
	names := make(map[string]int)
	for _, rule := range result.rules {
		if rule.name != "" {
			names[rule.name]++
		}
	}
	for i := range result.rules {
		rule := &result.rules[i]
		if names[rule.name] > 1 {
			rule.target, rule.matches = "matcher", nil
		}
	}
	return result
}

func firstPrivacyFile(paths ...string) string {
	for _, path := range paths {
		if info, err := os.Stat(path); err == nil && info.Mode().IsRegular() {
			return path
		}
	}
	return ""
}

type privacyLuaToken struct {
	kind byte // 'i' identifier, 's' understood string, '?' other, or punctuation
	text string
	line int
	end  int // paired closing token, only for an opening delimiter
}

func privacyLuaLong(s string) (width int, value string) {
	if len(s) < 2 || s[0] != '[' {
		return 0, ""
	}
	i := 1
	for i < len(s) && s[i] == '=' {
		i++
	}
	if i == len(s) || s[i] != '[' {
		return 0, ""
	}
	close := "]" + s[1:i] + "]"
	end := strings.Index(s[i+1:], close)
	if end < 0 {
		return len(s), ""
	}
	value = s[i+1 : i+1+end]
	value = strings.TrimPrefix(strings.ReplaceAll(strings.ReplaceAll(value, "\r\n", "\n"), "\r", "\n"), "\n")
	return i + 1 + end + len(close), value
}

var privacyLuaEscapes = strings.NewReplacer(`\a`, "\a", `\b`, "\b", `\f`, "\f", `\n`, "\n", `\r`, "\r", `\t`, "\t", `\v`, "\v", `\\`, `\`, `\"`, `"`, `\'`, `'`)

func tokenizePrivacyLua(s string) []privacyLuaToken {
	var tokens []privacyLuaToken
	var stack []int
	line := 1
	ident := func(c byte) bool { return c >= 'a' && c <= 'z' || c >= 'A' && c <= 'Z' || c == '_' }
	for len(s) > 0 {
		c := s[0]
		tok := privacyLuaToken{kind: c, line: line, end: -1}
		n := 1
		skip := false
		switch {
		case c == ' ' || c == '\t' || c == '\r' || c == '\n' || c == '\f' || c == '\v':
			skip = true
		case strings.HasPrefix(s, "--"):
			skip = true
			if width, _ := privacyLuaLong(s[2:]); width > 0 {
				n = width + 2
			} else if n = strings.IndexByte(s, '\n'); n < 0 {
				n = len(s)
			}
		case c == '"' || c == '\'':
			tok.kind = '?'
			valid := true
			for n < len(s) {
				ch := s[n]
				n++
				if ch == c {
					if valid {
						tok.kind = 's'
						tok.text = privacyLuaEscapes.Replace(s[1:n-1])
					}
					break
				}
				if ch == '\\' && n < len(s) {
					valid = valid && strings.ContainsRune(`abfnrtv\"'`, rune(s[n]))
					n++
				} else if ch == '\n' || ch == '\r' {
					valid = false
				}
			}
		case c == '[':
			if width, value := privacyLuaLong(s); width > 0 {
				tok.kind, tok.text, n = 's', value, width
			}
		case ident(c):
			for n < len(s) && (ident(s[n]) || s[n] >= '0' && s[n] <= '9') {
				n++
			}
			tok.kind, tok.text = 'i', s[:n]
		}
		line += strings.Count(s[:n], "\n")
		s = s[n:]
		if skip {
			continue
		}
		switch tok.kind {
		case '(', '{', '[':
			stack = append(stack, len(tokens))
		case ')', '}', ']':
			if len(stack) > 0 {
				open := stack[len(stack)-1]
				stack = stack[:len(stack)-1]
				if strings.IndexByte("({[", tokens[open].kind) == strings.IndexByte(")}]", tok.kind) {
					tokens[open].end = len(tokens)
				}
			}
		}
		tokens = append(tokens, tok)
	}
	return tokens
}

// Take named fields without evaluating their values. A nonliteral key may
// replace a known key, so such a table cannot be used for duplicate coverage.
func privacyLuaFields(ts []privacyLuaToken, start int) (map[string][]privacyLuaToken, bool) {
	fields := make(map[string][]privacyLuaToken)
	complete := true
	for i := start + 1; i < ts[start].end; {
		sep := i
		for sep < ts[start].end && ts[sep].kind != ',' && ts[sep].kind != ';' {
			if ts[sep].end > sep {
				sep = ts[sep].end
			}
			sep++
		}
		key := ""
		value := sep
		switch {
		case sep >= i+3 && ts[i].kind == 'i' && ts[i+1].kind == '=':
			key, value = ts[i].text, i+2
		case sep >= i+5 && ts[i].kind == '[' && ts[i].end == i+2 && ts[i+1].kind == 's' && ts[i+3].kind == '=':
			key, value = ts[i+1].text, i+4
		}
		if key == "" {
			complete = false
		} else {
			if _, duplicate := fields[key]; duplicate {
				complete = false
			}
			fields[key] = ts[value:sep]
		}
		i = sep + 1
	}
	return fields, complete
}

func privacyLuaAtom(ts []privacyLuaToken, kind byte) (string, bool) {
	if len(ts) == 1 && ts[0].kind == kind {
		return ts[0].text, true
	}
	return "", false
}

type luaWindowRule struct {
	tokens   []privacyLuaToken
	fields   map[string][]privacyLuaToken
	complete bool
	direct   bool
	line     int
}

func scanLuaWindowRules(body string, visit func(luaWindowRule)) []string {
	ts := tokenizePrivacyLua(body)
	var modules []string
	var blocks, delimiters int
	for i, tok := range ts {
		switch tok.kind {
		case '(', '{', '[':
			delimiters++
		case ')', '}', ']':
			delimiters--
		case 'i':
			switch tok.text {
			case "function", "if", "do", "repeat":
				blocks++
			case "end", "until":
				blocks--
			}
		default:
			continue
		}
		if i > 0 && (ts[i-1].kind == '.' || ts[i-1].kind == ':') {
			continue
		}
		direct := blocks == 0 && delimiters == 0
		if i > 0 && ts[i-1].kind == 'i' && (ts[i-1].text == "and" || ts[i-1].text == "or") {
			direct = false
		}
		if direct && (tok.text == "require" || tok.text == "optional") && i+1 < len(ts) {
			arg := i + 1
			if ts[arg].kind == '(' && ts[arg].end == arg+2 {
				arg++
			}
			if ts[arg].kind == 's' {
				modules = append(modules, ts[arg].text)
			}
		}
		if tok.text != "hl" || i+3 >= len(ts) || ts[i+1].kind != '.' || ts[i+2].kind != 'i' || ts[i+2].text != "window_rule" {
			continue
		}
		table := i + 3
		if ts[table].kind == '(' {
			if ts[table].end < 0 || ts[table+1].end != ts[table].end-1 {
				continue
			}
			table++
		}
		if ts[table].kind != '{' || ts[table].end < 0 {
			continue
		}
		fields, complete := privacyLuaFields(ts, table)
		visit(luaWindowRule{ts, fields, complete, direct, tok.line})
	}
	return modules
}

func parsePrivacyLua(body, file string) ([]externalPrivacyRule, []string) {
	var rules []externalPrivacyRule
	modules := scanLuaWindowRules(body, func(decl luaWindowRule) {
		ts, fields, complete := decl.tokens, decl.fields, decl.complete
		effect, found := fields["no_screen_share"]
		if !found {
			// Keep names of same-name updates to other effects or enabled state.
			if name, _ := privacyLuaAtom(fields["name"], 's'); name != "" {
				rules = append(rules, externalPrivacyRule{name: name})
			}
			return
		}
		rule := externalPrivacyRule{file: file, line: decl.line, policy: "unknown", target: "matcher"}
		rule.name, _ = privacyLuaAtom(fields["name"], 's')
		if complete {
			if value, _ := privacyLuaAtom(effect, 'i'); value == "true" {
				rule.policy = "exclude"
			} else if value == "false" {
				rule.policy = "allow"
			}
			if enabled, exists := fields["enabled"]; exists {
				switch value, _ := privacyLuaAtom(enabled, 'i'); value {
				case "false":
					rule.policy = "disabled"
				case "true":
				default:
					rule.policy = "unknown"
				}
			}
		}
		if match := fields["match"]; len(match) >= 2 && match[0].kind == '{' {
			end := match[0].end
			if end >= 0 && &ts[end] == &match[len(match)-1] {
				parseExternalPrivacyMatcher(&rule, ts, end-len(match)+1, decl.direct && complete)
			}
		}
		rules = append(rules, rule)
	})
	return rules, modules
}

func parseExternalPrivacyMatcher(rule *externalPrivacyRule, ts []privacyLuaToken, start int, direct bool) {
	fields, complete := privacyLuaFields(ts, start)
	matches := make(map[string]*regexp.Regexp, len(fields))
	exact := make(map[string]string, len(fields))
	for _, key := range []string{"initial_class", "class", "initial_title", "title"} {
		field, exists := fields[key]
		if !exists {
			continue
		}
		pattern, literal := privacyLuaAtom(field, 's')
		if !literal {
			continue
		}
		if value, ok := literalPrivacyPattern(pattern); ok {
			exact[key] = value
			if (key == "class" || key == "initial_class") && rule.appID == "" {
				rule.appID = value
			}
		} else if (key == "class" || key == "initial_class") && rule.appID == "" {
			// Desktop lookup hint only: an unescaped dot is still a regex.
			hint := strings.TrimSuffix(strings.TrimPrefix(pattern, "^"), "$")
			if privacyLuaModule.MatchString(hint) {
				rule.appID = hint
			}
		}
		if !strings.HasPrefix(pattern, "negative:") && privacyText(pattern, 4096) {
			if expr, err := regexp.Compile(`\A(?:` + pattern + `)\z`); err == nil {
				matches[key] = expr
			}
		}
	}
	if complete && len(fields) > 0 && len(matches) == len(fields) {
		rule.matches = matches
	}
	// Only immutable, exact selectors can be the same persistent rule as a
	// managed one. Current class/title and partial or broad expressions are not.
	if direct && complete && exact["initial_class"] != "" {
		rule.appID = exact["initial_class"]
		if len(fields) == 1 {
			rule.target = "app"
		} else if title, ok := exact["initial_title"]; ok && len(fields) == 2 {
			rule.target, rule.initialTitle = "window", title
		}
	} else if direct && complete && len(fields) == 1 && exact["class"] != "" {
		rule.target = "currentApp"
		rule.appID = exact["class"]
	}
}

func literalPrivacyPattern(pattern string) (string, bool) {
	if strings.HasPrefix(pattern, "negative:") || !privacyText(pattern, 4096) {
		return "", false
	}
	expr, err := syntax.Parse(pattern, syntax.Perl)
	if err != nil {
		return "", false
	}
	var value strings.Builder
	parts := expr.Sub
	if expr.Op != syntax.OpConcat {
		parts = []*syntax.Regexp{expr}
	}
	for i, part := range parts {
		switch part.Op {
		case syntax.OpBeginText:
			if i != 0 {
				return "", false
			}
		case syntax.OpEndText:
			if i != len(parts)-1 {
				return "", false
			}
		case syntax.OpEmptyMatch:
		case syntax.OpLiteral:
			if part.Flags&syntax.FoldCase != 0 {
				return "", false
			}
			for _, r := range part.Rune {
				value.WriteRune(r)
			}
		default:
			return "", false
		}
	}
	return value.String(), true
}

func (rule externalPrivacyRule) location() string {
	return fmt.Sprintf("%s:%d", rule.file, rule.line)
}
