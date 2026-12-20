{
  lib,
  buildNpmPackage,
  fetchFromGitHub,
  makeWrapper,
  nodejs_24,
  python3,
}:

# ============================================================================
# SNAKEUP API
# The Express server from j-ameswong/uxhack (server/). Its one native module,
# better-sqlite3, is compiled from source against nodejs_24 in the sandbox:
# npm_config_build_from_source makes its prebuild-install step skip the
# prebuilt-binary download and fall back to node-gyp. To update, bump rev and
# hash, then npmDepsHash.
# ============================================================================

buildNpmPackage (finalAttrs: {
  pname = "snakeup";
  version = "1.0.0-unstable-2026-12-20";

  src = fetchFromGitHub {
    owner = "j-ameswong";
    repo = "uxhack";
    rev = "561d83b3ae50ed9129bb3eff57e9e2dab17bbab7";
    hash = "sha256-0zdVd5NlG0n9j7yjFaN0yT6HlPIbgG1Y1f36wiqFDNU=";
  };

  sourceRoot = "${finalAttrs.src.name}/server";

  npmDepsHash = "sha256-aTC/KIf8zAltD9/DlnpyD175N+xO9zJ7MOvmdTEnTLU=";

  nodejs = nodejs_24;

  nativeBuildInputs = [
    makeWrapper
    python3
  ];

  env.npm_config_build_from_source = "true";

  # The "build" script is `npm rebuild better-sqlite3`, which npmConfigHook
  # already does for every package with an install script.
  dontNpmBuild = true;

  # Keep only the compiled addon from the node-gyp tree. The rest (Makefiles,
  # config.gypi, object files, the SQLite amalgamation) references python3,
  # the Node source and the npm cache, and would pull them into the closure.
  postInstall = ''
    sqlite=$out/lib/node_modules/snekup-server/node_modules/better-sqlite3
    mv $sqlite/build/Release/better_sqlite3.node .
    rm -r $sqlite/build $sqlite/deps $sqlite/src $sqlite/binding.gyp
    install -Dm555 better_sqlite3.node $sqlite/build/Release/better_sqlite3.node

    makeWrapper ${finalAttrs.nodejs}/bin/node $out/bin/snakeup \
      --add-flags $out/lib/node_modules/snekup-server/index.js
  '';

  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck
    (cd $out/lib/node_modules/snekup-server \
      && ${finalAttrs.nodejs}/bin/node -e \
        "const db = require('better-sqlite3')(':memory:'); console.log('sqlite', db.prepare('select sqlite_version() v').get().v)")
    runHook postInstallCheck
  '';

  passthru.nodejs = finalAttrs.nodejs;

  meta = {
    description = "SnakeUp leaderboard API";
    homepage = "https://github.com/j-ameswong/uxhack";
    mainProgram = "snakeup";
    platforms = lib.platforms.linux;
  };
})
