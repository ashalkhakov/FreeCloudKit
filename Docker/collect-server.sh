#!/bin/bash
# What fcl-serve (and fcltool and momc beside it) needs at run time, copied into a root
# of its own at the paths it was built with, for an image FROM scratch
# (Docker/server.Dockerfile), as LogBook's server's is:
#
#   * the three executables, in /app;
#   * every library ldd finds for them, and for the SQL stores the server
#     loads by name (FreeCoreData's PostgreSQL and MySQL ones, StoreKind);
#   * the framework bundles, which gnustep-base looks for;
#   * glibc's UTF-16 and UTF-32 converters (gnustep-base's strings use them
#     through iconv: a character past 16 bits, an emoji, needs them);
#   * gnustep-base's resources, the time zones, and a user to run as;
#   * the CA certificates, which every HTTPS request the server makes needs
#     (an identity provider's discovery document and keys, a push server).
#
# Debug information is stripped, symbol tables kept: Objective-C methods are
# named only there, and a crash's backtrace is worth them.
#
#   Docker/collect-server.sh /rootfs   (in the build stage, once installed)
set -euo pipefail

root=${1:?the root to fill}
set +u
. /opt/gnustep/System/Library/Makefiles/GNUstep.sh
set -u
export LD_LIBRARY_PATH="/opt/gnustep/lib:${LD_LIBRARY_PATH:-}"

mkdir -p "$root/app" "$root/data" "$root/tmp" "$root/etc"
chmod 1777 "$root/tmp"
tools="fcl-serve fcltool momc"
for tool in $tools; do cp -L "$(command -v "$tool")" "$root/app/"; done

# A library and what it links: the stack's as they are (links into the
# framework bundles stay links), the system's resolved.
libraries_of() {
  ldd "$1" | awk '/=> \//{print $3} /^\t\/.*ld-linux/{print $1}'
}
copy_library() {
  case "$1" in
    /opt/gnustep/*) cp --parents -a "$1" "$root/"; cp --parents -a "$(readlink -f "$1")" "$root/" ;;
    *) cp --parents -L "$1" "$root/" ;;
  esac
}

stores=$(find /opt/gnustep -name 'libCD*Store.so' | sort)
[ -n "$stores" ] || { echo "no SQL stores (libCD*Store.so) in /opt/gnustep" >&2; exit 1; }
for f in $(for tool in $tools; do echo "$root/app/$tool"; done) $stores; do
  case "$f" in
    "$root"/app/*) ;;
    *) for link in "${f}"*; do copy_library "$link"; done ;;
  esac
  if ldd "$f" | grep 'not found' >&2; then echo "$f: not all it links is here" >&2; exit 1; fi
  for lib in $(libraries_of "$f"); do copy_library "$lib"; done
done

for fw in $(find /opt/gnustep -maxdepth 4 -name '*.framework' -type d); do
  cp --parents -a "$fw" "$root/"
  rm -rf "$root$fw/Headers" "$root$fw"/Versions/*/Headers
done

gconv=$(dirname "$(find /usr/lib -path '*gconv*' -name UTF-16.so | head -n 1)")
mkdir -p "$root$gconv"
cp -a "$gconv/gconv-modules" "$gconv/UTF-16.so" "$gconv/UTF-32.so" "$gconv/UNICODE.so" "$root$gconv/"
[ ! -d "$gconv/gconv-modules.d" ] || cp -a "$gconv/gconv-modules.d" "$root$gconv/"

# MariaDB's client loads how a user signs in by name (MySQL 8's default is
# one of these).
plugins=$(find /usr/lib -path '*mariadb*/plugin' -type d | head -n 1)
if [ -n "$plugins" ]; then
  mkdir -p "$root$plugins"
  for plugin in caching_sha2_password sha256_password mysql_clear_password; do
    [ -f "$plugins/$plugin.so" ] || continue
    cp -L "$plugins/$plugin.so" "$root$plugins/"
    for lib in $(libraries_of "$plugins/$plugin.so"); do copy_library "$lib"; done
  done
fi

# The libraries' resources, beside them (Libraries/<library>).
# gnustep-gui's and opal's are no server's; pkg-config's are a build's.
for dir in $(find /opt/gnustep -path '*/Library/Libraries/*' -mindepth 1 -maxdepth 4 -type d -prune 2>/dev/null \
               | grep -E '/Library/Libraries/[^/]+$' | grep -v -E '/(gnustep-gui|opal|pkgconfig)$'); do
  cp --parents -a "$dir" "$root/"
done
[ ! -d /opt/gnustep/etc ] || cp --parents -a /opt/gnustep/etc "$root/"

bundle=/etc/ssl/certs/ca-certificates.crt
[ -s "$bundle" ] || { echo "no CA certificates at $bundle (ca-certificates)" >&2; exit 1; }
mkdir -p "$root/etc/ssl/certs"
cp -L "$bundle" "$root$bundle"

mkdir -p "$root/usr/share"
cp -a /usr/share/zoneinfo "$root/usr/share/"
ln -sf /usr/share/zoneinfo/UTC "$root/etc/localtime"
echo 'freecloudkit:x:10001:10001:FreeCloudKit:/data:/nonexistent' > "$root/etc/passwd"
echo 'freecloudkit:x:10001:' > "$root/etc/group"
chown 10001:10001 "$root/data"

find "$root" -type f \( -name '*.so*' -o -path '*/app/*' \) -exec strip --strip-debug {} \;
du -sh "$root"
