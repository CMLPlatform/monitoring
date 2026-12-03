#!/bin/sh
# Exercise the public recipes using only the example environment.
set -eu
d=$(mktemp -d "${TMPDIR:-/tmp}/monitoring-adoption.XXXXXX")
trap 'rm -rf "$d"' EXIT
for file in .env .env.prod infra/terraform.tfstate infra/private.tfvars backups/local.tar.gz example.local.yml; do
    git check-ignore -q --no-index -- "$file"
done
for file in .env.example infra/terraform.tfvars.example; do
    status=0
    git check-ignore -q --no-index -- "$file" || status=$?
    if [ "$status" -ne 1 ]; then
        printf 'expected %s to be visible to Git (check-ignore exit %s)\n' "$file" "$status" >&2
        exit 1
    fi
done

env -u COMPOSE_FILE docker compose --env-file .env.example config --services | sort >"$d/default"
docker compose --env-file .env.example -f compose.yml config --services | sort >"$d/hub"
grep -qx grafana "$d/hub"
cmp "$d/default" "$d/hub"

mkdir "$d/bin" "$d/dashboards"
touch "$d/dashboards/test.json"
cp justfile "$d"
cp -R just "$d/just"
cp .env.example "$d/.env"
cat >"$d/bin/docker" <<'DOCKER'
#!/bin/sh
printf '%s\n' "$*" >>"$EVENTS"
DOCKER
chmod +x "$d/bin/docker"
cp compose.yml compose.tunnel.yml .env.example "$d"
ln -s compose.yml "$d/compose.yaml"
cd "$d"
# An empty index keeps docker-check focused on its Compose step.
env -i HOME="$d" PATH="$PATH" git init --quiet
env -i HOME="$d" PATH="$PATH" COMPOSE_FILE=compose.yml:compose.tunnel.yml just docker-check
printf '\nCOMPOSE_FILE=compose.yml:compose.tunnel.yml\n' >>.env
for recipe in up 'restart grafana'; do
  # Each test calls the public recipe with its normal arguments.
  # shellcheck disable=SC2086
  if env -i HOME="$d" PATH="$d/bin:$PATH" EVENTS="$d/events" just $recipe >output 2>&1; then
    echo "$recipe accepted the example token with the tunnel enabled" >&2
    exit 1
  fi
  grep -q 'OTLP_AUTH_TOKEN is still the local default' output
  test ! -e events
done
# Without the tunnel, the same recipes should reach Compose.
sed '/^COMPOSE_FILE=/d' .env >plain.env
mv plain.env .env
env -i HOME="$d" PATH="$d/bin:$PATH" EVENTS="$d/events" just up
env -i HOME="$d" PATH="$d/bin:$PATH" EVENTS="$d/events" just restart grafana
printf '%s\n' 'compose up -d' 'compose restart grafana' >expected
cmp expected events

