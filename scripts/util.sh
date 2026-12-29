lh() {
  setopt localoptions pipefail
  local date_format='%Y-%m-%d %H:%M'
  local -a time_style
  if [[ $OSTYPE == darwin* ]]; then
    time_style=(-D "$date_format")
  else
    time_style=(--time-style="+$date_format")
  fi

  command ls -lntq "${time_style[@]}" "$@" | awk '
    /^total [0-9]+$/ { next }
    {
      # Drop permissions, link count, numeric IDs, and size or device numbers.
      sub(/^[bcdlpswD?-][^[:space:]]*[[:blank:]]+([0-9]+[[:blank:]]+){3}([0-9]+,[[:blank:]]*)?([0-9]+|0x[[:xdigit:]]+)[[:blank:]]+/, "")
      print
    }
  '
}

lq() {
  if [ "$#" -gt 1 ] || { [ "$#" -eq 1 ] && { [ -z "$1" ] || [ "${1%.tex}" = "$1" ]; }; }; then
    printf 'Usage: lq [file.tex]\n' >&2
    return 1
  fi

  local file="${1-main.tex}"
  local base="${file%.tex}"
  pdflatex -synctex=1 "$file"
  bibtex "$base"
  pdflatex -synctex=1 "$file"
  pdflatex -synctex=1 "$file"
  pdflatex -synctex=1 "$file"
}

removeQuotes(){
  cat $1 | tr -d '"'
}

bspLayout(){
  bsp-layout set $1 $2 -- --master-size 0.5
}

editSyms(){
  pushd $HOME/texmf/tex/latex/local;
  nv symbols.sty;
  git add symbols.sty;
  git commit -m "Minor changes."; 
  git push;
  popd;
}

countdown() {
    start="$(( $(date '+%s') + $1))"
    while [ $start -ge $(date +%s) ]; do
        time="$(( $start - $(date +%s) ))"
        printf '%s\r' "$(date -u -d "@$time" +%H:%M:%S)"
        sleep 0.1
    done
}

stopwatch() {
    start=$(date +%s)
    while true; do
        time="$(( $(date +%s) - $start))"
        printf '%s\r' "$(date -u -d "@$time" +%H:%M:%S)"
        sleep 0.1
    done
}


to80() {
  if [ "$#" -ne 1 ] || [ ! -f "$1" ]; then
    printf 'Usage: to80 <file>\n' >&2
    return 1
  fi

  local tmp result
  tmp=$(mktemp) || return 1
  if fold -s -w 80 < "$1" > "$tmp"; then
    cat "$tmp" > "$1"
    result=$?
  else
    result=$?
  fi
  rm -f "$tmp"
  return "$result"
}

# --- Local models on callisto -------------------------------------------------
# One SSH connection to callisto carries every tunnel: you log in once, and
# switching models only adds a port forward to that connection. Only one engine
# (Basalt or Ollama) holds callisto's GPU at a time; "llm up" stops the others
# first. Basalt runs one model at a time in the tmux session "basalt", whose
# @model option names the running model.
#
#   llm up <profile>              open the connection, start the engine, forward its port
#   llm use <profile> [args...]   llm up, then run opencode with that engine's model
#   llm down                     stop every engine and close the connection
#   llm status                   connection, tunnels, health, GPU
#
# Launch profiles select an inference engine and its model configuration.

_LLM_PROFILES=(qwen4 muse tools)
typeset -gA _LLM_PROFILE_LABELS=(
    qwen4 'Basalt · Qwen4 · everyday coding, quick questions'
    muse  'Basalt · Muse Glimmer 1.5 · hard coding, math, reviews'
    tools 'Ollama · gpt-oss 20B · /fixgrammar, /transcribe'
)
_LLM_HOST=callisto
_LLM_SOCK="$HOME/.ssh/cm-llm-%C"

# Sets port (on callisto), lport (on the Mac), health, session and log
# in the caller.
_llm_engine() {
    session='' log=''
    case ${1-} in
        qwen4) port=8082  health=/health      session=basalt log=basalt-server ;;
        muse)  port=8083  health=/health      session=basalt log=basalt-server ;;
        tools) port=11434 health=/api/version session=ollama log=ollama-serve ;;
        *) return 1 ;;
    esac
    lport=$port
    # 11434 on the Mac belongs to the Mac's own Ollama.
    [[ $1 == tools ]] && lport=11435
    return 0
}

_llm_connected() {
    ssh -S "$_LLM_SOCK" -O check "$_LLM_HOST" >/dev/null 2>&1
}

# Log in in the foreground, so password prompts can read the terminal; -f
# backgrounds the connection only after login succeeds.
_llm_connect() {
    _llm_connected && return 0
    ssh -fNM -S "$_LLM_SOCK" -o ServerAliveInterval=30 -o ServerAliveCountMax=3 "$_LLM_HOST"
}

_llm_listening() {
    lsof -nP -iTCP:"$1" -sTCP:LISTEN >/dev/null 2>&1
}

_llm_forward() {
    _llm_listening "$1" && return 0
    ssh -S "$_LLM_SOCK" -O forward -L "127.0.0.1:$1:127.0.0.1:$2" "$_LLM_HOST" >/dev/null
}

_llm_ready() {
    curl -fs --max-time 2 "$1" >/dev/null
}

# Runs one action on callisto over the open connection, without prompting.
_llm_remote() {
    ssh -T -S "$_LLM_SOCK" -o BatchMode=yes -o ClearAllForwardings=yes "$_LLM_HOST" bash -s -- "$@" <<'EOF'
export PATH="$HOME/.local/bin:$PATH"
action=$1 want=${2-}
me=$(id -un)
listening() { ss -ltnH "sport = :$1" | grep -q .; }
ollama_up() { ollama ps >/dev/null 2>&1; }
# True while one of my processes still holds GPU memory.
gpu_busy() {
  command -v nvidia-smi >/dev/null || return 1
  for pid in $(nvidia-smi --query-compute-apps=pid --format=csv,noheader 2>/dev/null); do
    [ "$(ps -o user= -p "$pid" 2>/dev/null | tr -d ' ')" = "$me" ] && return 0
  done
  return 1
}
# The Basalt model in the "basalt" tmux session (basalt-start records it in @model).
basalt_model() { m=$(tmux show-options -qv -t basalt @model 2>/dev/null); echo "${m:-qwen4}"; }
# Stop every engine except profile $1 (or all of them when $1 is empty).
stop_others() {
  stopped=
  # qwen4 and muse share the basalt session, so switching models restarts it.
  if tmux has-session -t =basalt 2>/dev/null && [ "$1" != "$(basalt_model)" ]; then
    basalt-stop; stopped=1
  fi
  if [ "$1" != tools ] && ollama_up; then ollama-stop || exit 1; stopped=1; fi
  # Give the GPU memory back before the next engine loads.
  if [ -n "$stopped" ]; then
    for _ in $(seq 30); do gpu_busy || break; sleep 1; done
  fi
}
case $action in
  start)
    stop_others "$want"
    case $want in
      qwen4|muse) basalt-start "$want" ;;
      tools) ollama-start ;;
    esac ;;
  down) stop_others '' ;;
  alive) tmux has-session -t "=$want" 2>/dev/null ;;
  status)
    tmux has-session -t =basalt 2>/dev/null && echo "  tmux session: basalt ($(basalt_model))"
    tmux has-session -t =ollama 2>/dev/null && echo "  tmux session: ollama"
    if ollama_up; then
      echo "  ollama: serving"
      ollama ps 2>/dev/null | tail -n +2 | sed 's/^/    /'
    fi
    for p in 8082 8083 11434; do listening $p && echo "  listening on $p"; done
    command -v nvidia-smi >/dev/null &&
      nvidia-smi --query-gpu=name,memory.used,memory.total --format=csv,noheader | sed 's/^/  GPU: /'
    ;;
esac
EOF
}

_llm_up() {
    local engine=${1-} port lport health session log
    if ! _llm_engine "$engine"; then
        printf 'Usage: llm up %s\n' "${(j:|:)_LLM_PROFILES}" >&2
        return 2
    fi
    _llm_connect || return
    _llm_forward "$lport" "$port" || return

    local url="http://127.0.0.1:$lport$health"
    if _llm_ready "$url"; then
        printf '%s is ready on 127.0.0.1:%s.\n' "$engine" "$lport"
        return 0
    fi

    _llm_remote start "$engine" || return
    local -i deadline=$((SECONDS + 180)) next_check=$((SECONDS + 10))
    until _llm_ready "$url"; do
        if (( SECONDS >= deadline )); then
            printf '%s did not become ready in 3 minutes.' "$engine" >&2
            [[ -n $log ]] && printf ' See ~/.%s.log on callisto.' "$log" >&2
            printf '\n' >&2
            return 1
        fi
        # Stop waiting if the server has already exited.
        if [[ -n $session ]] && (( SECONDS >= next_check )); then
            if ! _llm_remote alive "$session"; then
                printf '%s exited while starting. See ~/.%s.log on callisto.\n' "$engine" "$log" >&2
                return 1
            fi
            next_check=$((SECONDS + 10))
        fi
        sleep 1 || return
    done
    printf '%s is ready on 127.0.0.1:%s.\n' "$engine" "$lport"
}

_llm_down() {
    if ! _llm_connected; then
        printf 'Not connected to %s.\n' "$_LLM_HOST"
        return 0
    fi
    _llm_remote down
    # Closing the connection also removes every port forward.
    ssh -S "$_LLM_SOCK" -O exit "$_LLM_HOST" 2>/dev/null
    printf 'Stopped the engines and closed the connection to %s.\n' "$_LLM_HOST"
}

_llm_status() {
    local engine port lport health session log state
    if _llm_connected; then
        printf 'Connected to %s.\n' "$_LLM_HOST"
    else
        printf 'Not connected to %s (llm up <profile> connects).\n' "$_LLM_HOST"
    fi
    printf 'Tunnels on this Mac:\n'
    for engine in "${_LLM_PROFILES[@]}"; do
        _llm_engine "$engine"
        if ! _llm_listening "$lport"; then
            state='no tunnel'
        elif _llm_ready "http://127.0.0.1:$lport$health"; then
            state=ready
        else
            state='tunnel open, server not answering'
        fi
        printf '  %-8s 127.0.0.1:%-5s %s\n' "$engine" "$lport" "$state"
    done
    if _llm_connected; then
        printf 'On %s:\n' "$_LLM_HOST"
        _llm_remote status
    fi
}

# Runs opencode with config JSON $1. --standalone gives the session a private
# server: OpenCode's shared background server ignores OPENCODE_CONFIG_CONTENT.
_llm_opencode() {
    local config=$1
    shift
    local -a cmd=(opencode --standalone)
    case ${1-} in
        run|mini|models) cmd=(opencode "$1" --standalone); shift ;;
        debug)
            case ${2-} in
                agents|config) cmd=(opencode debug "$2" --standalone); shift 2 ;;
                *) cmd=(opencode) ;;
            esac ;;
        auth|mcp|plugin|session|stats|service|upgrade|update|serve|acp|api|reload|machine|pair|uninstall)
            cmd=(opencode) ;;
        *)
            # Opening the TUI: offer --auto unless it was already given.
            if [[ -t 0 ]] && (( ! ${@[(Ie)--auto]} )); then
                if read -q '?Run OpenCode with --auto (auto-approve permissions)? [y/N] '; then
                    cmd+=(--auto)
                fi
                print
            fi ;;
    esac
    OPENCODE_CONFIG_CONTENT=$config "${cmd[@]}" "$@"
}

_llm_use() {
    local engine=${1-} port lport health session log config
    if ! _llm_engine "$engine"; then
        printf 'Usage: llm use %s [opencode arguments...]\n' "${(j:|:)_LLM_PROFILES}" >&2
        return 2
    fi
    shift
    local builder="${XDG_CONFIG_HOME:-$HOME/.config}/opencode/scripts/build-config.mjs"
    local records
    records=$(node "$builder" --session "$engine" "$lport") || return
    local -a profile=( "${(@f)records}" )
    if (( ${#profile} != 3 )); then
        print -u2 'Invalid OpenCode engine profile'
        return 1
    fi
    config=$profile[3]
    local -x FIXGRAMMAR_MODEL=${FIXGRAMMAR_MODEL:-$profile[2]}
    local -x FIXGRAMMAR_BASE_URL=$profile[1]
    if [[ $engine == tools ]]; then
        FIXGRAMMAR_BASE_URL=''
        local -x OLLAMA_HOST=${profile[1]%/v1}
    fi
    _llm_up "$engine" || return
    _llm_opencode "$config" "$@"
}

# zsh select keeps the caller's terminal available to SSH and OpenCode.
_llm_menu() {
    emulate -L zsh
    [[ -t 0 && -t 2 ]] || { print -u2 'The llm menu needs a terminal. Run llm --help for commands.'; return 2; }
    local action engine REPLY PS3
    local profile
    local -a choices
    for profile in "${_LLM_PROFILES[@]}"; do
        choices+=("$profile  (${_LLM_PROFILE_LABELS[$profile]})")
    done
    local -a actions=('Open OpenCode' 'Start a profile' 'Show status' 'Stop all engines' 'Quit')
    while true; do
        print -u2
        print -u2 'Callisto · LLM'
        PS3='Action (number or q): '
        select action in "${actions[@]}"; do
            [[ $REPLY == q || $action == Quit ]] && return 0
            [[ -n $action ]] && break
            print -u2 'Choose a listed number or q.'
        done
        [[ -n $action ]] || return 0
        case $action in
            'Show status') llm status ;;
            'Stop all engines') llm down ;;
            *)
                PS3='Launch profile (number or b to go back): '
                select engine in "${choices[@]}" Back; do
                    [[ $REPLY == q ]] && return 0
                    [[ $REPLY == b || $engine == Back ]] && break
                    if [[ -n $engine ]]; then
                        engine=${engine%% *}
                        if [[ $action == 'Open OpenCode' ]]; then
                            llm use "$engine"
                        else
                            llm up "$engine"
                        fi
                        break
                    fi
                    print -u2 'Choose a listed number or b.'
                done
                [[ -n $engine || $REPLY == b ]] || return 0
                ;;
        esac
        action=''
        engine=''
    done
}

llm() {
    local action=${1-}
    (( $# )) && shift
    case $action in
        ''|menu) _llm_menu ;;
        -h|--help|help)
            print 'Usage: llm [menu] | up <profile> | use <profile> [opencode args] | down | status'
            local profile
            for profile in "${_LLM_PROFILES[@]}"; do
                printf '  %-8s %s\n' "$profile" "${_LLM_PROFILE_LABELS[$profile]}"
            done
            ;;
        up)     _llm_up "$@" ;;
        use)    _llm_use "$@" ;;
        down)   _llm_down ;;
        status) _llm_status ;;
        *)
            llm --help >&2
            return 2
            ;;
    esac
}

# Older names, kept so existing habits still work.
ollama_tunnel()      { llm up tools; }
ollama_tunnel_stop() { llm down; }
llama_tunnel()       { llm up "${1-qwen4}"; }
llama_tunnel_stop()  { llm down; }
opencode-llama() {
    local engine=qwen4
    case ${1-} in qwen4|muse|tools) engine=$1; shift ;; esac
    llm use "$engine" "$@"
}

timemail() {
  local timing subject
  local -i rc=0

  {
    timing=$( { time "$@" >&3 2>&4; } 2>&1 ) || rc=$?
  } 3>&1 4>&2

  subject="Done (exit $rc): $*"
  local recipient=jabelcastellanosjoo@unm.edu
  subject=${subject//$'\n'/ }
  subject=${subject//$'\r'/ }
  printf 'To: %s\nSubject: %s\n\n%s\n' "$recipient" "$subject" "$timing" |
    msmtp -- "$recipient" || printf 'timemail: email submission failed (exit %d)\n' "$?" >&2
  return "$rc"
}
