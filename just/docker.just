# Lint images, pinned by digest so CI and a laptop run the same tools.
shellcheck := "koalaman/shellcheck:v0.11.0@sha256:61862eba1fcf09a484ebcc6feea46f1782532571a34ed51fedf90dd25f925a8d"
shfmt := "mvdan/shfmt:v3.12.0@sha256:307d265ffd25ce832899ae17c93ed5062fc3375c514bba8f52cbf52792735c4d"

# Stop it and remove the containers, including those of a Compose file dropped from COMPOSE_FILE.
down:
    docker compose down --remove-orphans

# Follow the service logs.
logs:
    docker compose logs -f

# The tracked shell scripts: *.sh, and any file whose first line is an sh, bash, dash or ksh shebang.
_shell-files:
    #!/usr/bin/env bash
    set -euo pipefail
    git ls-files -z | while IFS= read -r -d '' f; do
        [ -f "$f" ] || continue
        # A file marked linguist-vendored in .gitattributes is another project's, in its style.
        case $(git check-attr linguist-vendored -- "$f") in *': set' | *': true') continue ;; esac
        case $f in *.sh) printf '%s\0' "$f"; continue ;; esac
        if head -n1 "$f" | grep -qE '^#!.*/(env +(-S +)?)?(bash|dash|ksh|sh)( |$)'; then printf '%s\0' "$f"; fi
    done

# Needs Docker. The linters run from the pinned images above.

# Validate the core Compose file, then shellcheck and shfmt-check every shell script.
docker-check:
    #!/usr/bin/env bash
    set -euo pipefail
    # Outside a git repo the file list would be empty and the lint would pass.
    git rev-parse --git-dir >/dev/null
    # CI has no .env, and a `${VAR:?}` in a Compose file fails without it: check with the example values.
    docker compose --env-file .env.example -f compose.yml config -q
    files=()
    while IFS= read -r -d '' f; do files+=("$f"); done < <("{{just_executable()}}" --quiet _shell-files)
    if [ ${#files[@]} -gt 0 ]; then
        run=(docker run --rm --user "$(id -u):$(id -g)" -v "$PWD:/src:ro" -w /src)
        "${run[@]}" {{shellcheck}} "${files[@]}"
        "${run[@]}" {{shfmt}} -d -i 2 .github/scripts
    fi

# The template's workflow helpers use two-space indentation.
docker-fmt:
    docker run --rm --user "$(id -u):$(id -g)" -v "$PWD:/src" -w /src {{shfmt}} -w -i 2 .github/scripts
