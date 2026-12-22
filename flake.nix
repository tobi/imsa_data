{
  description = "Endurance racing database (IMSA, WEC, ELMS, Asian Le Mans, Le Mans Cup) built with Ruby and DuckDB";

  nixConfig = {
    extra-substituters = [ "https://tobi-cache.cachix.org" ];
    extra-trusted-public-keys = [
      "tobi-cache.cachix.org-1:i54Mum+xM1UVQI1jqFz7G3SrXfVVTZvzkU+963Yj0tU="
    ];
  };

  inputs = {
    # Pins Ruby and DuckDB. The SQL needs DuckDB 1.x: 2.0 rejects `x -> ...` lambdas.
    nixpkgs.url = "github:NixOS/nixpkgs/e713fda5ec9fad59317d86214b1ee646a11896ea";

    # tracks.jsonl for hermetic builds. `rake db:update` outside Nix still fetches
    # the latest one. Bump the pin with `nix flake update track-atlas`.
    track-atlas = {
      url = "git+https://github.com/tobi/track-atlas?shallow=1";
      flake = false;
    };
  };

  outputs =
    { nixpkgs, track-atlas, ... }:
    let
      lib = nixpkgs.lib;
      # x86_64-darwin is gone from the pinned nixpkgs; `rake` still works there.
      systems = [
        "x86_64-linux"
        "aarch64-linux"
        "aarch64-darwin"
      ];

      forSystem =
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
          runtime = [
            pkgs.ruby
            pkgs.duckdb
            pkgs.which # tests probe for duckdb with `which`
          ];
          staticTools = [
            pkgs.actionlint
            pkgs.jq
            pkgs.just
            pkgs.nixfmt
            pkgs.ruby
            pkgs.shellcheck
          ];

          # Each derivation sees only the files it reads, so that e.g. a README
          # edit does not rebuild the database.
          source =
            fileset:
            lib.fileset.toSource {
              root = ./.;
              inherit fileset;
            };
          withExt = ext: lib.fileset.fileFilter (file: file.hasExt ext) ./.;

          databaseFiles = lib.fileset.unions [
            ./Rakefile
            ./compute_skill.rb
            ./data
            ./lib
            ./lint/check_database.rb
            ./chassis.json
            ./classes.json
            ./driver_aliases.json
            ./tracks.json
            (withExt "sql")
          ];
          unitTestFiles = lib.fileset.unions [
            ./justfile
            ./driver_aliases.json
            (withExt "rb")
            (withExt "sql")
          ];
          databaseTestFiles = lib.fileset.unions [
            databaseFiles
            ./justfile
            (withExt "rb")
          ];
          staticFiles = lib.fileset.unions [
            ./.github
            ./Rakefile
            ./flake.nix
            ./justfile
            (withExt "json")
            (withExt "rb")
            (withExt "sh")
          ];

          run =
            name: src: nativeBuildInputs: script:
            pkgs.runCommand name
              {
                inherit src nativeBuildInputs;
                LANG = "C.UTF-8";
                LC_ALL = "C.UTF-8";
                TZDIR = "${pkgs.tzdata}/share/zoneinfo";
              }
              ''
                export HOME="$TMPDIR"
                cp -r --no-preserve=mode "$src" work
                cd work
                ${script}
              '';

          database = run "imsa-database" (source databaseFiles) runtime ''
            mkdir -p data/track-atlas
            cp ${track-atlas}/tracks.jsonl data/track-atlas/tracks.jsonl
            rake db:update
            cp -r output "$out"
          '';
        in
        {
          packages.default = database;

          checks = {
            default = database;

            static = run "imsa-static-checks" (source staticFiles) staticTools ''
              just check
              touch "$out"
            '';

            unit-tests = run "imsa-unit-tests" (source unitTestFiles) (runtime ++ [ pkgs.just ]) ''
              just test-unit
              touch "$out"
            '';

            database-tests = run "imsa-database-tests" (source databaseTestFiles) (runtime ++ [ pkgs.just ]) ''
              mkdir output
              cp --no-preserve=mode ${database}/imsa.duckdb output/
              just test-database
              touch "$out"
            '';
          };

          # Just enough to start `just ci`; the checks bring their own tools.
          devShells.ci = pkgs.mkShell { packages = [ pkgs.just ]; };

          devShells.default = pkgs.mkShell {
            packages =
              staticTools
              ++ runtime
              ++ [
                pkgs.curl
                pkgs.git
                pkgs.nodejs_22 # pages/ dashboard (`rake dashboard:*`)
                pkgs.python3Packages.huggingface-hub # `hf`, for `rake publish`
                pkgs.secretspec
              ];
            TZDIR = "${pkgs.tzdata}/share/zoneinfo";
            LANG = "C.UTF-8";
            LC_ALL = "C.UTF-8";
          };

          formatter = pkgs.nixfmt;
        };

      perSystem = lib.genAttrs systems forSystem;
      output = name: lib.mapAttrs (_: value: value.${name}) perSystem;
    in
    {
      packages = output "packages";
      checks = output "checks";
      devShells = output "devShells";
      formatter = output "formatter";
    };
}
