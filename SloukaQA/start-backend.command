#!/bin/sh
set -eu
cd "$(dirname "$0")"
if [ ! -f "${SLOUKA_BACKEND_DIR:-../../backend}/uv.lock" ]; then
    echo "Set SLOUKA_BACKEND_DIR to your Slouka backend checkout, or place it beside the ios directory." >&2
    exit 1
fi
config_dir="${XDG_CONFIG_HOME:-$HOME/.config}/sloukaqa"
mkdir -p "$config_dir"
env_file="$config_dir/backend.env"
if [ ! -f "$env_file" ]; then
    (umask 077
     temp_env=$(mktemp "$config_dir/backend.XXXXXX")
     trap 'rm -f "$temp_env"' EXIT
     for key in QA_DB_PASSWORD QA_JWT_SECRET QA_CONFIRMATION_SECRET; do
         printf '%s=%s\n' "$key" "$(openssl rand -hex 32)"
     done > "$temp_env"
     ln "$temp_env" "$env_file" || test -f "$env_file")
fi
docker compose --env-file "$env_file" build api
if ! docker compose --env-file "$env_file" up -d; then
    docker compose --env-file "$env_file" logs migrate >&2
    exit 1
fi
docker compose --env-file "$env_file" logs migrate
printf '%s\n' 'QA API: http://localhost:18765/api/v1/docs' 'Test inbox: http://localhost:18766/'
