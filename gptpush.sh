gptpush() {
  emulate -L zsh
  setopt pipefail

  local create_pr=""
  local dry_run="no"
  local arg

  for arg in "$@"; do
    case "$arg" in
      --pr)
        create_pr="yes"
        ;;
      --no-pr)
        create_pr="no"
        ;;
      --dry-run)
        dry_run="yes"
        ;;
      -h|--help)
        print "Usage: gptpush [--pr|--no-pr] [--dry-run]"
        print "  Stages all changes, generates a commit message with GitHub Copilot GPT-5 mini via opencode, commits, pushes, and optionally creates a PR."
        return 0
        ;;
      *)
        print -u2 "Unknown option: $arg"
        print -u2 "Usage: gptpush [--pr|--no-pr] [--dry-run]"
        return 1
        ;;
    esac
  done

  command -v git >/dev/null 2>&1 || {
    print -u2 "git is not installed"
    return 1
  }

  command -v opencode >/dev/null 2>&1 || {
    print -u2 "opencode is not installed or not on PATH"
    return 1
  }

  git rev-parse --is-inside-work-tree >/dev/null 2>&1 || {
    print -u2 "Not inside a git repository"
    return 1
  }

  git add . || return 1

  if git diff --cached --quiet; then
    print -u2 "No staged changes after git add ."
    return 1
  fi

  local status_output diff_output context prompt raw_output commit_message
  status_output="$(git status --short)"
  diff_output="$(git diff --cached --stat --no-color; printf '\n---\n'; git diff --cached --unified=3 --no-color)"
  context="$(STATUS_OUTPUT="$status_output" DIFF_OUTPUT="$diff_output" python3 - <<'PY'
import os

status = os.environ.get("STATUS_OUTPUT", "")
diff = os.environ.get("DIFF_OUTPUT", "")
text = f"Git status --short:\n{status}\n\nStaged diff:\n{diff}"
print(text[:120000])
PY
)"

  prompt="$(cat <<EOF
You write git commit messages.

Based on the staged changes below, respond with exactly one commit subject line.
Rules:
- output exactly one line and nothing else
- imperative mood
- max 72 characters
- no quotes
- no code fences
- use conventional commits in the form type(scope): subject or type: subject
- valid types: build, chore, ci, docs, feat, fix, perf, refactor, revert, style, test
- focus on why the change exists

$context
EOF
)"

  raw_output="$(opencode run --dir "$PWD" -m "${OPENCODE_COMMIT_MODEL:-github-copilot/gpt-5-mini}" "$prompt" 2>/dev/null)"
  commit_message="$(RAW_OUTPUT="$raw_output" python3 - <<'PY'
import os
import re
import sys

text = os.environ.get("RAW_OUTPUT", "")
text = re.sub(r"\x1b\[[0-9;]*[A-Za-z]", "", text)
lines = [line.strip() for line in text.splitlines() if line.strip()]

if not lines:
    sys.exit(1)

message = lines[-1]
message = re.sub(r"^(commit message|subject):\s*", "", message, flags=re.IGNORECASE)
message = message.strip("`'\"").strip()
print(message[:72].strip())
PY
)" || {
    print -u2 "Failed to generate a commit message with opencode"
    return 1
  }

  if [[ -z "$commit_message" ]]; then
    print -u2 "Generated commit message is empty"
    return 1
  fi

  if ! [[ "$commit_message" =~ '^(build|chore|ci|docs|feat|fix|perf|refactor|revert|style|test)(\([[:alnum:]_.-]+\))?(!)?: .+' ]]; then
    print -u2 "Generated commit message is not a valid conventional commit"
    print -u2 "Raw output: $raw_output"
    return 1
  fi

  print "Commit message: $commit_message"

  if [[ "$dry_run" == "yes" ]]; then
    print "Dry run only; skipping commit, push, and PR creation"
    return 0
  fi

  git commit -m "$commit_message" || return 1

  local remotes remote_name
  remotes=("${(@f)$(git remote)}")

  if git rev-parse --abbrev-ref --symbolic-full-name '@{upstream}' >/dev/null 2>&1; then
    git push || return 1
  else
    if (( ${#remotes[@]} == 0 )); then
      print -u2 "No git remote configured"
      return 1
    fi

    remote_name="${remotes[1]}"
    git push -u "$remote_name" HEAD || return 1
  fi

  local pr_url=""

  if command -v gh >/dev/null 2>&1; then
    pr_url="$(gh pr view --json url --jq .url 2>/dev/null)"
  fi

  if [[ -n "$pr_url" ]]; then
    print "PR already exists: $pr_url"
    create_pr="no"
  fi

  if [[ -z "$create_pr" ]]; then
    local reply
    printf "Create PR? [y/N] "
    read -r reply
    case "${reply:l}" in
      y|yes)
        create_pr="yes"
        ;;
      *)
        create_pr="no"
        ;;
    esac
  fi

  if [[ "$create_pr" == "yes" ]]; then
    command -v gh >/dev/null 2>&1 || {
      print -u2 "gh is not installed or not on PATH"
      return 1
    }

    gh pr create --fill || return 1
  fi
}
