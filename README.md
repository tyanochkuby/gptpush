A tiny commit helper called gptpush.
It does:
- `git add .`
- generates a commit message using selected model (default is `github-copilot/gpt-5-mini model`) via opencode
- commits
- pushes
- can create a PR with `--pr` or prompt you if you want to create one
- skips PR prompt if one already exists

Usage:
- `gptpush`
- `gptpush --pr`
- `gptpush --dry-run`
 
To install, just clone the repo to ~/.config/zsh/  and add this line to your ~/.zshrc:
 
```
source "$HOME/.config/zsh/gptpush/gptpush.sh
```
