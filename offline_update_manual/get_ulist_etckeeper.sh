#!/usr/bin/env bash
set -Eeuo pipefail

file_ulist=./ulist/etckeeper.ulist
file_bundle=./bundle/etckeeper-bundle.zip
packages=(
  etckeeper
)

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/get_ulist_common.sh"
