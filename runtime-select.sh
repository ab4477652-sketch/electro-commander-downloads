#!/usr/bin/env bash
# Shared manifest selector for Linux and macOS installers.
ecs_manifest_match() {
  local manifest="$1" runtime="$2" target="$3"
  awk -v want_runtime="$runtime" -v want_target="$target" '
    /^[[:space:]]*{/ { r=t=a=h="" }
    /"runtime"[[:space:]]*:/ { r=$2; gsub(/[",]/,"",r) }
    /"target"[[:space:]]*:/  { t=$2; gsub(/[",]/,"",t) }
    /"asset"[[:space:]]*:/   { a=$2; gsub(/[",]/,"",a) }
    /"sha256"[[:space:]]*:/  { h=$2; gsub(/[",]/,"",h) }
    /^[[:space:]]*}/ { if (r==want_runtime && t==want_target && a!="" && h!="") { print a "\t" h; exit } }
  ' "$manifest"
}

ecs_runtime_target() {
  local runtime="$1" os="$2" arch="$3"
  case "$runtime" in
    go) case "$arch" in x64) echo "$os-amd64" ;; arm64) echo "$os-arm64" ;; arm) echo "$os-arm" ;; esac ;;
    rust)
      if [[ "$os" == linux && "$arch" == x64 ]]; then echo linux-x64
      elif [[ "$os" == darwin && "$arch" == arm64 ]]; then echo macos-arm64
      elif [[ "$os" == windows && "$arch" == x64 ]]; then echo windows-x64
      fi ;;
    dotnet)
      case "$os-$arch" in
        linux-x64) echo linux-x64 ;; linux-arm64) echo linux-arm64 ;;
        darwin-x64) echo osx-x64 ;; darwin-arm64) echo osx-arm64 ;;
        windows-x64) echo win-x64 ;; windows-arm64) echo win-arm64 ;;
      esac ;;
    node|python) echo any ;;
    java) if [[ "$os" == linux && "$arch" == x64 ]]; then echo jvm; fi ;;
  esac
}

ecs_select_package() {
  local manifest="$1" os="$2" arch="$3" requested="${4:-auto}" runtime target match
  local candidates=()
  if [[ "$requested" == auto ]]; then
    if [[ "$os" == android ]]; then candidates=(python)
    else candidates=(go rust dotnet node python java)
    fi
  else
    case "$requested" in go|rust|dotnet|node|python|java) candidates=("$requested") ;;
      *) echo "Unsupported ECS_RUNTIME: $requested" >&2; return 2 ;;
    esac
  fi
  for runtime in "${candidates[@]}"; do
    target="$(ecs_runtime_target "$runtime" "$os" "$arch")"
    [[ -n "$target" ]] || continue
    match="$(ecs_manifest_match "$manifest" "$runtime" "$target")"
    if [[ -n "$match" ]]; then printf '%s\t%s\t%s\n' "$runtime" "$target" "$match"; return 0; fi
  done
  echo "No compatible package found for OS=$os architecture=$arch runtime=$requested." >&2
  return 1
}
