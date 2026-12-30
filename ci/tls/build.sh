#!/usr/bin/env bash
# OpenSSL and curl as static libraries, for the Linux engine library
# (cmake/engine_library.cmake, FASTPLAY_TLS_DIR).
#
#   ci/tls/build.sh <out-dir>
#
# The engine goes into other apps, on systems nobody chose: linked to the
# system's OpenSSL 3 and libcurl, an app would not start where either was
# missing. FastPlay itself still uses the system's.
set -euo pipefail

out="${1:?output directory}"
mkdir -p "$out"
out="$(cd "$out" && pwd)"
jobs="${JOBS:-4}"

openssl_version=3.5.10
openssl_sha256=809c73022dfbda5dc7c6c6908cb838d59cbbace61c02f4e6b5cbf0b3c456ca03
curl_version=8.24.0
curl_sha256=fc2186817a3966cc99567da5d7284bcd5ed0538d654a634f666ebeeeebe4b174

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
cd "$work"

fetch() {  # url file sha256
    curl -sfL --retry 3 -o "$2" "$1"
    echo "$3  $2" | sha256sum -c -
}

fetch "https://github.com/openssl/openssl/releases/download/openssl-$openssl_version/openssl-$openssl_version.tar.gz" \
    openssl.tar.gz "$openssl_sha256"
tar -xf openssl.tar.gz
(
    cd "openssl-$openssl_version"
    # /etc/ssl is where most distributions keep certificates. The system's
    # openssl.cnf is not read: it is written for the system's own version.
    ./config no-shared no-module no-tests no-apps no-docs no-autoload-config \
        --prefix="$out" --openssldir=/etc/ssl --libdir=lib -fPIC
    make -j"$jobs"
    make install_dev
)

fetch "https://github.com/curl/curl/releases/download/curl-${curl_version//./_}/curl-$curl_version.tar.xz" \
    curl.tar.xz "$curl_sha256"
tar -xf curl.tar.xz
(
    cd "curl-$curl_version"
    # HTTP and HTTPS only. The certificates are found when it runs
    # (src/platform/http_curl.cpp), or by OpenSSL failing that.
    PKG_CONFIG_PATH="$out/lib/pkgconfig" ./configure --prefix="$out" --libdir="$out/lib" \
        --disable-shared --enable-static --with-pic \
        --with-openssl="$out" --with-zlib \
        --without-ca-bundle --without-ca-path --with-ca-fallback \
        --without-brotli --without-zstd --without-libpsl --without-libidn2 \
        --without-nghttp2 --without-libssh2 --without-librtmp --without-gssapi \
        --disable-ldap --disable-ldaps --disable-docs --disable-manual \
        --disable-dict --disable-file --disable-ftp --disable-gopher --disable-imap \
        --disable-mqtt --disable-pop3 --disable-rtsp --disable-smb --disable-smtp \
        --disable-telnet --disable-tftp
    make -j"$jobs" -C lib
    make -C lib install
    make -C include install
)

ls -l "$out/lib"/lib{ssl,crypto,curl}.a
