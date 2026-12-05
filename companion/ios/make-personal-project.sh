#!/bin/bash
set -euo pipefail

usage() { printf '%s\n' "Usage: ./make-personal-project.sh com.yourname.vicegrid" >&2; }
[[ $# == 1 ]] || { usage; exit 2; }
bundle_id=$1
if [[ ! $bundle_id =~ ^[A-Za-z][A-Za-z0-9-]*(\.[A-Za-z][A-Za-z0-9-]*)+$ ||
      "$bundle_id" == "com.vicegrid.passport" || ${#bundle_id} -gt 150 ]]; then
    usage
    printf '%s\n' "Use your own reverse-DNS bundle ID. The official bundle ID is reserved." >&2
    exit 2
fi
command -v xcodegen >/dev/null || { printf '%s\n' "Install XcodeGen first." >&2; exit 1; }
cd "$(dirname "$0")"
if [[ -e ViceGridPersonal.xcodeproj ]]; then
    printf '%s\n' "ViceGridPersonal.xcodeproj already exists. Move it aside before regenerating to preserve local signing choices." >&2
    exit 1
fi
spec=$(mktemp "$(pwd)/.personal-spec.XXXXXX")
trap 'rm -f "$spec"' EXIT
python3 - "$bundle_id" "$spec" <<'PY'
from pathlib import Path
import sys
identifier, file = sys.argv[1:3]
source = Path("project.yml").read_text(encoding="utf-8")
if source.count("PRODUCT_BUNDLE_IDENTIFIER: com.vicegrid.passport\n") != 1 or \
   source.count("PRODUCT_BUNDLE_IDENTIFIER: com.vicegrid.passport.NavigationActivity\n") != 1:
    raise SystemExit("Unexpected tracked bundle IDs; check project.yml.")
source = source.replace("name: ViceGrid\n", "name: ViceGridPersonal\n", 1)
source = source.replace("PRODUCT_BUNDLE_IDENTIFIER: com.vicegrid.passport\n",
                        f"PRODUCT_BUNDLE_IDENTIFIER: {identifier}\n")
source = source.replace("PRODUCT_BUNDLE_IDENTIFIER: com.vicegrid.passport.NavigationActivity\n",
                        f"PRODUCT_BUNDLE_IDENTIFIER: {identifier}.NavigationActivity\n")
Path(file).write_text(source, encoding="utf-8")
PY
xcodegen generate --spec "$spec" --project "$(pwd)"
printf '%s\n' "Open ViceGridPersonal.xcodeproj in Xcode. Choose your Team for both targets and Run on your device."
