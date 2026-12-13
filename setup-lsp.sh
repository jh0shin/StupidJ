#!/bin/bash
# Restore local macOS arm64 dependencies only when absent.
set -euo pipefail
cd "$(dirname "$0")"
[[ "$(uname -sm)" == "Darwin arm64" ]] || { echo 'Requires Apple Silicon macOS'; exit 1; }
mkdir -p research/lab/{server,gradle}
cd research/lab
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
download() {
  curl -fLsS --retry 2 "$1" -o "$tmp/archive"
  printf '%s  %s\n' "$2" "$tmp/archive" | shasum -a 256 --check
}
analyzer=server/kotlin-analyzer-1.3.0
if [[ ! -x "$analyzer" ]]; then
  download 'https://github.com/bash-spbu/kotlin-analyzer/releases/download/v1.3.0/kotlin-analyzer-aarch64-apple-darwin.gz' 18c09201db8f47b4b10e958b3413c9c6427de8f4cadb180d08ee85e1988c2e35
  gzip -dc "$tmp/archive" > "$tmp/analyzer"
  chmod +x "$tmp/analyzer"
  mv "$tmp/analyzer" "$analyzer"
fi
if [[ ${NANO_KOTLIN_SERVER:-} == jetbrains && ! -x server/kotlin-server-271.3588.0/bin/intellij-server ]]; then
  download 'https://download.jetbrains.com/language-server/kotlin-server/271.3588.0/kotlin-server-271.3588.0-aarch64.sit' db72f02b4a70936133d66ffbe7540bbed1da3740ab4822dc6684edd04e51b296
  ditto -xk "$tmp/archive" server
fi
if [[ ! -x java/bin/java ]]; then
  download 'https://github.com/adoptium/temurin25-binaries/releases/download/jdk-25.0.5.1%2B2/OpenJDK25U-jdk_aarch64_mac_hotspot_25.0.5.1_2.tar.gz' 248353ea41be39d5d2c1c67c7ce0ae4d1668966aacd0c5308464bc1be42f677b
  tar xzf "$tmp/archive"
  ln -s jdk-25.0.5.1+2/Contents/Home java
fi
# Tolgee's Gradle import checks for Docker CLI. No daemon or containers.
if [[ ${1:-} == --tolgee && ! -x docker/docker ]]; then
  download 'https://download.docker.com/mac/static/stable/aarch64/docker-29.10.2.tgz' d014808f55a299eb8f61c8c13c47fc673bf8092a92ff87c48b33dc975fe895f6
  tar xzf "$tmp/archive"
fi
if [[ ! -e gradle/gradle.properties ]]; then
  printf 'org.gradle.jvmargs=-Xmx1800m -Dfile.encoding=UTF-8\norg.gradle.workers.max=3\norg.gradle.daemon.idletimeout=120000\n' >gradle/gradle.properties
fi
test -x java/bin/java && test -x "$analyzer"
echo 'StupidJ Kotlin runtime ready'
