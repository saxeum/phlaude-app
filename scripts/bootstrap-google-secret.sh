#!/usr/bin/env bash
#
# Put the Google OAuth client secret into Secrets Manager, from the existing
# zuchat config. Terraform creates the secret (with a placeholder it then leaves
# alone); this fills in the real value, the same way zuchat's bootstrap script
# does, so the secret never touches the repo or tfstate.
#
#   scripts/bootstrap-google-secret.sh
#
# Requires AWS credentials with secretsmanager:PutSecretValue on that secret.
set -euo pipefail

REGION="${AWS_REGION:-ap-southeast-2}"
PROJECT="${PROJECT:-phlaude-app}"
OAUTH_JSON="${GOOGLE_OAUTH_JSON:-$HOME/.config/zuchat/google-oauth.json}"

[ -r "$OAUTH_JSON" ] || { echo "error: missing $OAUTH_JSON" >&2; exit 1; }

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
umask 077

# Extract the client secret to a file so the CLI reads it with file:// rather
# than exposing it in argv, and never prints it.
python3 - "$OAUTH_JSON" "$work/secret" <<'PY'
import json, sys
data = json.load(open(sys.argv[1]))
web = data.get("web") or data.get("installed") or data
secret = web.get("client_secret", "")
if not secret:
    raise SystemExit("no client_secret in the OAuth JSON")
open(sys.argv[2], "w").write(secret)
PY

SECRET_ID="${PROJECT}/google-oauth-client-secret"
aws secretsmanager put-secret-value \
  --region "$REGION" \
  --secret-id "$SECRET_ID" \
  --secret-string "file://$work/secret" >/dev/null

echo "updated $SECRET_ID in $REGION"
