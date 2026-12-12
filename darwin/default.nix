{
  config,
  pkgs,
  ...
}:
let
  package = pkgs.callPackage ./package.nix { };
  username = config.system.primaryUser;
  binDir = "/Users/${username}/.local/bin";
  binPath = "${binDir}/mouse-gesture";
  stampPath = "${binDir}/.mouse-gesture.src";
  label = "com.suzuuuuu09.mouse-gesture";
  logPath = "/Users/${username}/Library/Logs/mouse-gesture.log";
in
{
  launchd.user.agents.mouseGesture = {
    serviceConfig = {
      Label = label;
      ProgramArguments = [ binPath ];
      RunAtLoad = true;
      KeepAlive.SuccessfulExit = false;
      ThrottleInterval = 10;
      StandardOutPath = logPath;
      StandardErrorPath = logPath;
    };
  };

  # The stamp is the source store path, not the package path: an ad-hoc
  # signed binary loses its Accessibility permission whenever the binary
  # changes, so a nixpkgs bump alone must not reinstall it.
  system.activationScripts.postActivation.text = ''
    if [ ! -x "${binPath}" ] || [ "$(cat "${stampPath}" 2>/dev/null || true)" != "${package.src}" ]; then
      mkdir -p "${binDir}"
      chown ${username}:staff "${binDir}"
      (
        set -e
        tmpDir="$(mktemp -d "${binDir}/.mouse-gesture.build.XXXXXX")"
        trap 'rm -rf "$tmpDir"' EXIT
        tmpPath="$tmpDir/mouse-gesture"
        cp "${package}/bin/mouse-gesture" "$tmpPath"
        chmod 755 "$tmpPath"
        /usr/bin/codesign --force --sign - --identifier "${label}" "$tmpPath"
        chown ${username}:staff "$tmpPath"
        mv -f "$tmpPath" "${binPath}"
      )
      printf '%s\n' "${package.src}" > "${stampPath}"
      chown ${username}:staff "${stampPath}"
      uid="$(id -u ${username})"
      /bin/launchctl kickstart -k "gui/$uid/${label}" 2>/dev/null || true
      echo "mouse-gesture installed and restarted at ${binPath}"
    fi
  '';
}
