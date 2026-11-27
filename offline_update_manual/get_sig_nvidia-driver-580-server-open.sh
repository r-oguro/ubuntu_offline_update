#!/usr/bin/env bash
set -Eeuo pipefail

file_sig=./sig/nvidia-580-server-open.sig
file_bundle=./bundle/nvidia-580-server-open-bundle.zip
packages=(
  "linux-headers-$(uname -r)"
  nvidia-driver-580-server-open
  nvidia-fabricmanager-580
  libnvidia-nscq-580
)

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/get_sig_common.sh"
