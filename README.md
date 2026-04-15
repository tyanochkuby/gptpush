A tiny commit helper called gptpush.
It does:
- `git add .`
- generates a commit message using selected model (default is `github-copilot/gpt-5-mini model`) via opencode
- if you're on `main` or `master`, generates a suggested branch name in a separate opencode run and offers to switch before committing
- commits
- pushes
- can create a PR with `--pr` or prompt you if you want to create one
- when creating a PR, asks for an optional issue number and appends `(#123)` to the PR title if provided
- skips PR prompt if one already exists

Usage:
- `gptpush`
- `gptpush --pr`
- `gptpush --dry-run`

PR title behavior:
- leave the issue prompt blank to keep the default PR title
- enter an issue number like `123` or `#123` to create the PR with the title suffixed as `(#123)`
 
To install, just clone the repo to ~/.config/zsh/  and add this line to your ~/.zshrc:
 
```
source "$HOME/.config/zsh/gptpush/gptpush.sh"
```
