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

ollama_tunnel() (
    trap 'ssh -nT -o ClearAllForwardings=yes callisto-ollama ollama-stop' EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM

    ssh -T callisto-ollama 'ollama-start && exec sleep infinity'
)
