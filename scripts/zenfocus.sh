# Center the current tmux pane, using the Olivetti body width from config.org.
# Usage: zenfocus [body-width]; run again in the same window to restore.
zenfocus() {
  emulate -L zsh
  local pane window layout margins margin current_width
  local left right body_width=${1:-85}
  local -i available left_width right_width

  if [[ -z $TMUX ]] || ! command -v tmux >/dev/null; then
    print -u2 'zenfocus: run this inside tmux.'
    return 1
  fi
  if (( $# > 1 )) || [[ $body_width != <-> ]] || (( body_width < 1 )); then
    print -u2 'Usage: zenfocus [positive body-width]'
    return 1
  fi

  pane=$(tmux display-message -p '#{pane_id}') || return
  window=$(tmux display-message -p -t "$pane" '#{window_id}') || return
  layout=$(tmux show-options -wqv -t "$window" @zenfocus-layout)
  if [[ -n $layout ]]; then
    margins=$(tmux show-options -wqv -t "$window" @zenfocus-margins)
    for margin in ${=margins}; do
      # Only remove panes we created, even if the user rearranged the window.
      if [[ $(tmux show-options -pqv -t "$margin" @zenfocus-margin 2>/dev/null) == "$window" ]]; then
        tmux kill-pane -t "$margin" || return
      fi
    done
    tmux select-layout -t "$window" "$layout" >/dev/null || return
    tmux set-option -wu -t "$window" @zenfocus-layout
    tmux set-option -wu -t "$window" @zenfocus-margins
    return
  fi

  if [[ $(tmux display-message -p -t "$pane" '#{window_zoomed_flag}') == 1 ]]; then
    print -u2 'zenfocus: unzoom the pane first (tmux resize-pane -Z).'
    return 1
  fi
  current_width=$(tmux display-message -p -t "$pane" '#{pane_width}') || return
  available=$(( current_width - 2 )) # Two pane borders.
  if (( available < 11 )); then
    print -u2 'zenfocus: this pane needs at least 13 columns.'
    return 1
  fi
  # Keep at least five columns on each side on smaller terminals.
  (( body_width = body_width < available - 10 ? body_width : available - 10 ))
  left_width=$(( (available - body_width) / 2 ))
  right_width=$(( available - body_width - left_width ))
  layout=$(tmux display-message -p -t "$pane" '#{window_layout}') || return
  left=$(tmux split-window -dhb -t "$pane" -l "$left_width" -P -F '#{pane_id}' '') || return
  if ! right=$(tmux split-window -dh -t "$pane" -l "$right_width" -P -F '#{pane_id}' ''); then
    tmux kill-pane -t "$left"
    tmux select-layout -t "$window" "$layout" >/dev/null
    return 1
  fi
  tmux set-option -p -t "$left" @zenfocus-margin "$window"
  tmux set-option -p -t "$right" @zenfocus-margin "$window"
  tmux set-option -w -t "$window" @zenfocus-layout "$layout"
  tmux set-option -w -t "$window" @zenfocus-margins "$left $right"
}
