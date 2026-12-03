#!/usr/bin/env bash
set -Eeuo pipefail
export LC_ALL=C
umask 077
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

usage() {
  echo "Usage: bash download_report_debs.sh collect [--with-cache]"
  echo "       bash download_report_debs.sh download REPORT_DIR [--dry-run] [--output-dir DIR]"
  echo "       bash download_report_debs.sh copy DOWNLOAD_DIR [--cache-dir DIR]"
}

verify_deb() {
  local file=$1 package=$2 version=$3 arch=$4 size=$5 expected=$6 checksum fields
  [[ -f $file && ! -L $file ]] || return 1
  [[ $(stat -c %s -- "$file") == "$size" ]] || return 1
  checksum="$(sha256sum < "$file")"
  [[ ${checksum%% *} == "$expected" ]] || return 1
  fields="$(dpkg-deb -f "$file" Package Version Architecture)" || return 1
  [[ $fields == "$(printf 'Package: %s\nVersion: %s\nArchitecture: %s' "$package" "$version" "$arch")" ]]
}

download_package() (
  download_dir=$1
  job=$2
  trap 'rm -f -- "$job/deb" "$job/manifest.tmp"' EXIT
  while IFS=$'\t' read -r package version arch size checksum url; do
    key="$package:$arch=$version"
    filename="${package}_${version//:/%3a}_${arch}.deb"
    destination="$download_dir/$filename"
    if [[ -e $destination || -L $destination ]]; then
      if verify_deb "$destination" "$package" "$version" "$arch" "$size" "$checksum"; then
        echo "Verified existing: $filename"
      else
        echo "Existing file does not match the report; not overwriting: $destination" >&2
        continue
      fi
    else
      echo "Downloading: $key"
      if ! curl --fail --location --silent --show-error --proto '=http,https' --proto-redir '=http,https' \
        --connect-timeout 20 --max-time 600 --retry 2 --output "$job/deb" -- "$url"; then
        echo "Download failed for candidate: $key ($url)" >&2
        continue
      fi
      if ! verify_deb "$job/deb" "$package" "$version" "$arch" "$size" "$checksum"; then
        echo "Downloaded file failed size, SHA256 or package metadata verification: $key ($url)" >&2
        continue
      fi
      chmod 0644 "$job/deb"
      ln -- "$job/deb" "$destination"
    fi
    printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$package" "$version" "$arch" "$filename" "$size" "$checksum" > "$job/manifest.tmp"
    mv -T -- "$job/manifest.tmp" "$job/manifest"
    exit 0
  done < "$job/plan"
  exit 1
)

copy_debs() (
  download_dir=$1
  shift
  cache=""
  if [[ $# -eq 2 ]]; then
    cache=$2
  fi
  for cmd in awk apt-config sha256sum dpkg-deb stat mktemp install; do
    if ! command -v "$cmd" >/dev/null; then
      echo "Required command not found: $cmd" >&2
      exit 1
    fi
  done
  if [[ -z $cache ]]; then
    cache="$(apt-config shell ARCHIVES 'Dir::Cache::archives/d' |
      sed -n "s/^ARCHIVES='\\(.*\\)'$/\\1/p")"
  fi
  if [[ $cache != /* || ! -d $cache || ! -w $cache || ! -x $cache ]]; then
    echo "Cache directory must exist, be absolute and writable: $cache" >&2
    exit 1
  fi
  manifest="$download_dir/downloaded-packages.tsv"
  if [[ ! -f $manifest || -L $manifest || ! -r $manifest ]]; then
    echo "Cannot read a regular download manifest: $manifest" >&2
    exit 1
  fi
  temp="$(mktemp -d "$cache/.report-copy.XXXXXXXX")"
  trap 'rm -f -- "$temp/manifest" "$temp/deb"; rmdir -- "$temp"' EXIT

  awk -F '\t' '
    function fail() { print "Invalid download manifest" > "/dev/stderr"; failed=1; exit 1 }
    NR == 1 {
      if ($0 != "Package\tVersion\tArchitecture\tFilename\tSize\tSHA256") fail()
      next
    }
    {
      if (NF != 6 || $1 !~ /^[a-z0-9][a-z0-9+.-]+$/ ||
          $2 !~ /^[a-zA-Z0-9][a-zA-Z0-9.+:~_-]*$/ ||
          $3 !~ /^[a-z0-9][a-z0-9-]*$/ || $5 !~ /^[0-9]+$/ ||
          length($6) != 64 || $6 !~ /^[0-9a-f]+$/) fail()
      version=$2; gsub(/:/, "%3a", version)
      if ($4 != $1 "_" version "_" $3 ".deb" || seen[$4]++) fail()
      print
      count++
    }
    END {
      if (!failed && count == 0) {
        print "Download manifest contains no packages" > "/dev/stderr"
        exit 1
      }
    }
  ' "$manifest" > "$temp/manifest"

  copied=0
  failed=0
  while IFS=$'\t' read -r package version arch filename size checksum; do
    source_file="$download_dir/$filename"
    destination="$cache/$filename"
    if [[ ! -f $source_file || -L $source_file ]]; then
      echo "Source is not a regular deb file: $source_file" >&2
      failed=$((failed + 1))
      continue
    fi
    # Verify the staged copy so changes to a user-owned source cannot affect the cache file.
    install -m 0644 -- "$source_file" "$temp/deb"
    if ! verify_deb "$temp/deb" "$package" "$version" "$arch" "$size" "$checksum"; then
      echo "Source failed size, SHA256 or package metadata verification: $source_file" >&2
      failed=$((failed + 1))
      continue
    fi
    if [[ -e $destination || -L $destination ]]; then
      if ! verify_deb "$destination" "$package" "$version" "$arch" "$size" "$checksum"; then
        echo "Existing cache file does not match; not overwriting: $destination" >&2
        failed=$((failed + 1))
        continue
      fi
      echo "Verified existing cache file: $filename"
    else
      ln -- "$temp/deb" "$destination"
      echo "Copied: $filename"
    fi
    rm -- "$temp/deb"
    copied=$((copied + 1))
  done < "$temp/manifest"
  printf 'Result: %d copied or verified, %d failed. Cache: %s\n' "$copied" "$failed" "$cache"
  (( failed == 0 ))
)

if [[ ${1-} == --help || ${1-} == -h ]]; then
  usage
  exit 0
fi
if [[ ${1-} == collect ]]; then
  shift
  exec bash "$SCRIPT_DIR/collect_report.sh" "$@"
fi
if [[ ${1-} == --download-worker ]]; then
  if [[ $# -ne 3 ]]; then usage >&2; exit 1; fi
  download_package "$2" "$3"
  exit 0
fi
if [[ ${1-} == copy || ${1-} == --copy-worker ]]; then
  action=$1
  shift
  if [[ $# -eq 0 || -z $1 || $1 == --* ]]; then
    usage >&2
    exit 1
  fi
  if [[ $# -ne 1 ]] && [[ $# -ne 3 || $2 != --cache-dir || -z $3 ]]; then
    usage >&2
    exit 1
  fi
  if [[ $action == --copy-worker ]]; then
    copy_debs "$@"
    exit 0
  fi
  if ! command -v sudo >/dev/null; then
    echo "Required command not found: sudo" >&2
    exit 1
  fi
  exec sudo bash "$SCRIPT_DIR/download_report_debs.sh" --copy-worker "$@"
fi
if [[ ${1-} != download ]]; then
  usage >&2
  exit 1
fi
shift
if [[ $# -eq 0 ]]; then
  usage >&2
  exit 1
fi
report=$1
shift
dry_run=false
download_dir=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run) dry_run=true; shift ;;
    --output-dir)
      if [[ $# -lt 2 || -z $2 ]]; then usage >&2; exit 1; fi
      download_dir=$2; shift 2 ;;
    *) usage >&2; exit 1 ;;
  esac
done
for cmd in awk curl sha256sum dpkg-deb stat mktemp xargs find; do
  if ! command -v "$cmd" >/dev/null; then
    echo "Required command not found: $cmd" >&2
    exit 1
  fi
done
for file in installed-packages.tsv installed-metadata.tsv apt-policy.txt; do
  if [[ ! -r $report/$file ]]; then
    echo "Cannot read report file: $report/$file" >&2
    exit 1
  fi
done
if [[ -z $download_dir ]]; then
  download_dir="$(cd -- "$report" && cd .. && pwd)/downloaded-debs"
fi
if $dry_run; then
  temp="$(mktemp -d)"
else
  mkdir -p -- "$download_dir"
  if [[ ! -w $download_dir || ! -x $download_dir ]]; then
    echo "Download directory is not writable: $download_dir" >&2
    exit 1
  fi
  temp="$(mktemp -d "$download_dir/.report-download.XXXXXXXX")"
fi
trap 'find "$temp" -type f -delete; find "$temp" -depth -type d -empty -delete' EXIT
printf 'Package\tVersion\tArchitecture\tFilename\tSize\tSHA256\n' > "$temp/manifest"
: > "$temp/jobs"

# Match repository URLs to the exact version in the reported policy, not the current host.
awk -v installed="$report/installed-packages.tsv" -v policy="$report/apt-policy.txt" '
  function fail(message) { print message > "/dev/stderr"; exit 1 }
  BEGIN {
    FS=OFS="\t"
    if ((getline line < installed) <= 0 || line != "Package\tVersion\tArchitecture")
      fail("Invalid installed package header")
    while ((getline line < installed) > 0) {
      n=split(line, f, "\t")
      if (n != 3 || f[1] !~ /^[a-z0-9][a-z0-9+.-]+$/ ||
          f[2] !~ /^[a-zA-Z0-9][a-zA-Z0-9.+:~_-]*$/ ||
          f[3] !~ /^[a-z0-9][a-z0-9-]*$/)
        fail("Invalid installed package row: " line)
      wanted[f[1] SUBSEP f[2] SUBSEP f[3]]=1
    }
    close(installed)
    while ((getline line < policy) > 0) {
      if (line ~ /^[^ \t]+:$/) {
        sub(/:$/, "", line); split(line, f, ":"); package=f[1]; version=""
      } else {
        sub(/^[ \t]+/, "", line)
        n=split(line, f, /[ \t]+/)
        if (f[1] == "***" && n == 3 && f[3] ~ /^-?[0-9]+$/) version=f[2]
        else if (n == 2 && f[2] ~ /^-?[0-9]+$/) version=f[1]
        else if (n == 5 && f[1] ~ /^-?[0-9]+$/ && f[2] ~ /^https?:\/\// &&
                 f[5] == "Packages" && version != "") {
          url=f[2]; sub(/\/+$/, "", url)
          repos[package SUBSEP version SUBSEP f[4] SUBSEP url]=1
        }
      }
    }
    close(policy)
  }
  NR == 1 {
    if ($0 != "Package\tVersion\tArchitecture\tOrigin\tFilename\tSize\tSHA256")
      fail("Invalid metadata header")
    next
  }
  {
    if (NF != 7) fail("Invalid metadata row")
    if (!(($1 SUBSEP $2 SUBSEP $3) in wanted)) next
    if ($5 == "" || $6 == "" || $7 == "") next
    if ($5 ~ /^\// || $5 ~ /(^|\/)\.\.(\/|$)/ || $5 ~ /[ \t\\?#]/ ||
        $6 !~ /^[0-9]+$/ || length($7) != 64 || $7 !~ /^[0-9a-fA-F]+$/)
      fail("Invalid download metadata for " $1)
    for (repo in repos) {
      split(repo, f, SUBSEP)
      if (f[1] == $1 && f[2] == $2 && (f[3] == $3 || $3 == "all")) {
        row=$1 OFS $2 OFS $3 OFS $6 OFS tolower($7) OFS f[4] "/" $5
        if (!(row in emitted)) { print row; emitted[row]=1 }
      }
    }
  }
' "$report/installed-metadata.tsv" > "$temp/plan"

declare -A completed=() available=() jobs=()
job_count=0
while IFS=$'\t' read -r package version arch size checksum url; do
  key="$package:$arch=$version"
  available["$key"]=1
  if $dry_run; then
    printf '%s\t%s\t%s\n' "$key" "$checksum" "$url"
    continue
  fi
  if [[ -z ${jobs[$key]-} ]]; then
    job_count=$((job_count + 1))
    jobs["$key"]="$temp/job-$job_count"
    mkdir -- "${jobs[$key]}"
    printf '%s\0' "${jobs[$key]}" >> "$temp/jobs"
  fi
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$package" "$version" "$arch" "$size" "$checksum" "$url" >> "${jobs[$key]}/plan"
done < "$temp/plan"

if ! $dry_run; then
  echo "Downloading up to 8 packages in parallel."
  if xargs -0 -r -n 1 -P 8 bash "$SCRIPT_DIR/download_report_debs.sh" \
    --download-worker "$download_dir" < "$temp/jobs"; then
    :
  else
    worker_status=$?
    if [[ $worker_status != 123 ]]; then
      echo "Parallel download runner failed: exit $worker_status" >&2
      exit "$worker_status"
    fi
  fi
  for key in "${!jobs[@]}"; do
    if [[ -f ${jobs[$key]}/manifest ]]; then
      cat -- "${jobs[$key]}/manifest" >> "$temp/manifest"
      completed["$key"]=1
    fi
  done
fi

total=0
missing=0
while IFS=$'\t' read -r package version arch; do
  [[ $package == Package ]] && continue
  total=$((total + 1))
  key="$package:$arch=$version"
  if [[ ${available[$key]-} != 1 ]]; then
    echo "Unavailable: $key (report lacks download metadata or repository URL)" >&2
    missing=$((missing + 1))
  elif ! $dry_run && [[ ${completed[$key]-} != 1 ]]; then
    echo "Not downloaded: $key" >&2
    missing=$((missing + 1))
  fi
done < "$report/installed-packages.tsv"
if $dry_run; then
  printf 'Plan: %d packages with candidates, %d unavailable. URLs have not been accessed.\n' "$((total - missing))" "$missing" >&2
else
  mv -fT -- "$temp/manifest" "$download_dir/downloaded-packages.tsv"
  printf 'Result: %d verified packages, %d unavailable or failed. Downloads: %s\n' "$((total - missing))" "$missing" "$download_dir"
fi
(( missing == 0 ))
