#zmodload zsh/zprof 

source $HOME/.config/zsh/prompt.sh
source $HOME/.config/zsh/export.sh
source $HOME/.config/zsh/aliases.sh
source $HOME/.config/zsh/init.sh

#zprof

eval "$(~/.local/scripts/sioyek-session.sh completion zsh)"

# Local LLM stack (oMLX + pi + Qwen) on external drive
if [ -f /Volumes/Extreme/ai/env.sh ]; then source /Volumes/Extreme/ai/env.sh; fi
