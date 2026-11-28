#!/bin/sh
# Exercise the public recipes using only the example environment.
set -eu
d=$(mktemp -d "${TMPDIR:-/tmp}/monitoring-adoption.XXXXXX")
trap 'rm -rf "$d"' EXIT
env -u COMPOSE_FILE docker compose --env-file .env.example config --services | sort >"$d/default"
docker compose --env-file .env.example -f compose.yml config --services | sort >"$d/hub"
grep -qx grafana "$d/hub"
cmp "$d/default" "$d/hub"

mkdir "$d/bin" "$d/dashboards"
touch "$d/dashboards/test.json"
cp justfile "$d"
cp -R just "$d/just"
cp .env.example "$d/.env"
mkdir -p "$d/.github/scripts"
cp .github/scripts/release-notes.sh "$d/.github/scripts/"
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

# A repeated release command on the branch must leave its existing cut intact.
env -i HOME="$d" PATH="$PATH" GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.hooksPath \
  GIT_CONFIG_VALUE_0=/dev/null GIT_AUTHOR_NAME=Test GIT_COMMITTER_NAME=Test \
  GIT_AUTHOR_EMAIL=test@example.org GIT_COMMITTER_EMAIL=test@example.org sh -eu <<'RELEASE'
git symbolic-ref HEAD refs/heads/main
cat >CHANGELOG.md <<'CHANGELOG'
## [Unreleased]

- Added a fixture.

## [0.1.0] - 2026-01-01

- Initial version.
CHANGELOG
git add -- CHANGELOG.md
git commit -qm initial -- CHANGELOG.md
git clone -q --bare . origin.git
git remote add origin "$PWD/origin.git"
git switch -qc release-test
just release 0.2.0
cut=$(git rev-parse HEAD)
test "$(grep -Fc '## [0.2.0] - ' CHANGELOG.md)" -eq 1
just release 0.2.0
test "$(git rev-parse HEAD)" = "$cut"
git diff --exit-code "$cut" -- CHANGELOG.md
test -z "$(git tag --list)"
test -z "$(git --git-dir=origin.git tag --list)"
RELEASE
