#!/usr/bin/env bash
set -Eeuo pipefail
export LC_ALL=C
umask 077

usage() {
  echo "Usage: bash collect_report.sh [--with-cache]"
  echo "Collect installed package and APT index information without network access."
  echo "--with-cache also archives matching installed .deb files in the APT cache."
}

with_cache=false
case "${1-}" in
  "") ;;
  --with-cache) with_cache=true; shift ;;
  -h|--help) usage; exit 0 ;;
  *) usage >&2; exit 1 ;;
esac
if [[ $# -ne 0 ]]; then
  usage >&2
  exit 1
fi

for cmd in dpkg-query dpkg apt-cache apt-config awk xargs tar gzip sha256sum find hostname date; do
  if ! command -v "$cmd" >/dev/null; then
    echo "Required command not found: $cmd" >&2
    exit 1
  fi
done
if $with_cache && ! command -v dpkg-deb >/dev/null; then
  echo "Required command not found: dpkg-deb" >&2
  exit 1
fi

short_hostname="$(hostname -s)"
if [[ ! $short_hostname =~ ^[a-zA-Z0-9][a-zA-Z0-9._-]*$ ]]; then
  echo "Unsupported short hostname: $short_hostname" >&2
  exit 1
fi
name="offline-machine-report.$short_hostname-$(date '+%Y%m%d%H%M')"
output="$PWD/$name"
archive="$output.tar.gz"
if [[ -e $output || -L $output || -e $archive || -L $archive ]]; then
  echo "Output already exists; wait until the next minute or use another working directory: $output" >&2
  exit 1
fi
mkdir -- "$output"
report="$output/report"
trap 'status=$?; if (( status != 0 )); then echo "Collection failed. Incomplete data may remain in: $output or $archive" >&2; fi' EXIT
mkdir -- "$report"

{
  printf 'Collected UTC: %s\n' "$(date -u '+%Y-%m-%dT%H:%M:%SZ')"
  printf 'Kernel: %s\n' "$(uname -sr)"
  printf 'Native architecture: %s\n' "$(dpkg --print-architecture)"
  printf 'Foreign architectures:\n'
  dpkg --print-foreign-architectures
  printf '\nOS release:\n'
  cat /etc/os-release
} > "$report/system.txt"

dpkg-query -W -f='${db:Status-Status}\t${Package}\t${Version}\t${Architecture}\n' |
  awk -F '\t' 'BEGIN { OFS="\t"; print "Package", "Version", "Architecture" }
    $1 == "installed" { print $2, $3, $4 }' > "$report/installed-packages.tsv"
if [[ $(wc -l < "$report/installed-packages.tsv") -le 1 ]]; then
  echo "No installed packages found; refusing to create an empty report." >&2
  exit 1
fi

awk -F '\t' 'NR > 1 { print $1 ":" $3 }' "$report/installed-packages.tsv" > "$output/package-queries"
xargs -r -n 100 apt-cache policy < "$output/package-queries" > "$report/apt-policy.txt"

# Query every available version, then keep only the exact installed version and architecture.
xargs -r -n 100 apt-cache show < "$output/package-queries" |
  awk -v list="$report/installed-packages.tsv" '
    BEGIN {
      FS="\n"; OFS="\t"
      while ((getline line < list) > 0) {
        if (line == "Package\tVersion\tArchitecture") continue
        split(line, item, "\t")
        installed[item[1] SUBSEP item[2] SUBSEP item[3]] = 1
      }
      close(list)
      RS=""
      print "Package", "Version", "Architecture", "Origin", "Filename", "Size", "SHA256"
    }
    {
      package=version=arch=origin=filename=size=sha256=""
      for (i=1; i<=NF; i++) {
        if ($i ~ /^Package: /) package=substr($i, 10)
        else if ($i ~ /^Version: /) version=substr($i, 10)
        else if ($i ~ /^Architecture: /) arch=substr($i, 15)
        else if ($i ~ /^Origin: /) origin=substr($i, 9)
        else if ($i ~ /^Filename: /) filename=substr($i, 11)
        else if ($i ~ /^Size: /) size=substr($i, 7)
        else if ($i ~ /^SHA256: /) sha256=substr($i, 9)
      }
      key=package SUBSEP version SUBSEP arch
      if (key in installed) {
        print package, version, arch, origin, filename, size, sha256
        seen[key]=1
      }
    }
    END {
      for (key in installed) {
        if (!(key in seen)) {
          split(key, item, SUBSEP)
          print item[1], item[2], item[3], "", "", "", ""
        }
      }
    }' > "$report/installed-metadata.tsv"
rm -- "$output/package-queries"

if $with_cache; then
  # apt-config quotes its shell assignment; extract the configured directory without eval.
  cache="$(apt-config shell ARCHIVES 'Dir::Cache::archives/d' |
    sed -n "s/^ARCHIVES='\\(.*\\)'$/\\1/p")"
  if [[ -z $cache || ! -d $cache || ! -r $cache || ! -x $cache ]]; then
    echo "APT archive directory is unavailable or unreadable: $cache" >&2
    exit 1
  fi
  find "$cache" -maxdepth 1 -type f -name '*.deb' -print0 > "$output/cache-files"
  : > "$output/cache-selected"
  printf 'Package\tVersion\tArchitecture\tSHA256\tFilename\n' > "$report/cached-packages.tsv"
  scanned=0
  matched=0
  while IFS= read -r -d '' path; do
    scanned=$((scanned + 1))
    filename="${path##*/}"
    if [[ $filename == *$'\n'* || $filename == *$'\t'* ]]; then
      echo "Unsupported cache filename: $path" >&2
      exit 1
    fi
    fields="$(dpkg-deb -f "$path" Package Version Architecture)"
    package="$(printf '%s\n' "$fields" | sed -n 's/^Package: //p')"
    version="$(printf '%s\n' "$fields" | sed -n 's/^Version: //p')"
    arch="$(printf '%s\n' "$fields" | sed -n 's/^Architecture: //p')"
    if [[ -z $package || -z $version || -z $arch ]]; then
      echo "Invalid package metadata: $path" >&2
      exit 1
    fi
    if awk -F '\t' -v p="$package" -v v="$version" -v a="$arch" \
      'NR > 1 && $1 == p && $2 == v && $3 == a { found=1; exit }
       END { exit !found }' "$report/installed-packages.tsv"; then
      checksum="$(sha256sum < "$path")"
      printf '%s\t%s\t%s\t%s\t%s\n' "$package" "$version" "$arch" "${checksum%% *}" "$filename" >> "$report/cached-packages.tsv"
      printf '%s\0' "$filename" >> "$output/cache-selected"
      matched=$((matched + 1))
    fi
  done < "$output/cache-files"
  {
    printf 'Cache directory: %s\n' "$cache"
    printf 'Scanned .deb files: %d\n' "$scanned"
    printf 'Archived matching .deb files: %d\n' "$matched"
  } | tee "$report/cache-summary.txt"
  if (( matched == 0 )); then
    echo "Warning: no matching .deb files; cached-debs.tar.gz will be empty." >&2
  fi
  tar -C "$cache" --null --verbatim-files-from -T "$output/cache-selected" -czf "$output/cached-debs.tar.gz"
  rm -- "$output/cache-files" "$output/cache-selected"
fi

(
  cd -- "$output"
  sha256sum report/* > SHA256SUMS
  if $with_cache; then
    sha256sum cached-debs.tar.gz >> SHA256SUMS
  fi
  sha256sum -c SHA256SUMS
)
(
  set -C
  tar -C "$PWD" -cz -- "$name" > "$archive"
)
gzip -t -- "$archive"
tar -C "$PWD" -dzf "$archive"
find "$output" -type f -delete
rmdir -- "$report" "$output"
trap - EXIT
echo "Completed: $archive"
echo "Return this archive; SHA256SUMS and all collected data are included."
