# One release binary, as published: solidping-<target>.gz or sp-<target>.gz,
# checked against the hash of nix/sources.json. The binaries are static
# (CGO_ENABLED=0), so they run as they are, on NixOS too.
{
  lib,
  stdenvNoCC,
  fetchurl,
  sources,
  binary,
  pname,
  description,
  target,
}:

stdenvNoCC.mkDerivation {
  inherit pname;
  inherit (sources) version;

  src = fetchurl {
    url = "https://github.com/fclairamb/solidping/releases/download/v${sources.version}/${binary}-${target}.gz";
    hash = sources.${binary}.${target};
  };

  dontUnpack = true;
  dontConfigure = true;
  dontBuild = true;
  dontStrip = true;

  installPhase = ''
    runHook preInstall
    mkdir -p $out/bin
    gunzip -c $src > $out/bin/${binary}
    chmod 755 $out/bin/${binary}
    runHook postInstall
  '';

  doInstallCheck = true;
  installCheckPhase = ''
    $out/bin/${binary} --version
  '';

  meta = {
    inherit description;
    homepage = "https://solidping.io";
    changelog = "https://github.com/fclairamb/solidping/releases/tag/v${sources.version}";
    license = lib.licenses.agpl3Only;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    mainProgram = binary;
    platforms = [
      "x86_64-linux"
      "aarch64-linux"
      "riscv64-linux"
      "x86_64-darwin"
      "aarch64-darwin"
    ];
  };
}
