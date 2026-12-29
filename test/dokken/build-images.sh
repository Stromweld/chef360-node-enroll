#!/bin/sh
# Build local Dokken images with Chef Infra Client 19 (chef-ice) installed.
# Chef 19 packages are license-gated and there is no chef/chef:19 image, so the package is
# downloaded here with your Chef license key and baked into dokken/<platform> images.
#
# Usage: test/dokken/build-images.sh [platform ...]   (default: ubuntu-24.04 almalinux-9)
# Env:   CHEF_LICENSE_KEY (else read from ~/.chef/licenses.yaml or CHEF_LICENSES_YAML)
#        DOKKEN_PLATFORM (default linux/amd64; the dokken base images are amd64)
# The key is only used for the download URL; it is never printed or written to an image.
set -eu
cd "$(dirname "$0")"
ARCH=${DOKKEN_ARCH:-x86_64}
PLATFORM=${DOKKEN_PLATFORM:-linux/amd64}
[ $# -gt 0 ] || set -- ubuntu-24.04 almalinux-9

if [ -z "${CHEF_LICENSE_KEY:-}" ]; then
  CHEF_LICENSE_KEY=$(ruby -ryaml -e 'f=ENV["CHEF_LICENSES_YAML"]||File.expand_path("~/.chef/licenses.yaml"); y=YAML.unsafe_load_file(f); l=y[:licenses]||y["licenses"]; puts l.first[:license_key]||l.first["license_key"]')
fi

fetch() { # <pkgmgr> <outfile>
  [ -s "$2" ] && return 0
  curl -fsSL -o "$2" "https://chefdownload-commercial.chef.io/stable/chef-ice/download?p=linux&pm=$1&m=${ARCH}&v=latest&license_id=${CHEF_LICENSE_KEY}" >/dev/null
}

docker build -q --platform "$PLATFORM" -t chef19-dokken/chef:19 -f Dockerfile.chef . >/dev/null
for p in "$@"; do
  case "$p" in
    ubuntu-*) pm=deb ;;
    *) pm=rpm ;;
  esac
  fetch "$pm" "chef-ice-${ARCH}.${pm}"
  docker build -q --platform "$PLATFORM" --build-arg "BASE=dokken/$p" --build-arg "PKG=chef-ice-${ARCH}.${pm}" \
    -t "chef19-dokken/$p:latest" . >/dev/null
  echo "built chef19-dokken/$p"
done
