# Maintainer: Your Name <your.email@example.com>
# Contributor: Previous maintainer name <email>
# Contributor: Cuttlefish Team <cloud-android-ext@google.com>
#
# Build notes:
# - Requires ~8GB RAM + significant disk space for Bazel build
# - Bazel downloads its own dependencies (protobuf, grpc, swiftshader, mesa, etc.)
# - First build takes 30-60 minutes, subsequent builds are incremental
# - Set BAZEL_DISK_CACHE_DIR to share cache between builds
#
# Source: https://github.com/google/android-cuttlefish

pkgname=android-cuttlefish
pkgver=1.53.0
pkgrel=1
pkgdesc="Android Virtual Device (Cuttlefish) - host tools and services for running Android devices on Linux"
arch=('x86_64')
url="https://github.com/google/android-cuttlefish"
license=('Apache')
depends=(
  'bash'
  'curl'
  'dnsmasq'
  'dtc'
  'ebtables'
  'fmt'
  'gflags'
  'grub'
  'inetutils'
  'iproute2'
  'iptables-nft'
  'jq'
  'jsoncpp'
  'libarchive'
  'libcap'
  'libcurl-compat'
  'libdrm'
  'libgl'
  'libsrtp'
  'libx11'
  'libxext'
  'libxml2'
  'lz4'
  'net-tools'
  'nftables'
  'openssl'
  'opus'
  'protobuf'
  'python'
  'qemu-system-x86'
  'systemd-libs'
  'util-linux'
  'wayland'
  'xdg-utils'
  'z3'
)
makedepends=(
  'aom'
  'bazel'
  'clang'
  'cmake'
  'fmt'
  'gflags'
  'git'
  'go'
  'libgl'
  'libsrtp'
  'libx11'
  'libxml2'
  'lz4'
  'nodejs'
  'npm'
  'opus'
  'pkgconf'
  'protobuf'
  'python'
  'tinyxxd'
  'unzip'
  'wayland'
  'zip'
)
optdepends=(
  'android-tools: adb interaction with devices'
  'nginx: for cuttlefish-orchestration API proxy'
  'nvidia-utils: GPU acceleration via nvidia'
  'rsyslog: for cuttlefish integration logging config'
  'systemd-journal-remote: for host orchestration'
)
provides=("${pkgname}" 'cuttlefish-base' 'cuttlefish-common' 'cuttlefish-defaults'
          'cuttlefish-integration' 'cuttlefish-metrics' 'cuttlefish-user'
          'cuttlefish-orchestration')
conflicts=('cuttlefish-base' 'cuttlefish-common' 'cuttlefish-defaults'
           'cuttlefish-integration' 'cuttlefish-metrics' 'cuttlefish-user'
           'cuttlefish-orchestration')
source=("${pkgname}-${pkgver}.tar.gz::https://github.com/google/android-cuttlefish/archive/v${pkgver}.tar.gz"
        "arch-cuttlefish-network-setup.sh")
sha256sums=('SKIP'
            'SKIP')
install='android-cuttlefish.install'
backup=(
  'etc/cuttlefish-common/cf_defaults'
  'etc/default/cuttlefish-host-resources'
)

# ============================================================
# BUILD
# ============================================================
prepare() {
  cd "${srcdir}"
  # The tarball extracts to android-cuttlefish-{version}
  # (GitHub adds the 'v' prefix in the tarball name but not the directory)
  local _sourcedir="${srcdir}/android-cuttlefish-${pkgver}"
  if [[ ! -d "${_sourcedir}" ]]; then
    # Try without 'v' prefix in directory name
    _sourcedir="${srcdir}/android-cuttlefish-${pkgver/v/}"
  fi
  cd "${_sourcedir}"

  # Stamp helper for Bazel build needs a working git repo
  cd base
  git init 2>/dev/null || true
  git add -A 2>/dev/null || true
  git -c user.name=cuttlefish -c user.email=build@localhost commit -m "source" --allow-empty 2>/dev/null || true
  git tag -f "v${pkgver}" HEAD 2>/dev/null || true

  # Generate version.ts that the Angular build expects
  cd "${_sourcedir}/frontend"
  local _pkgver="${pkgver}"
  local _commit
  _commit="$(cd "${_sourcedir}/base" && git rev-parse HEAD 2>/dev/null)" || _commit="source"
  mkdir -p src/operator/webui/src/environments
  cat > src/operator/webui/src/environments/version.ts <<-EOF
export const BUILD_VERSION = "arch-${_pkgver}-${_commit}";
EOF

  # ----------------------------------------------------------
  # Bazel: pre-fetch external dependencies
  # ----------------------------------------------------------
  cd "${_sourcedir}/base/cvd"
  echo ":: [prepare] Pre-fetching Bazel dependencies..."

  export HOME="${srcdir}/bazel-home"
  mkdir -p "${HOME}"
  export CARGO_BAZEL_TIMEOUT=3600

  # Fetch all external deps (downloads source, does NOT compile)
  bazel fetch '//cuttlefish/package:cvd' '//cuttlefish/package:defaults' '//cuttlefish/package:metrics' \
    --spawn_strategy=local 2>&1 | tail -5 || true
  echo ":: [prepare] Bazel dependencies fetched"

  # ----------------------------------------------------------
  # Compatibility: libxml2 for Bazel's LLVM toolchain
  # ----------------------------------------------------------
  local _toolchain_lib
  _toolchain_lib="$(find "${srcdir}/bazel-home/.cache/bazel" -path '*/external/toolchains_llvm++llvm+llvm_toolchain_llvm/lib' -type d 2>/dev/null | head -1)" || true
  if [[ -n "${_toolchain_lib}" ]]; then
    cp -aL /usr/lib/libxml2.so.16 "${_toolchain_lib}/libxml2.so.2"
    echo ":: [prepare] Copied libxml2.so.2 to toolchain lib"
  else
    echo ":: [prepare] WARNING: Toolchain lib dir not found, ld.lld may fail"
  fi

  # Shutdown Bazel server so fresh analysis picks up changes
  bazel shutdown 2>/dev/null || true
}

build() {
  cd "${srcdir}"
  local _sourcedir="${srcdir}/android-cuttlefish-${pkgver}"
  [[ -d "${_sourcedir}" ]] || _sourcedir="${srcdir}/android-cuttlefish-${pkgver/v/}"
  cd "${_sourcedir}"

  # ----------------------------------------------------------
  # PART 1: Bazel build (base/cvd)
  # ----------------------------------------------------------
  cd base/cvd
  echo ":: Building cuttlefish base packages with Bazel..."

  export HOME="${srcdir}/bazel-home"
  mkdir -p "${HOME}"
  export CARGO_BAZEL_TIMEOUT=3600

  local _bazel_args=(
    -c opt
    'cuttlefish/package:cvd'
    'cuttlefish/package:defaults'
    'cuttlefish/package:metrics'
    --spawn_strategy=local
    --verbose_failures
    --per_file_copt='.*@-Wno-error'
    --per_file_copt='.*mesa.*@-DHAVE_THRD_CREATE'
  )

  if [[ -n "${BAZEL_DISK_CACHE_DIR:-}" ]]; then
    _bazel_args+=( "--disk_cache=${BAZEL_DISK_CACHE_DIR}" )
  fi

  bazel build "${_bazel_args[@]}"

  # ----------------------------------------------------------
  # PART 2: Go build (frontend)
  # ----------------------------------------------------------
  cd "${_sourcedir}/frontend"
  echo ":: Building cuttlefish frontend (Go)..."

  # Build host_orchestrator
  cd src/host_orchestrator
  go build \
    -buildmode=pie \
    -ldflags="-w -s" \
    -trimpath \
    -v \
    -o host_orchestrator \
    .
  cd "${_sourcedir}/frontend"

  # Build operator
  cd src/operator
  CGO_ENABLED=0 go build \
    -buildmode=pie \
    -ldflags="-w -s" \
    -trimpath \
    -o operator \
    .
  cd "${_sourcedir}/frontend"

  # ----------------------------------------------------------
  # PART 3: WebUI (Angular)
  # ----------------------------------------------------------
  echo ":: Building cuttlefish operator WebUI..."
  cd src/operator/webui
  npm ci --no-audit --no-fund 2>/dev/null || npm install --no-audit --no-fund
  ./node_modules/.bin/ng build --configuration production
  cd "${_sourcedir}/frontend"
}

# ============================================================
# PACKAGE
# ============================================================
package() {
  cd "${srcdir}"
  local _sourcedir="${srcdir}/android-cuttlefish-${pkgver}"
  [[ -d "${_sourcedir}" ]] || _sourcedir="${srcdir}/android-cuttlefish-${pkgver/v/}"
  cd "${_sourcedir}"

  # Create all target directories
  local _cuttlefish_common="${pkgdir}/usr/lib/cuttlefish-common"
  local _cuttlefish_bin="${_cuttlefish_common}/bin"
  local _cuttlefish_lib64="${_cuttlefish_common}/lib64"
  local _cuttlefish_etc="${_cuttlefish_common}/etc"
  local _webrtc_assets="${pkgdir}/usr/share/webrtc/assets"
  local _operator_share="${pkgdir}/usr/share/cuttlefish-common/operator"
  local _systemd_dir="${pkgdir}/usr/lib/systemd/system"

  mkdir -p "${_cuttlefish_bin}" "${_cuttlefish_lib64}" "${_cuttlefish_etc}" \
           "${_webrtc_assets}" "${_operator_share}" "${_systemd_dir}" \
           "${pkgdir}/usr/bin" \
           "${pkgdir}/etc/modules-load.d" \
           "${pkgdir}/etc/NetworkManager/conf.d" \
           "${pkgdir}/etc/security/limits.d" \
           "${pkgdir}/etc/default" \
           "${pkgdir}/etc/modprobe.d" \
           "${pkgdir}/etc/rsyslog.d" \
           "${pkgdir}/etc/ssh" \
           "${pkgdir}/etc/nginx/sites-available" \
           "${pkgdir}/etc/cuttlefish-common" \
           "${pkgdir}/etc/cuttlefish-common/operator/cert" \
           "${pkgdir}/etc/cuttlefish-orchestration/ssl/cert" \
           "${pkgdir}/var/lib/cuttlefish-common"

  # =============================================================
  # 1. Bazel-built binaries and files
  # =============================================================
  local _bazel_base="${_sourcedir}/base/cvd/bazel-bin"
  local _cvd_pkg="${_bazel_base}/cuttlefish/package"
  local _cvd_out="${_cvd_pkg}/cuttlefish-common"

  # Copy the entire cuttlefish-common directory built by Bazel
  if [[ -d "${_cvd_out}" ]]; then
    cp -a "${_cvd_out}/" "${_cuttlefish_common}/"
  fi

  # Copy defaults package binary
  if [[ -d "${_cvd_pkg}/cuttlefish-integration" ]]; then
    cp -a "${_cvd_pkg}/cuttlefish-integration/bin/"* "${pkgdir}/usr/bin/" 2>/dev/null || true
  fi

  # Copy metrics package
  if [[ -d "${_cvd_pkg}/cuttlefish-metrics" ]]; then
    cp -a "${_cvd_pkg}/cuttlefish-metrics/"* "${_cuttlefish_common}/" 2>/dev/null || true
  fi

  # Copy capability_query.py
  cp -a "${_sourcedir}/base/host/deploy/capability_query.py" "${_cuttlefish_bin}/" 2>/dev/null || true

  # =============================================================
  # 2. Config files from host/packages/
  # =============================================================
  # cuttlefish-base configs
  cp -a "${_sourcedir}/base/host/packages/cuttlefish-base/etc/"* "${pkgdir}/etc/" 2>/dev/null || true

  # cuttlefish-integration configs
  cp -a "${_sourcedir}/base/host/packages/cuttlefish-integration/etc/"* "${pkgdir}/etc/" 2>/dev/null || true

  # cuttlefish-orchestration config (nginx)
  cp -a "${_sourcedir}/frontend/host/packages/cuttlefish-orchestration/etc/"* "${pkgdir}/etc/" 2>/dev/null || true

  # =============================================================
  # 3. Go-built binaries (frontend)
  # =============================================================
  install -Dm755 "${_sourcedir}/frontend/src/host_orchestrator/host_orchestrator" \
    "${_cuttlefish_bin}/host_orchestrator"
  install -Dm755 "${_sourcedir}/frontend/src/operator/operator" \
    "${_cuttlefish_bin}/operator"

  # =============================================================
  # 4. WebUI (Angular build output from frontend/operator)
  # =============================================================
  if [[ -d "${_sourcedir}/frontend/src/operator/webui/dist" ]]; then
    cp -a "${_sourcedir}/frontend/src/operator/webui/dist/static/"* "${_operator_share}/static/" 2>/dev/null || true
    # Copy intercept binary if present
    ls "${_sourcedir}/frontend/src/operator/intercept"* 2>/dev/null && \
      cp -a "${_sourcedir}/frontend/src/operator/intercept"* "${_operator_share}/" 2>/dev/null || true
  fi

  # =============================================================
  # 5. Symlinks (from cuttlefish-base.links)
  # =============================================================
  # cvd -> /usr/bin/cvd
  ln -sf "/usr/lib/cuttlefish-common/bin/cvd" "${pkgdir}/usr/bin/cvd"

  # Arch-specific symlinks (x86_64 host)
  ln -sf "../graphics_detector" \
    "${_cuttlefish_bin}/x86_64-linux-gnu/gfxstream_graphics_detector" 2>/dev/null || true
  ln -sf "../libvk_swiftshader.so" \
    "${_cuttlefish_bin}/x86_64-linux-gnu/libvk_swiftshader.so" 2>/dev/null || true
  ln -sf "../libvk_lavapipe.so" \
    "${_cuttlefish_lib64}/vulkan.lvp.so" 2>/dev/null || true
  ln -sf "../libvk_swiftshader.so" \
    "${_cuttlefish_lib64}/vulkan.pastel.so" 2>/dev/null || true

  # mtools symlinks
  ln -sf "mtools" "${_cuttlefish_bin}/mcopy" 2>/dev/null || true
  ln -sf "mtools" "${_cuttlefish_bin}/mmd" 2>/dev/null || true
  ln -sf "fsck.f2fs" "${_cuttlefish_bin}/resize.f2fs" 2>/dev/null || true

  # =============================================================
  # 6. Default config files
  # =============================================================
  # cf_defaults config (from base/debian/cf_defaults)
  if [[ -f "${_sourcedir}/base/debian/cf_defaults" ]]; then
    cp -a "${_sourcedir}/base/debian/cf_defaults" "${pkgdir}/etc/cuttlefish-common/cf_defaults"
  fi

  # Default env for host-resources
  install -Dm644 "${_sourcedir}/base/debian/cuttlefish-base.cuttlefish-host-resources.default" \
    "${pkgdir}/etc/default/cuttlefish-host-resources"

  # =============================================================
  # 7. Udev rules
  # =============================================================
  install -Dm644 "${_sourcedir}/base/debian/cuttlefish-base.udev" \
    "${pkgdir}/usr/lib/udev/rules.d/99-cuttlefish.rules"

  # =============================================================
  # 8. Systemd services (Arch-native, no Debian init dependency)
  # =============================================================

  # cuttlefish-host-resources.service -> runs setup script
  install -Dm755 "${srcdir}/arch-cuttlefish-network-setup.sh" \
    "${_cuttlefish_bin}/cuttlefish-network-setup"
  cat > "${_systemd_dir}/cuttlefish-host-resources.service" <<-SERVICEEOF
[Unit]
Description=Cuttlefish host network setup (bridges, taps, firewall)
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/lib/cuttlefish-common/bin/cuttlefish-network-setup start
ExecStop=/usr/lib/cuttlefish-common/bin/cuttlefish-network-setup stop
TimeoutSec=5min

[Install]
WantedBy=multi-user.target
SERVICEEOF

  # cuttlefish-operator.service
  cat > "${_systemd_dir}/cuttlefish-operator.service" <<-SERVICEEOF
[Unit]
Description=Cuttlefish operator service (WebRTC signaling)
After=network-online.target
Requires=cuttlefish-host-resources.service

[Service]
Type=simple
User=_cutf-operator
Group=cvdnetwork
RuntimeDirectory=cuttlefish
RuntimeDirectoryMode=0775
ExecStart=/usr/lib/cuttlefish-common/bin/operator \\
    --log_file=/run/cuttlefish/operator.log \\
    --socket_path=/run/cuttlefish/operator \\
    --tls_cert_dir=/etc/cuttlefish-common/operator/cert
ExecStartPre=/usr/lib/cuttlefish-common/bin/operator-gencert.sh
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
SERVICEEOF

  # operator TLS cert generator
  cat > "${_cuttlefish_bin}/operator-gencert.sh" <<-'CERTEOF'
#!/usr/bin/env bash
set -e
CERT_DIR="${operator_tls_cert_dir:-/etc/cuttlefish-common/operator/cert}"
CERT_FILE="${CERT_DIR}/cert.pem"
KEY_FILE="${CERT_DIR}/key.pem"
if [[ -f "$CERT_FILE" && -f "$KEY_FILE" ]]; then
  echo "TLS certificates already exist" >&2
else
  mkdir -p "${CERT_DIR}"
  openssl req -newkey rsa:4096 -x509 -sha256 -days 36000 -nodes \
    -out "${CERT_FILE}" -keyout "${KEY_FILE}" -subj "/C=US"
  chown _cutf-operator:cvdnetwork "${CERT_FILE}" "${KEY_FILE}"
fi
CERTEOF
  chmod 755 "${_cuttlefish_bin}/operator-gencert.sh"

  # cuttlefish-host_orchestrator.service
  install -Dm644 "${_sourcedir}/frontend/host/packages/cuttlefish-orchestration/etc/nginx/sites-available/cuttlefish-orchestration.conf" \
    "${pkgdir}/etc/nginx/sites-available/cuttlefish-orchestration.conf"
  cat > "${_systemd_dir}/cuttlefish-host_orchestrator.service" <<-SERVICEEOF
[Unit]
Description=Cuttlefish Host Orchestrator service
After=network-online.target nginx.service
Wants=network-online.target
Requires=cuttlefish-host-resources.service

[Service]
Type=simple
User=httpcvd
RuntimeDirectory=cuttlefish
RuntimeDirectoryMode=0775
ExecStartPre=/usr/bin/systemctl start systemd-journal-gatewayd
ExecStartPre=/usr/bin/openssl req -newkey rsa:4096 -x509 -sha256 -days 36000 -nodes \\
    -out /etc/cuttlefish-orchestration/ssl/cert/cert.pem \\
    -keyout /etc/cuttlefish-orchestration/ssl/cert/key.pem \\
    -subj "/C=US"
ExecStart=/usr/lib/cuttlefish-common/bin/host_orchestrator \\
    --log_file=/run/cuttlefish/host_orchestrator.log \\
    --cvd_artifacts_dir=/var/lib/cuttlefish-common
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
SERVICEEOF

  # =============================================================
  # 10. Remove Bazel metadata artifacts
  # =============================================================
  find "${_cuttlefish_common}" -name '*.repo_mapping' -delete 2>/dev/null || true
  find "${_cuttlefish_common}" -name '*.runfiles*' -exec rm -rf {} + 2>/dev/null || true
  find "${pkgdir}/usr/bin" -name '*.repo_mapping' -delete 2>/dev/null || true
  find "${pkgdir}/usr/bin" -name '*.runfiles*' -exec rm -rf {} + 2>/dev/null || true
  find "${_cuttlefish_etc}" -type f -exec chmod 644 {} + 2>/dev/null || true

  # =============================================================
  # 11. Clean up empty dirs
  # =============================================================
  find "${pkgdir}" -type d -empty -delete 2>/dev/null || true

  echo ":: Package installed to ${pkgdir}"
}
