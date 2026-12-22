#!/usr/bin/env bash
# Some dependencies are resolved during the build (for example Gradle plugins).
# Do not retry ordinary compilation, signing or test failures.
set -euo pipefail

log=$(mktemp)
trap 'rm -f "$log"' EXIT
transient='(HTTP(/[.0-9]+)?|status code|statusCode)[ :=]+(408|429|500|502|503|504)|Too Many Requests|Bad Gateway|Service Unavailable|Gateway Timeout'
transient+='|Connection (reset|timed out)|Read timed out|Failed host lookup|Temporary failure in name resolution|Could not resolve host|ETIMEDOUT|ECONNRESET|EAI_AGAIN'

for attempt in 1 2 3; do
  if "$@" 2>&1 | tee "$log"; then
    exit 0
  else
    status=$?
  fi
  if (( attempt == 3 || status >= 128 )) || ! grep -Eiq "$transient" "$log"; then
    exit "$status"
  fi
  delay=$((20 * attempt))
  echo "::warning::Transient download error. Retrying in ${delay}s ($((attempt + 1))/3)."
  sleep "$delay"
done
