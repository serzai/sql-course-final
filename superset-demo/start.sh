#!/bin/sh
set -eu
cd "$(dirname "$0")"

root="$PWD"
runtime="$root/.runtime"
python="$root/.venv/bin/python"
superset="$root/.venv/bin/superset"

mkdir -p "$runtime"
chmod 700 "$runtime"

pg_bin=/usr/lib/postgresql/17/bin
if [ ! -x "$pg_bin/pg_ctl" ]; then
    pg_bin="$(pg_config --bindir)"
fi
export PGHOST="$runtime" PGPORT=54982 PGDATABASE=postgres
unset PGUSER PGPASSWORD PGSERVICE PGSERVICEFILE PGOPTIONS PGPASSFILE PGHOSTADDR

url=http://127.0.0.1:8088/demo/
if [ -n "${CODESPACE_NAME:-}" ]; then
    url="https://$CODESPACE_NAME-8088.${GITHUB_CODESPACES_PORT_FORWARDING_DOMAIN:-app.github.dev}/demo/"
fi
if "$pg_bin/pg_isready" -q && [ "$(curl -fs --max-time 2 http://127.0.0.1:8088/health || true)" = OK ]; then
    echo "Superset уже запущен. Откройте $url"
    exit 0
fi
if command -v flock >/dev/null; then
    exec 9>"$runtime/start.lock"
    if ! flock -n 9; then
        echo "Superset запускается. Дождитесь загрузки $url"
        exit 0
    fi
fi

if [ ! -x "$superset" ]; then
    python3.12 -m venv "$root/.venv"
    "$python" -m pip install -r requirements.txt
fi

if [ ! -s "$runtime/secret" ]; then
    "$python" -c 'from secrets import token_hex; print(token_hex(48), end="")' > "$runtime/secret"
fi

if [ ! -s "$runtime/postgres/PG_VERSION" ]; then
    "$pg_bin/initdb" -D "$runtime/postgres" --encoding=UTF8 --locale=C --auth-local=peer --auth-host=scram-sha-256 > "$runtime/postgres-init.log"
fi

if ! "$pg_bin/pg_isready" -q; then
    "$pg_bin/pg_ctl" -D "$runtime/postgres" -l "$runtime/postgres.log" -o "-c listen_addresses='' -c timezone=Europe/Moscow -k '$runtime' -p $PGPORT" -w start 9>&-
    trap '"$pg_bin/pg_ctl" -D "$runtime/postgres" -m fast -w stop' EXIT
fi
trap 'exit 130' INT
trap 'exit 143' TERM

if [ -z "$("$pg_bin/psql" -XAt -c "select to_regclass('receipt_analysis.bank_transactions')")" ]; then
    "$pg_bin/psql" -Xq -v ON_ERROR_STOP=1 -f ../schema.sql
fi
if [ -z "$("$pg_bin/psql" -XAt -c "select 1 from receipt_analysis.bank_transactions limit 1")" ]; then
    "$pg_bin/psql" -Xq -v ON_ERROR_STOP=1 -f ../seed.sql > /dev/null
fi

export SUPERSET_HOME="$runtime" SUPERSET_CONFIG_PATH="$root/superset_config.py" FLASK_APP=superset
if ! { "$superset" db upgrade && "$superset" init; } > "$runtime/superset-init.log" 2>&1; then
    tail -n 40 "$runtime/superset-init.log"
    exit 1
fi

"$python" app.py
