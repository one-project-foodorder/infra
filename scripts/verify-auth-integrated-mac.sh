#!/bin/bash
# For the approved FoodOrder integrated project only; never delete volumes or change local DB.
set -euo pipefail
die() { printf 'STOP: %s\n' "$1" >&2; exit 1; }
expect() {
  local expected="$1" label="$2" actual
  shift 2
  actual="$("$@")" || die "$label command failed"
  [[ "$actual" == "$expected" ]] || die "$label mismatch"
}
ROOT="$(cd "$(dirname "$0")/../.." && pwd)" || die "Could not resolve project root"
[[ "$(uname -s)" == Darwin ]] || die "Expected Mac local environment"
[[ -f "$ROOT/backend/.env.auth-local" && -f "$ROOT/infra/.env.auth-integrated" ]] || die "JWT environment file missing"
backend_status="$(git -C "$ROOT/backend" status --porcelain)" || die "Could not check backend Git status"
[[ -z "$backend_status" ]] || die "Backend has uncommitted changes"
git -C "$ROOT/backend" merge-base --is-ancestor d2e88e5 HEAD || die "Unexpected backend revision"
[[ -f "$ROOT/frontend/dist/index.html" ]] || die "Frontend build missing"
# Shell exports must not override the two approved environment files.
unset FOODORDER_JWT_KEY_BASE64 FOODORDER_DB_USER FOODORDER_DB_PASSWORD
cd "$ROOT/infra" || die "Could not enter infra"
compose=(docker compose -p foodorder-integrated --env-file .env --env-file .env.auth-integrated -f compose.yml)
"${compose[@]}" config --quiet || die "Integrated Compose config failed"

# Include stopped containers, and never create a replacement DB or volume implicitly.
id="$("${compose[@]}" ps --all --quiet db)" || die "Could not list integrated DB container"
[[ -n "$id" && "$id" != *$'\n'* && "$id" =~ ^[0-9a-f]{12,64}$ ]] || {
  printf '[Diagnostic] FoodOrder integrated container inventory:\n'
  docker ps -a --filter label=com.docker.compose.project=foodorder-integrated --format '{{.Names}} | {{.Status}}' || true
  die "Expected one existing integrated DB container; no DB was created or changed"
}
expect foodorder-integrated "DB project label" docker inspect --format '{{index .Config.Labels "com.docker.compose.project"}}' "$id"
expect db "DB service label" docker inspect --format '{{index .Config.Labels "com.docker.compose.service"}}' "$id"
expect 0 "DB configured host port bindings" docker inspect --format '{{len .HostConfig.PortBindings}}' "$id"
expect 'volume:foodorder-integrated_db_data' "DB volume mount" docker inspect --format '{{range .Mounts}}{{if eq .Destination "/var/lib/postgresql"}}{{.Type}}:{{.Name}}{{end}}{{end}}' "$id"
expect foodorder-integrated "DB volume project label" docker volume inspect --format '{{index .Labels "com.docker.compose.project"}}' foodorder-integrated_db_data
state="$(docker inspect --format '{{.State.Status}}' "$id")" || die "Could not inspect DB state"
case "$state" in
  running) ;;
  exited|created)
    printf '[Preflight] Start existing verified integrated DB container (no recreate).\n'
    docker start "$id" >/dev/null || die "Existing integrated DB failed to start"
    ;;
  *) die "Integrated DB state is not safely startable: $state" ;;
esac
printf '[Preflight] Wait for the existing integrated DB to become healthy.\n'
for attempt in {1..30}; do
  state="$(docker inspect --format '{{.State.Status}}' "$id")" || die "DB state inspection failed"
  [[ "$state" == running ]] || die "Integrated DB stopped while waiting for health"
  health="$(docker inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' "$id")" || die "DB health inspection failed"
  [[ "$health" != none ]] || die "DB healthcheck missing"
  [[ "$health" != healthy ]] || break
  sleep 2
done
[[ "$health" == healthy ]] || die "Integrated DB healthcheck did not reach healthy"
expect '' "DB actual published ports" docker port "$id"
expect "$id" "Running DB identity" "${compose[@]}" ps -q db
printf '[Preflight] Integrated DB container, private port and volume verified.\n'
dbsql() {
  "${compose[@]}" exec -T db sh -c 'export PGPASSWORD="$POSTGRES_PASSWORD"; exec psql -X -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" "$@"' sh "$@"
}
expect foodorder "Database name" dbsql -Atc 'SELECT current_database()'
has_history="$(dbsql -Atc "SELECT to_regclass('public.flyway_schema_history') IS NOT NULL")" || die "Could not inspect Flyway history"
case "$has_history" in
  t)
    dbsql -c 'SELECT installed_rank,version,description,success FROM public.flyway_schema_history ORDER BY installed_rank;' || die "Could not list Flyway history"
    expect 0 "Existing Flyway history" dbsql -Atc "SELECT count(*) FROM public.flyway_schema_history WHERE NOT success OR version IS NULL OR version NOT IN ('1','2','3','4','5')"
    ;;
  f)
    expect 0 "Public tables without Flyway history" dbsql -Atc "SELECT count(*) FROM pg_tables WHERE schemaname='public'"
    ;;
  *) die "Unexpected Flyway history status" ;;
esac
expect 0 "Unexpected public tables" dbsql -Atc "SELECT count(*) FROM pg_tables WHERE schemaname='public' AND tablename NOT IN ('flyway_schema_history','users','refresh_sessions','refresh_tokens','categories','restaurants','restaurant_owners','addresses','menus','carts','cart_items','orders','order_items','order_status_history','payments','payment_attempts','idempotency_requests','reviews','management_audit_logs')"
printf '[Backup] Save private integrated DB dump outside Git repositories.\n'
umask 077
backup="$(mktemp -d "$ROOT/.foodorder-integrated-backup.XXXXXX")" || die "Could not create backup directory"
"${compose[@]}" exec -T db sh -c 'export PGPASSWORD="$POSTGRES_PASSWORD"; exec pg_dump -Fc -U "$POSTGRES_USER" -d "$POSTGRES_DB"' > "$backup/foodorder-before.dump" || die "Integrated DB backup failed"
[[ -s "$backup/foodorder-before.dump" ]] || die "Integrated backup is empty"
"${compose[@]}" exec -T db pg_restore -l < "$backup/foodorder-before.dump" >/dev/null || die "Backup archive verification failed"
printf 'Backup verified: %s/foodorder-before.dump\n' "$backup"
if [[ -f "$ROOT/backend/build/libs/foodorder-backend.jar" ]]; then
  cp "$ROOT/backend/build/libs/foodorder-backend.jar" "$backup/previous-backend.jar" || die "Could not preserve old JAR"
fi
printf '[Build] Stop only existing integrated web/backend and build Java 21 JAR.\n'
"${compose[@]}" stop web backend || die "Integrated web/backend stop failed"
JAVA_HOME="$(/usr/libexec/java_home -v 21)" || die "Java 21 missing"
export JAVA_HOME
export PATH="$JAVA_HOME/bin:$PATH"
(cd "$ROOT/backend" && ./gradlew bootJar) || die "Backend bootJar failed"
tmp="$(mktemp -d)" || die "Could not create temporary JAR inspection directory"
trap 'rm -rf "$tmp"' EXIT
(cd "$tmp" && "$JAVA_HOME/bin/jar" xf "$ROOT/backend/build/libs/foodorder-backend.jar" BOOT-INF/classes/db/migration) || die "Could not inspect JAR"
for file in "$ROOT"/backend/src/main/resources/db/migration/V*.sql; do
  cmp "$file" "$tmp/BOOT-INF/classes/db/migration/$(basename "$file")" || die "Migration file differs from built JAR"
done
printf '[Start] Backend startup applies pending Flyway versions; DB container/volume not recreated.\n'
"${compose[@]}" up -d --no-deps --force-recreate --wait backend || die "Integrated backend startup failed; backup preserved"
"${compose[@]}" up -d --no-deps --force-recreate --wait web || die "Integrated web startup failed; backup preserved"
expect "$id" "Running DB identity after backend/web update" "${compose[@]}" ps -q db
dbsql -c 'SELECT installed_rank,version,description,success FROM public.flyway_schema_history ORDER BY installed_rank;' || die "Could not list final Flyway history"
expect '1,2,3,4,5' "Applied Flyway versions" dbsql -Atc "SELECT string_agg(version, ',' ORDER BY installed_rank) FROM public.flyway_schema_history WHERE success"
expect 0 "Failed Flyway migrations" dbsql -Atc "SELECT count(*) FROM public.flyway_schema_history WHERE NOT success"
expect 18 "Domain table count" dbsql -Atc "SELECT count(*) FROM pg_tables WHERE schemaname='public' AND tablename <> 'flyway_schema_history'"
expect 189 "Domain column count" dbsql -Atc "SELECT count(*) FROM information_schema.columns WHERE table_schema='public' AND table_name <> 'flyway_schema_history'"
"${compose[@]}" ps || die "Could not show Compose status"
printf '[Smoke] Run real same-origin HTTP authentication flow (synthetic fixture accounts).\n'
python3 "$ROOT/infra/scripts/auth-http-smoke.py" || die "Integrated authentication HTTP smoke failed"
printf '\nIntegrated authentication smoke passed; DB and volume preserved. No commit, push or merge.\n'
