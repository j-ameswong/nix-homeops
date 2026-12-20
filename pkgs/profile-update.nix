{
  lib,
  stdenvNoCC,
  fetchFromGitHub,
  makeWrapper,
  bashNonInteractive,
  git,
  openssh,
  jq,
  python3,
  docker-client,
  tailscale,
  procps,
  coreutils,
  gnused,
  gawk,
}:

# The profile README refresh job from github.com/j-ameswong/j-ameswong. Both
# scripts land in one bin/ dir: homelab-update.sh runs
# "$(dirname "$0")/homelab-stats.sh", and makeWrapper keeps $0 as the wrapper's
# own path. To update, bump rev and hash.
stdenvNoCC.mkDerivation {
  pname = "profile-update";
  version = "0-unstable-2026-12-20";

  src = fetchFromGitHub {
    owner = "j-ameswong";
    repo = "j-ameswong";
    rev = "d781729965beda5506ee8b5f2b9d7cbf4198133b";
    hash = "sha256-35FraS6+hbKQfuAX57vgvstEL84zppc1jHRU1pNQvGI=";
  };

  nativeBuildInputs = [ makeWrapper ];
  dontConfigure = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall

    install -Dm755 scripts/homelab-update.sh scripts/homelab-stats.sh -t $out/bin

    # procps comes before coreutils: the stats script needs procps' `uptime -p`.
    for script in $out/bin/*.sh; do
      substituteInPlace "$script" --replace-fail '#!/usr/bin/env bash' '#!${lib.getExe bashNonInteractive}'
      wrapProgram "$script" --prefix PATH : ${
        lib.makeBinPath [
          git
          openssh
          jq
          python3
          docker-client
          tailscale
          procps
          coreutils
          gnused
          gawk
        ]
      }
    done

    runHook postInstall
  '';

  meta = {
    description = "Refresh the j-ameswong GitHub profile README with homelab stats and push it";
    homepage = "https://github.com/j-ameswong/j-ameswong";
    platforms = lib.platforms.linux;
    mainProgram = "homelab-update.sh";
  };
}
