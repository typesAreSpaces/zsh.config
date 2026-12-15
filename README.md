# zsh.config

`zenfocus [width]` toggles a centered tmux pane with blank side margins.
The default body width is 85 columns, matching the Emacs Olivetti configuration.
Smaller panes shrink the body to retain five-column margins. Other panes stay
in place; run `zenfocus` again in the same window to restore the saved layout.
Unzoom the pane before enabling it. Margins follow normal tmux resizing; toggle
off and on to recenter after changing the terminal size.

For an existing shell, load it with:

```zsh
source ~/.config/zsh/scripts/zenfocus.sh
```
