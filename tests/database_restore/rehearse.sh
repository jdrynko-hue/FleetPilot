#!/usr/bin/env bash
set -euo pipefail

case "${1:-single-session}" in
  single-session) container='supabase_db_flotaryx-single-session-qa' ;;
  market-security) container='supabase_db_flotaryx-stage0' ;;
  *) echo 'Unknown disposable Supabase restore fixture' >&2; exit 2 ;;
esac
restored='flotaryx_restore_rehearsal'
script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
archive="$(mktemp)"
trap 'rm -f -- "$archive"' EXIT

image="$(docker inspect --format '{{.Config.Image}}' "$container")"
[[ "$image" =~ (^|/)supabase/postgres:17\. ]]
docker exec -i "$container" psql -X -U postgres -d postgres < "$script_dir/seed.sql"
if [[ "${1:-single-session}" == market-security ]]; then
  docker exec -i "$container" psql -X -U postgres -d postgres < "$script_dir/security-seed.sql"
  read_auth_snapshot() {
    docker exec -i "$container" psql -XqAt -v ON_ERROR_STOP=1 -U postgres -d "$1" \
      < "$script_dir/auth-owner-snapshot.sql"
  }
  source_auth_snapshot="$(read_auth_snapshot postgres)"
  if [[ -z "$source_auth_snapshot" ]]; then
    echo 'Expected one synthetic audit owner with a verified TOTP factor before restore.' >&2
    exit 1
  fi
fi

# Supabase config binds pg_cron to the service database. The rehearsal uses
# the same PostgreSQL instance and its existing cluster-level roles.
docker exec "$container" pg_dump -U postgres --format=custom --exclude-schema=cron --exclude-extension=pg_cron postgres > "$archive"
test -s "$archive"
docker exec "$container" createdb -U postgres --template=template0 "$restored"
docker exec "$container" psql -X -U postgres -d "$restored" -Atc   "SELECT to_regclass('public.companies') IS NULL" | grep -Fxq t
# Preserve managed-schema owners using the disposable instance's superuser.
docker exec -i "$container" pg_restore -U supabase_admin --single-transaction --exit-on-error -d "$restored" < "$archive"
docker exec -i "$container" psql -X -U postgres -d "$restored" < "$script_dir/verify.sql"
if [[ "${1:-single-session}" == market-security ]]; then
  docker exec -i "$container" psql -X -U postgres -d "$restored" < "$script_dir/security-verify.sql"
  if [[ "$(read_auth_snapshot "$restored")" != "$source_auth_snapshot" ]]; then
    echo 'The synthetic Auth owner, verified factor or audit linkage changed after restore.' >&2
    exit 1
  fi
  echo 'PASS: restored synthetic Auth owner, password credential, verified TOTP factor and audit linkage.'
fi
