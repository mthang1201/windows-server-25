#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."
root="$(pwd -P)"
iso_path="${ISO_PATH:-iso/windows-server-2025-standard-x64.iso}"
accelerator="${PKR_VAR_accelerator:-tcg}"

if [[ ! -f "$iso_path" ]]; then
  printf 'Missing Windows ISO: %s\n' "$iso_path" >&2
  exit 1
fi
if [[ ! "${ISO_SHA256:-}" =~ ^[[:xdigit:]]{64}$ ]]; then
  printf 'Set ISO_SHA256 to the trusted 64-character SHA-256 of the ISO.\n' >&2
  exit 1
fi

for tool in packer qemu-system-x86_64 qemu-img xorriso openssl shasum mmls ifind icat; do
  if ! command -v "$tool" >/dev/null; then
    printf 'Missing build tool: %s\n' "$tool" >&2
    exit 1
  fi
done
if [[ "$accelerator" == kvm && ( "$(uname -s)" != Linux || "$(uname -m)" != x86_64 || ! -w /dev/kvm ) ]]; then
  printf 'KVM requires Linux x86_64 and writable /dev/kvm. Use PKR_VAR_accelerator=tcg on this host.\n' >&2
  exit 1
fi

umask 077
mkdir -p .work output
work_dir="$(mktemp -d "$root/.work/build.XXXXXXXX")"
cleanup() {
  status=$?
  if (( status != 0 )) && [[ -s "$work_dir/finalizer.log" ]]; then
    cat "$work_dir/finalizer.log" >&2
  fi
  rm -rf -- "$work_dir"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
mkdir "$work_dir/tmp" "$work_dir/artifact"
export TMPDIR="$work_dir/tmp"
export PKR_VAR_iso_path="$iso_path"
export PKR_VAR_iso_sha256="$ISO_SHA256"
export PKR_VAR_work_dir="$work_dir"
export PKR_VAR_build_password="Aa1!$(openssl rand -hex 24)"

template="$root/windows-server-2025.pkr.hcl"
packer init "$template"
packer validate "$template"
packer build "$template"
unset PKR_VAR_build_password

disk="$work_dir/disk/windows-server-2025-standard.qcow2"
qemu-img check -f qcow2 "$disk"

# Inspect the stopped image without booting it and consuming its first boot.
raw="$work_dir/verify.raw"
qemu-img convert -f qcow2 -O raw "$disk" "$raw"
offset="$(LC_ALL=C mmls -t dos "$raw" | awk '/NTFS/ { print $3 + 0 }')"
if [[ ! "$offset" =~ ^[0-9]+$ ]]; then
  printf 'Expected one NTFS partition in the captured MBR disk.\n' >&2
  exit 1
fi
inode="$(ifind -f ntfs -o "$offset" -n /Windows/Setup/State/State.ini "$raw")"
icat -f ntfs -o "$offset" "$raw" "$inode" |
  LC_ALL=C tr -d '\000\r' > "$work_dir/artifact/setup-state.ini"
if ! grep -aqE '^[[:space:]]*ImageState[[:space:]]*=[[:space:]]*IMAGE_STATE_GENERALIZE_RESEAL_TO_OOBE[[:space:]]*$' \
  "$work_dir/artifact/setup-state.ini"; then
  printf 'Windows Setup did not report successful generalize-to-OOBE.\n' >&2
  exit 1
fi
rm -f "$raw"

mv "$disk" "$work_dir/patch-report.json" "$work_dir/artifact/"
(
  cd "$work_dir/artifact"
  shasum -a 256 ./*.qcow2 > SHA256SUMS
)
output="$root/output/windows-server-2025-standard-${work_dir##*.}"
mv "$work_dir/artifact" "$output"
printf 'Image and verification reports: %s\n' "$output"
