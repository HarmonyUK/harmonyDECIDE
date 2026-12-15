#!/usr/bin/env bash
# Harmony's Decidim container entrypoint. With RUN_MIGRATIONS=1 (the app service
# only), it runs the schema and data migrations before the command. It never seeds:
# Decidim's seeds make demo content.
set -euo pipefail
cd /app

if [ "${RUN_MIGRATIONS:-0}" = "1" ]; then
  # db:create and db:migrate, not db:prepare: db:prepare seeds a new database,
  # and Decidim's seeds make demo content.
  echo "[entrypoint] db:create, db:migrate, then data:migrate"
  bundle exec rails db:create
  bundle exec rails db:migrate
  bundle exec rails data:migrate
fi

exec "$@"
