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

## llm

`llm` runs a local model on callisto and connects this Mac to it, through one
SSH connection. Type `llm` to open the numbered menu. Choose **Open OpenCode**
to pick a launch profile and launch in the current directory. The menu also lets you
start an engine, check status, or stop all engines. Enter `b` at the profile
picker to go back or `q` at either prompt to quit. Closing OpenCode returns
you to the menu.

You can also run `~/.config/zsh/scripts/llm` directly from another shell.
Both entry points support the commands below and `--help`.

```zsh
llm use basalt         # start Basalt on callisto and open opencode with it
llm status             # what is connected, running and ready
llm down               # stop every model and close the connection
```

| Command                      | What it does                                                      |
|------------------------------|-------------------------------------------------------------------|
| `llm up <profile>`            | Connect, start the engine, forward its port, wait until it answers |
| `llm use <profile> [args...]` | `llm up`, then run `opencode` with that engine's model             |
| `llm status`                 | Show the connection, each tunnel, and the engines and GPU on callisto |
| `llm down`                   | Stop every engine and close the connection                         |

Four launch profiles use three inference engines.

| Profile | Inference engine | Model                             | Port on the Mac |
|---------|------------------|-----------------------------------|-----------------|
| `qwen4`   | llama.cpp | `llamacpp/qwen4-35b-a3b`          | 8080            |
| `inkling` | llama.cpp | `llamacpp-inkling/inkling-2-mini` | 8081            |
| `basalt`  | Basalt | `basalt/qwen4-basalt`             | 8082            |
| `ollama`  | Ollama | the `ollama/...` models in `opencode.json` | 11435  |

- **You log in once.** The first `llm up` or `llm use` asks for the moons and
  callisto passwords. Switching engines afterwards needs no login, until
  `llm down` or until the connection drops (for example, when the Mac sleeps).
  Then the next `llm up` connects again.
- **One engine at a time.** Callisto's GPU fits only one, so `llm up` stops the
  others first. To switch, just run `llm use <other profile>`.
- **Arguments after the profile go to `opencode`**, for example
  `llm use qwen4 run "Fix the failing test"`, or `llm use inkling ~/src/project`.
- Choose a launch profile with `llm use basalt` or `llm use qwen4`, then select an agent
  or run the same slash command, for example `/reviewdeep paper.pdf`. Every
  configured agent uses the selected engine for that session. Ollama keeps its
  per-agent model choices. Inkling uses its model's default thinking settings.
- `~/.config/opencode/config/engines.json` maps launch profiles to models.
  `config/agents.json` in the same repository owns the shared agent settings.
  After editing the config, run `make -C ~/.config/opencode`.
- `/fixgrammar` sends its editing requests to the selected engine.
  `/transcribe` runs local Whisper. Plain OpenCode uses the generated default
  profile and reaches Callisto’s Ollama through the forward on port 11435.

To load launcher changes in an existing shell, run `source ~/.config/zsh/scripts/util.sh`.

If a server does not start, read its log on callisto (`~/.llama-server.log` or
`~/.basalt-server.log`), or watch it with `ssh callisto tmux attach -t llama`
(or `-t basalt`).

The older commands `ollama_tunnel`, `llama_tunnel`, `opencode-llama` and their
`_stop` versions still work, and now call `llm`.

For the OpenCode side (agents, profiles, per-session settings), see
`~/.config/opencode/README.md`.
