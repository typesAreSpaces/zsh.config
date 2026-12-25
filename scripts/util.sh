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

ollama_tunnel() {
    local host=callisto-ollama
    local sock="$HOME/.ssh/cm-ollama-%C"

    # Authenticate in the foreground so the password prompt can read the
    # terminal; -f backgrounds the master (which holds the LocalForward)
    # only after login succeeds.
    ssh -fNM -S "$sock" "$host" || return

    # Background jobs can't read the tty, so everything here reuses the
    # already-authenticated master connection instead of prompting again.
    (
        # BatchMode: if the master is already gone, fail instead of trying
        # to prompt for a password from the background (which hangs).
        trap "ssh -nT -S '$sock' -o ClearAllForwardings=yes -o BatchMode=yes $host ollama-stop 2>/dev/null; ssh -S '$sock' -O exit $host 2>/dev/null" EXIT
        trap 'exit 130' INT
        trap 'exit 143' TERM

        ssh -nT -S "$sock" -o ClearAllForwardings=yes "$host" 'ollama-start && exec sleep infinity'
    ) &
    printf 'Started Ollama tunnel background job (PID %s). Stop with ollama_tunnel_stop.\n' "$!"
}

ollama_tunnel_stop() {
    local host=callisto-ollama
    local sock="$HOME/.ssh/cm-ollama-%C"

    # Stop ollama while the master connection still exists, then close the
    # master; that ends the background session and lets its job exit.
    ssh -nT -S "$sock" -o ClearAllForwardings=yes -o BatchMode=yes "$host" ollama-stop
    ssh -S "$sock" -O exit "$host"
}

llama_tunnel() {
    _open_llama_tunnel start "$@"
}

llama_tunnel_stop() {
    _open_llama_tunnel stop "$@"
}

_open_llama_tunnel() {
    local action=$1 model=${2-qwen4} host=callisto port sock forward
    case "$model" in
        qwen4)   port=8080 ;;
        inkling) port=8081 ;;
        *)       port='' ;;
    esac
    if [[ -z $port || $# -gt 2 ]]; then
        local command=llama_tunnel
        [[ $action == stop ]] && command=llama_tunnel_stop
        printf 'Usage: %s [qwen4|inkling]\n' "$command" >&2
        return 2
    fi

    sock="$HOME/.ssh/cm-open-llama-$port-%C"
    if [[ $action == stop ]]; then
        ssh -S "$sock" -O exit "$host"
        return $?
    fi

    forward="127.0.0.1:$port:127.0.0.1:$port"
    if ! ssh -S "$sock" -O check "$host" >/dev/null 2>&1; then
        ssh -fNM -S "$sock" -o ExitOnForwardFailure=yes -L "$forward" "$host" || return
    fi

    printf 'Llama tunnel for %s is open on 127.0.0.1:%s. Stop with llama_tunnel_stop %s.\n' "$model" "$port" "$model"
}

opencode-llama() {
    local model=qwen4 port=8080 id=llamacpp/qwen4-35b-a3b
    case ${1-} in
        qwen4) shift ;;
        inkling)
            model=inkling
            port=8081
            id=llamacpp-inkling/inkling-2-mini
            shift
            ;;
    esac

    local sock="$HOME/.ssh/cm-open-llama-$port-%C"
    if ! ssh -S "$sock" -O check callisto >/dev/null 2>&1; then
        printf 'Run llama_tunnel %s first.\n' "$model" >&2
        return 1
    fi

    local health="http://127.0.0.1:$port/health"
    if ! curl -fs --max-time 2 "$health" >/dev/null; then
        ssh -nT -S "$sock" -o BatchMode=yes -o ClearAllForwardings=yes callisto \
            "~/.local/bin/llama-start $model" || return
        local -i deadline=$((SECONDS + 120))
        until curl -fs --max-time 2 "$health" >/dev/null; do
            if (( SECONDS >= deadline )); then
                printf '%s did not become ready. See ~/.llama-server.log on callisto.\n' "$model" >&2
                return 1
            fi
            sleep 1 || return
        done
    fi

    OPENCODE_CONFIG_CONTENT="{\"model\":\"$id\",\"small_model\":\"$id\"}" opencode "$@"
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
