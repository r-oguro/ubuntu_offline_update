#!/usr/bin/env bash
set -Eeuo pipefail

file_sig=./sig/nvidia-615-server-open.sig
file_bundle=./bundle/nvidia-615-server-open-bundle.zip
packages=(
  "linux-headers-$(uname -r)"
  nvidia-driver-615-server-open
  nvidia-fabricmanager-615
  libnvidia-nscq-615
)

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/get_sig_common.sh"
