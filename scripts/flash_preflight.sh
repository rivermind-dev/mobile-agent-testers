#!/usr/bin/env bash
# Free-only Flash preflight, run in the plan job before any tester starts.
# For a Gemini MODEL this makes exactly one 1-token generateContent call
# (never a metadata GET, never a retry) against the pinned allowlisted model.
# Any non-allowlist model (bare gemini, Pro, paid, or other), missing key,
# 404, 429 (incl. quota limit 0), 401, 403, 503, billing/auth error, network
# failure, or other non-200 aborts the run. The API key comes only from the
# GEMINI_API_KEY secret environment variable and is passed to curl via a
# stdin config file, so it never appears in argv, the URL, or logs.
set -u
model_input="${MODEL:-}"
case "$model_input" in
  gemini|gemini:*)
    model="${model_input#gemini}"
    model="${model#:}"
    case "$model" in
      gemini-3.8-flash|gemini-3.5-flash-lite) ;;
      *)
        echo "flash_preflight: MODEL '$model_input' is not on the free-only Flash allowlist (gemini:gemini-3.8-flash, gemini:gemini-3.5-flash-lite); aborting" >&2
        exit 1
        ;;
    esac
    ;;
  *)
    echo "flash_preflight: MODEL '$model_input' is not a Gemini model; nothing to preflight"
    exit 0
    ;;
esac
if [ -z "${GEMINI_API_KEY:-}" ]; then
  echo "flash_preflight: GEMINI_API_KEY secret is not set; aborting" >&2
  exit 1
fi
body_file=$(mktemp)
trap 'rm -f "$body_file"' EXIT
# Key only via curl config on stdin (-K -); body and URL carry no secret.
http_code=$(printf 'header = "x-goog-api-key: %s"\nheader = "Content-Type: application/json"\n' "$GEMINI_API_KEY" | curl -sS -K - -o "$body_file" -w '%{http_code}' --max-time 60 -X POST "https://generativelanguage.googleapis.com/v1beta/models/${model}:generateContent" --data '{"contents":[{"parts":[{"text":"hi"}]}],"generationConfig":{"maxOutputTokens":1}}')
curl_status=$?
if [ "$curl_status" -ne 0 ]; then
  echo "flash_preflight: network/curl failure (curl exit $curl_status) calling generateContent for $model; aborting, no retry" >&2
  exit 1
fi
if [ "$http_code" != "200" ]; then
  echo "flash_preflight: generateContent for $model returned HTTP $http_code (quota/high-demand/billing/auth/not-found all abort); aborting, no retry" >&2
  exit 1
fi
# Verify the response is JSON without an error and, when the API reports a
# modelVersion, that it is still an allowlisted Flash model.
python3 - "$body_file" "$model" <<'PY'
import json, sys
path, requested = sys.argv[1], sys.argv[2]
try:
    with open(path, encoding="utf-8") as f:
        data = json.load(f)
except Exception:
    print("flash_preflight: generateContent response was not valid JSON; aborting", file=sys.stderr)
    sys.exit(1)
if isinstance(data, dict) and data.get("error"):
    print("flash_preflight: generateContent response contained an error; aborting", file=sys.stderr)
    sys.exit(1)
version = data.get("modelVersion") if isinstance(data, dict) else None
if version is not None:
    base = str(version).split("/")[-1]
    if base not in ("gemini-3.8-flash", "gemini-3.5-flash-lite") and not base.startswith(requested):
        print(f"flash_preflight: modelVersion '{version}' is not allowlisted Flash; aborting", file=sys.stderr)
        sys.exit(1)
print(f"flash_preflight: OK, 1-token generateContent succeeded for {requested}")
PY
