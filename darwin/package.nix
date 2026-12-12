{
  lib,
  swift,
  swiftPackages,
}:
swiftPackages.stdenv.mkDerivation {
  pname = "mouse-gesture";
  version = "0.1.0";

  src = ./mouse-gesture.swift;
  dontUnpack = true;

  nativeBuildInputs = [ swift ];

  buildPhase = ''
    runHook preBuild
    swiftc -O "$src" -o mouse-gesture
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    mkdir -p "$out/bin"
    install -m 0755 mouse-gesture "$out/bin/mouse-gesture"
    runHook postInstall
  '';

  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck

    binary="$out/bin/mouse-gesture"

    expectExit1() {
      path="$1"
      status=0
      "$binary" --check-config "$path" || status=$?
      if [ "$status" -ne 1 ]; then
        echo "mouse-gesture --check-config $path: expected exit 1, got $status" >&2
        exit 1
      fi
    }

    "$binary" --check-config ${../config.example.json}

    emptyConfig="$(mktemp)"
    printf '{}\n' > "$emptyConfig"
    "$binary" --check-config "$emptyConfig"

    malformedConfig="$(mktemp)"
    printf '{\n' > "$malformedConfig"
    expectExit1 "$malformedConfig"

    unknownActionConfig="$(mktemp)"
    printf '%s\n' '{"gestures":{"L":{"action":"noSuchAction","label":"戻る"}}}' > "$unknownActionConfig"
    expectExit1 "$unknownActionConfig"

    duplicateDirectionConfig="$(mktemp)"
    printf '%s\n' '{"gestures":{"LL":{"action":"back","label":"戻る"}}}' > "$duplicateDirectionConfig"
    expectExit1 "$duplicateDirectionConfig"

    missingDir="$(mktemp -d)"
    expectExit1 "$missingDir/does-not-exist.json"

    runHook postInstallCheck
  '';

  meta = {
    description = "Mouse gesture tool for browsers on macOS";
    mainProgram = "mouse-gesture";
    platforms = lib.platforms.darwin;
  };
}
