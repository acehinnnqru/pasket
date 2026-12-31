#!/bin/bash
# Sourced by the two manual distribution jobs after their runner checks.
bundle_id=com.acehinnnqru.pasket
profile_paths=()

install_profile() {
  local profile_directory profile_path
  # Xcode 16+ and the legacy search location. Never replace a runner's profile.
  for profile_directory in "$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles" "$HOME/Library/MobileDevice/Provisioning Profiles"; do
    mkdir -p "$profile_directory"
    profile_path="$profile_directory/$profile_uuid.provisionprofile"
    if [[ -L "$profile_path" ]]; then
      return 1
    elif [[ -f "$profile_path" ]] && cmp -s "$work_directory/profile.provisionprofile" "$profile_path"; then
      continue
    elif [[ -e "$profile_path" ]]; then
      return 1
    fi
    profile_paths+=("$profile_path")
    cp "$work_directory/profile.provisionprofile" "$profile_path"
  done
}

prepare_profile() {
  local channel="$1" secret="$2" identity="$3"
  shift 3
  printf '%s' "${!secret}" | base64 --decode > "$work_directory/profile.provisionprofile"
  unset "$secret"
  security cms -D -i "$work_directory/profile.provisionprofile" > "$work_directory/profile.plist"
  profile_uuid="$(python3 -B .github/scripts/provisioning.py "$channel" "$work_directory/profile.plist" \
    "$APPLE_TEAM_ID" "$bundle_id" "$identity" "$@")"
  install_profile
}

verify_profile() {
  cmp -s "$work_directory/profile.provisionprofile" "$app_path/Contents/embedded.provisionprofile"
  python3 -B .github/scripts/provisioning.py verify "$work_directory/profile.plist" \
    "$bundle_id" "$work_directory/signed.plist"
}

cleanup_profiles() {
  local profile_path failed=0
  # macOS Bash 3.2 treats an empty array expansion as unset under nounset.
  if [[ ${#profile_paths[@]} -gt 0 ]]; then
    for profile_path in "${profile_paths[@]}"; do
      rm -f "$profile_path" || failed=1
    done
  fi
  return "$failed"
}
