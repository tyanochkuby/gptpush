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
  local current_branch suggested_branch base_branch_name branch_suffix branch_reply
  local branch_prompt branch_raw_output
  current_branch="$(git branch --show-current)" || return 1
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

  if [[ "$current_branch" == "main" || "$current_branch" == "master" ]]; then
    branch_prompt="$(cat <<EOF
You name git branches.

Based on the staged changes below, respond with exactly one branch name.
Rules:
- output exactly one line and nothing else
- lowercase only
- use the form type/short-description
- valid types: build, chore, ci, docs, feat, fix, perf, refactor, revert, style, test
- use hyphens, not spaces or underscores
- keep it concise and descriptive
- do not use main or master

$context
EOF
    )"

    branch_raw_output="$(opencode run --dir "$PWD" -m "${OPENCODE_BRANCH_MODEL:-github-copilot/gpt-5-mini}" "$branch_prompt" 2>/dev/null)"
    suggested_branch="$(RAW_OUTPUT="$branch_raw_output" python3 - <<'PY'
import os
import re
import sys

text = os.environ.get("RAW_OUTPUT", "")
text = re.sub(r"\x1b\[[0-9;]*[A-Za-z]", "", text)
lines = [line.strip() for line in text.splitlines() if line.strip()]

if not lines:
    sys.exit(1)

name = lines[-1]
name = re.sub(r"^(branch name|branch):\s*", "", name, flags=re.IGNORECASE)
name = name.strip("`'\"").strip().lower()
name = re.sub(r"[^a-z0-9/._-]+", "-", name)
name = re.sub(r"/+", "/", name)
name = re.sub(r"-+", "-", name)
name = name.strip("/.-")

if "/" not in name:
    name = f"chore/{name or 'update'}"

name = name[:120].rstrip("/-")

if not name or name in {"main", "master"}:
    sys.exit(1)

print(name)
PY
    )" || {
      print -u2 "Failed to generate a branch name with opencode"
      return 1
    }

    base_branch_name="$suggested_branch"
    branch_suffix=2

    while git show-ref --verify --quiet "refs/heads/$suggested_branch" || [[ -n "$(git branch --remotes --list "*/$suggested_branch")" ]]; do
      suggested_branch="${base_branch_name}-${branch_suffix}"
      ((branch_suffix++))
    done

    printf "You're on %s. Switch to branch '%s'? [Y/n] " "$current_branch" "$suggested_branch"
    read -r branch_reply

    case "${branch_reply:l}" in
      ""|y|yes)
        if [[ "$dry_run" == "yes" ]]; then
          print "Dry run: would switch to new branch '$suggested_branch'"
        else
          git checkout -b "$suggested_branch" || return 1
        fi
        ;;
    esac
  fi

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
  local pr_task_number=""
  local pr_title=""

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

    printf "Issue number for PR title suffix (blank for none): "
    read -r pr_task_number

    pr_task_number="${pr_task_number#\#}"

    if [[ -n "$pr_task_number" && ! "$pr_task_number" =~ '^[0-9]+$' ]]; then
      print -u2 "Issue number must be blank or numeric"
      return 1
    fi

    if [[ -n "$pr_task_number" ]]; then
      pr_title="$commit_message (#$pr_task_number)"
      gh pr create --fill --title "$pr_title" || return 1
    else
      gh pr create --fill || return 1
    fi
  fi
}
