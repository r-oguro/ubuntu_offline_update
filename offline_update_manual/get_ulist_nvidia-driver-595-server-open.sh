#!/usr/bin/env bash
set -Eeuo pipefail

file_ulist=./ulist/nvidia-595-server-open.ulist
file_bundle=./bundle/nvidia-595-server-open-bundle.zip
packages=(
  "linux-headers-$(uname -r)"
  nvidia-driver-595-server-open
  nvidia-fabricmanager-595
  libnvidia-nscq-595
)

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/get_ulist_common.sh"
