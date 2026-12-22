# Command runner. Run inside `nix develop` (or let direnv load it).

set shell := ["bash", "-O", "nullglob", "-euo", "pipefail", "-c"]

default: build

# Rebuild output/imsa.duckdb from data/ and open it in the DuckDB shell.
[positional-arguments]
dev *args:
    rake db:update
    duckdb output/imsa.duckdb "$@"

# Hermetic database build via Nix (result/imsa.duckdb and the CSV exports).
build:
    nix build .#default

# Static checks only.
check:
    nixfmt --check flake.nix
    just --fmt --check --unstable
    for f in Rakefile *.rb lib/*.rb lint/*.rb scripts/*.rb; do ruby -c "$f" >/dev/null; done
    for f in *.json data/series.json data/*/*/events.json pages/*.json; do jq empty "$f"; done
    shellcheck --severity=error pages/src/data/*.sh skills/imsa/*.sh .pi/skills/*/*.sh
    actionlint .github/workflows/*.yml

# Runtime tests. Rebuilds output/ from data/; fetches the latest track-atlas.
test: test-unit
    rake db:update
    just test-database

# Every test file that needs no built database.
[private]
test-unit:
    for f in test_*.rb; do [[ $f == test_database.rb ]] || ruby "$f"; done

# Tests and data lints against output/imsa.duckdb.
[private]
test-database:
    ruby test_database.rb
    ruby lint/check_data_quality.rb
    ruby lint/check_drivers.rb

# Full local pre-push gate.
verify: check test

# Everything CI runs.
ci: verify
    nix flake check --keep-going --print-build-logs
    just build

# Format sources in place.
format:
    nixfmt flake.nix
    just --fmt --unstable

# Add missing flake inputs to flake.lock (`nix flake update <input>` bumps one).
lock:
    nix flake lock
