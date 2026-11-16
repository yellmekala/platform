#!/usr/bin/env bash
# S-2: service identity reaches the EKA edge and keeps owner isolation between two tenant clients.
# Tenant A uploads a synthetic text; tenant B must get no hit for its exact text and 404 for its id.
set -euo pipefail
cd "$(dirname "$0")/../.."
set -a; . ./.env; set +a
. scripts/spikes/lib.sh

EA=$(token a aud-eka-api); EB=$(token b aud-eka-api)
MARK="zebra-quartz-$(date +%s)"
# Repo-relative path: a Windows curl cannot open Git Bash /tmp paths.
TMP=".spike-tmp"; mkdir -p "$TMP"; F="$TMP/procedure-$MARK.md"
printf '# Synthetic reconciliation procedure\n\nStep 1: when the marker %s appears, compare ledger and external amounts.\nStep 2: route material variance to L2.\n' "$MARK" > "$F"

echo "me as tenant-a: $(curl -s "$EKA_EDGE/api/v1/me" -H "Authorization: Bearer $EA")"
echo "me as tenant-b: $(curl -s "$EKA_EDGE/api/v1/me" -H "Authorization: Bearer $EB")"

R=$(curl -s -w '\n%{http_code}' "$EKA_EDGE/api/v1/documents" -H "Authorization: Bearer $EA" -F "file=@$F;type=text/markdown")
echo "upload as tenant-a: HTTP $(echo "$R" | tail -1)  (expect 202)"
DOC=$(echo "$R" | head -1 | python -c "import sys,json; print(json.load(sys.stdin)['id'])")
for _ in $(seq 1 60); do
  ST=$(curl -s "$EKA_EDGE/api/v1/documents/$DOC" -H "Authorization: Bearer $EA" | python -c "import sys,json; print(json.load(sys.stdin)['status'])")
  [ "$ST" = ready ] || [ "$ST" = failed ] && break; sleep 2
done
echo "ingestion status after poll: $ST  (expect ready)"

hits() { curl -s "$EKA_EDGE/api/v1/search" -H "Authorization: Bearer $1" -H "Content-Type: application/json" \
  -d "{\"query\":\"marker $MARK compare ledger and external amounts\",\"top_k\":5}" |
  python -c "import sys,json; r=json.load(sys.stdin)['results']; print(len(r), [x['filename'] for x in r])"; }
echo "search as tenant-a: $(hits "$EA")  (expect >=1 hit with the file)"
echo "search as tenant-b: $(hits "$EB")  (expect 0 hits)"
echo "GET tenant-a doc id as tenant-b: $(code "$EKA_EDGE/api/v1/documents/$DOC" -H "Authorization: Bearer $EA" -o /dev/null) / $(code "$EKA_EDGE/api/v1/documents/$DOC" -H "Authorization: Bearer $EB")  (expect 200 / 404)"
echo "DELETE tenant-a doc as tenant-b: $(code -X DELETE "$EKA_EDGE/api/v1/documents/$DOC" -H "Authorization: Bearer $EB")  (expect 404)"
echo "list as tenant-b contains the doc: $(curl -s "$EKA_EDGE/api/v1/documents" -H "Authorization: Bearer $EB" | python -c "import sys,json; print(any(d['id']=='$DOC' for d in json.load(sys.stdin)['items']))")  (expect False)"
echo "cleanup: DELETE as tenant-a: $(code -X DELETE "$EKA_EDGE/api/v1/documents/$DOC" -H "Authorization: Bearer $EA")  (expect 204)"
rm -rf "$TMP"
