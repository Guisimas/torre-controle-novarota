#!/usr/bin/env bash
# Concede ao service principal do app torre-novarota a leitura da gold e da silver.
#
# O app lê o client id do próprio service principal com `databricks apps get` e recebe, no catálogo
# lakehouse_novarota, USE CATALOG, e nos schemas gold e silver, USE SCHEMA e SELECT. Os GRANTs rodam
# no SQL warehouse pela Statement Execution API.
#
# Uso:
#   scripts/conceder-acesso.sh [profile] [warehouse_id]
#   PROFILE=... WAREHOUSE_ID=... scripts/conceder-acesso.sh
set -euo pipefail
# No Git Bash do Windows, evita que /api/... vire um caminho de arquivo.
export MSYS_NO_PATHCONV=1

PROFILE="${1:-${PROFILE:-DEFAULT}}"
WAREHOUSE_ID="${2:-${WAREHOUSE_ID:-c7d59a6e2b3b3672}}"
APP="${APP:-torre-novarota}"
CATALOGO="lakehouse_novarota"

CLIENT_ID="$(databricks apps get "$APP" --profile "$PROFILE" -o json 2>/dev/null \
  | python -c 'import json,sys; print(json.load(sys.stdin)["service_principal_client_id"])')"

if [ -z "$CLIENT_ID" ]; then
  echo "Não encontrei o service principal do app $APP. Faça antes o bundle deploy do app." >&2
  exit 1
fi
echo "service principal do app $APP: $CLIENT_ID"

executar() {
  local sql="$1"
  local corpo
  corpo="$(python -c 'import json,sys; print(json.dumps({"warehouse_id": sys.argv[1], "statement": sys.argv[2], "wait_timeout": "30s"}))' "$WAREHOUSE_ID" "$sql")"
  local estado
  estado="$(databricks api post /api/2.0/sql/statements --profile "$PROFILE" --json "$corpo" \
    | python -c 'import json,sys; d=json.load(sys.stdin); s=d.get("status",{}); print(s.get("state"), (s.get("error") or {}).get("message",""))')"
  echo "  $estado · $sql"
  case "$estado" in SUCCEEDED*) ;; *) return 1 ;; esac
}

executar "GRANT USE CATALOG ON CATALOG $CATALOGO TO \`$CLIENT_ID\`"
for schema in gold silver; do
  executar "GRANT USE SCHEMA ON SCHEMA $CATALOGO.$schema TO \`$CLIENT_ID\`"
  executar "GRANT SELECT ON SCHEMA $CATALOGO.$schema TO \`$CLIENT_ID\`"
done
echo "acesso concedido"
