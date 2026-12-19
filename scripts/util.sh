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
