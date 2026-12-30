# shellcheck shell=bash
# Sourced by scripts/*/run_agent.sh. When the llm_base_url input is set, Claude
# Code talks to that Anthropic-compatible API (OpenRouter, DeepSeek, Kimi, GLM,
# MiniMax, Qwen...) with the LLM_API_KEY secret instead of Claude, and MODEL is
# the provider's model name. Nothing changes when LLM_BASE_URL is empty.
# Results depend on how well that model reads screenshots and reasons:
# see docs/cheaper-models.md.
# Spend less with any model (docs/cheaper-models.md, "Where the money goes"):
# - an agent's turns come seconds apart, so the 5-minute prompt cache is enough;
#   the 1-hour one costs 2x the input price to write, the 5-minute one 1.25x
# - each request carries only the built-in tools the agents may use (AGENT_TOOLS),
#   not the dozen others Claude Code would describe on every turn
# - each request carries our own short system prompt (SYSTEM_PROMPT.md), not the
#   one Claude Code writes for coding work: the brief holds the mission
export FORCE_PROMPT_CACHING_5M="${FORCE_PROMPT_CACHING_5M:-1}"
AGENT_TOOLS="${AGENT_TOOLS:-Bash,Read,Write,Edit}"
# shellcheck disable=SC2034  # read by the scripts that source this file, not used here
AGENT_SYSTEM_PROMPT=$(cat "$(dirname "${BASH_SOURCE[0]}")/../SYSTEM_PROMPT.md") \
  || { echo "SYSTEM_PROMPT.md is missing next to scripts/" >&2; return 1; }
# MAX_BUDGET_USD: Claude Code stops an agent that has spent this much. A tester costs $0.13 to $0.56
# (docs/runs/), so 3 only stops one that went wrong. 0: no limit. With llm_base_url there is no default,
# as Claude Code does not know the provider's prices. Codex and Gemini CLI report no cost: LOOP_LIMIT
# and the 400 turns still stop them.
AGENT_BUDGET=${MAX_BUDGET_USD:-}
if [ -z "$AGENT_BUDGET" ] && [ -z "${LLM_BASE_URL:-}" ]; then
  AGENT_BUDGET=3
  # The demo app has two screens: a first run, or a run that scores the testers, must stay cheap
  case "${APP_ID:-} ${MODEL:-sonnet}" in "com.example.tinytodo sonnet"|"com.example.tinytodo haiku") AGENT_BUDGET=0.50 ;; esac
fi
case "$AGENT_BUDGET" in
  *[!0-9.]* | *.*.* | .) echo "MAX_BUDGET_USD must be an amount in dollars, like 2 or 0.50" >&2; return 1 ;;
esac
# shellcheck disable=SC2034  # read by the scripts that source this file
case "$AGENT_BUDGET" in *[1-9]*) BUDGET_ARGS="--max-budget-usd $AGENT_BUDGET" ;; *) BUDGET_ARGS="" ;; esac
# MODEL codex[:<model>] runs the agent with the Muse on your ChatGPT plan instead of
# Claude Code: the codex_auth secret, or OPENAI_API_KEY, is the login (docs/codex.md).
# MODEL gemini:<model> runs scripts/gemini_agent.py on the free Gemini API instead:
# the GEMINI_API_KEY secret is the key (docs/gemini.md). Free-only allowlist:
# only gemini-3.8-flash and gemini-3.5-flash-lite may run. Bare "gemini", any Pro
# model, and every other (paid or otherwise) model fail closed.
AGENT_BACKEND=claude
case "${MODEL:-sonnet}" in
  codex|codex:*)
    AGENT_BACKEND=codex
    export CODEX_MODEL="${MODEL#codex}" CODEX_MODEL="${CODEX_MODEL#:}"
    ;;
  gemini:*)
    _gemini_model="${MODEL#gemini:}"
    case "$_gemini_model" in
      gemini-3.8-flash|gemini-3.5-flash-lite) ;;
      *) echo "Gemini model '$_gemini_model' is not on the free-only Flash allowlist (gemini-3.8-flash, gemini-3.5-flash-lite); refusing" >&2; return 1 ;;
    esac
    if [ -z "${GEMINI_API_KEY:-}" ]; then echo "MODEL is $MODEL but the GEMINI_API_KEY secret is not set (docs/gemini.md)" >&2; return 1; fi
    AGENT_BACKEND=gemini
    export GEMINI_MODEL="$_gemini_model"
    ;;
  gemini)
    echo "Bare MODEL 'gemini' is not allowed; pin an allowlisted Flash model, e.g. gemini:gemini-3.8-flash" >&2; return 1
    ;;
esac
export AGENT_BACKEND
# For the Gemini backend the bare model name is what the API takes; gemini_agent.py
# reads GEMINI_MODEL, and report.py records MODEL as given.
if [ -z "${LLM_BASE_URL:-}" ] && [ "$AGENT_BACKEND" = claude ]; then
  : # Claude subscription (or ANTHROPIC_API_KEY): nothing to set
elif [ -z "${LLM_BASE_URL:-}" ]; then
  : # Codex / Gemini carry their own login, set up above
else
  if [ -z "${LLM_API_KEY:-}" ]; then echo "llm_base_url is set but the LLM_API_KEY secret is not" >&2; return 1; fi
  export ANTHROPIC_BASE_URL="$LLM_BASE_URL" ANTHROPIC_AUTH_TOKEN="$LLM_API_KEY"
  # Claude Code needs an API key variable set to use a third-party endpoint
  export ANTHROPIC_API_KEY="$LLM_API_KEY"
  # The endpoint may not know Claude's model names: pin every tier to MODEL
  export ANTHROPIC_MODEL="${MODEL:-sonnet}" ANTHROPIC_SMALL_FAST_MODEL="${MODEL:-sonnet}"
  export ANTHROPIC_DEFAULT_SONNET_MODEL="${MODEL:-sonnet}" ANTHROPIC_DEFAULT_HAIKU_MODEL="${MODEL:-sonnet}"
  export ANTHROPIC_DEFAULT_OPUS_MODEL="${MODEL:-sonnet}"
  # Claude Code 2.x: skip the login / onboarding flow for headless runs
  export CLAUDE_CODE_SKIP_ONBOARDING=1
fi
