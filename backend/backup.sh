#!/usr/bin/env bash
# Backup diário do banco do MITHA. Guarda os últimos 14 arquivos.
# Uso manual:  ./backup.sh
# No cron:     30 3 * * * /home/azureuser/projeto-integrador-iv-mitha/backend/backup.sh >> /home/azureuser/backups/backup.log 2>&1
set -euo pipefail

cd "$(dirname "$0")"
DESTINO="${BACKUP_DIR:-$HOME/backups}"
MANTER="${BACKUP_MANTER:-14}"
mkdir -p "$DESTINO"

ARQUIVO="$DESTINO/mitha-$(date +%F_%H%M).sql.gz"
docker compose exec -T db pg_dump -U mitha -d mitha | gzip > "$ARQUIVO"
echo "$(date '+%F %T') backup criado: $ARQUIVO ($(du -h "$ARQUIVO" | cut -f1))"

# Apaga os mais antigos, mantendo os $MANTER mais recentes
ls -1t "$DESTINO"/mitha-*.sql.gz | tail -n +"$((MANTER + 1))" | xargs -r rm --
