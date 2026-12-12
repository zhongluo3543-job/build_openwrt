#!/usr/bin/env bash
set -Eeuo pipefail

p() { echo "    >> $*"; }

p "安装 ImmortalWrt 原生编译依赖"
sudo apt-get update
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
  build-essential clang flex bison g++ gawk gcc-multilib gettext git \
  libncurses-dev libssl-dev zlib1g-dev libelf-dev libzstd-dev \
  python3 python3-dev python3-setuptools python3-yaml python3-pyelftools \
  rsync swig time unzip 7zip wget curl jq zstd file ccache \
  device-tree-compiler xsltproc
sudo apt-get clean
sudo rm -rf /var/lib/apt/lists/*

p "初始化原生编译目录"
workdir_host="${HOME}/ci"
workdir="${workdir_host}"
ffdir="${workdir}/ffos"
mkdir -p "${workdir_host}"
rm -rf "${ffdir}"
mkdir -p "${ffdir}"
cp -a "${GITHUB_WORKSPACE}/." "${ffdir}/"

{
  echo "workdir=${workdir}"
  echo "workdir_host=${workdir_host}"
  echo "ffdir=${ffdir}"
  echo "openwrt_repo=https://github.com/openwrt/openwrt"
  echo "openwrt_pkg_repo=https://github.com/openwrt/packages"
  echo "openwrt_luci_repo=https://github.com/openwrt/luci"
  echo "immortalwrt_repo=https://github.com/immortalwrt/immortalwrt"
  echo "immortalwrt_pkg_repo=https://github.com/immortalwrt/packages"
  echo "immortalwrt_luci_repo=https://github.com/immortalwrt/luci"
  echo "lede_repo=https://github.com/coolsnowwolf/lede"
  echo "lede_pkg_repo=https://github.com/coolsnowwolf/packages"
  echo "lede_luci_repo=https://github.com/coolsnowwolf/luci"
  echo "istoreos_repo=https://github.com/istoreos/istoreos"
  echo "lienol_pkg_repo=https://github.com/Lienol/openwrt-package"
  echo "passwall_luci_repo=https://github.com/xiaorouji/openwrt-passwall"
  echo "passwall_pkg_repo=https://github.com/xiaorouji/openwrt-passwall-packages"
  echo "diskman_repo=https://github.com/lisaac/luci-app-diskman"
  echo "v2ray_geodata_repo=https://github.com/sbwml/v2ray-geodata"
  echo "nikki_repo=https://github.com/nikkinikki-org/OpenWrt-nikki"
  echo "momo_repo=https://github.com/nikkinikki-org/OpenWrt-momo"
  echo "amlogic_repo=https://github.com/ophub/luci-app-amlogic"
  echo "openwrt_add_repo=https://github.com/QiuSimons/OpenWrt-Add"
  echo "autocore_arm_repo=https://github.com/sbwml/autocore-arm"
  echo "homeproxy_repo=https://github.com/immortalwrt/homeproxy"
  echo "yaof_repo=https://github.com/QiuSimons/YAOF"
  echo "podman_repo=https://github.com/Zerogiven-OpenWRT-Packages/luci-app-podman"
  echo "rust_repo=https://github.com/sbwml/packages_lang_rust"
  echo "node_repo=https://github.com/sbwml/feeds_packages_lang_node-prebuilt"
  echo "golang_repo=https://github.com/sbwml/packages_lang_golang"
} >> "${GITHUB_ENV}"

p "创建原生执行辅助命令"
bin_host="${RUNNER_TEMP}/immortalwrt-bin"
mkdir -p "${bin_host}"

cat > "${bin_host}/p" <<'EOF'
#!/usr/bin/env bash
echo "    >> $*"
EOF

cat > "${bin_host}/set_env" <<'EOF'
#!/usr/bin/env bash
set -e
[ "$#" -eq 2 ] || { echo "set_env <name> <value>" >&2; return 2 2>/dev/null || exit 2; }
export "$1=$2"
if [ -n "${GITHUB_ENV:-}" ]; then
  printf '%s=%s\n' "$1" "$2" >> "$GITHUB_ENV"
fi
EOF

cat > "${bin_host}/d" <<'EOF'
#!/usr/bin/env bash
set -Eeuo pipefail
bash -c "$*"
EOF

cat > "${bin_host}/dr" <<'EOF'
#!/usr/bin/env bash
set -Eeuo pipefail
bash -c "$*"
EOF

cat > "${bin_host}/clone" <<'EOF'
#!/usr/bin/env bash
set -Eeuo pipefail
if [ "$#" -lt 3 ]; then
  echo "用法: clone <branch> <repo_url> <target_dir>" >&2
  exit 2
fi
echo "    >> 浅克隆: $2 (branch: $1) $3"
git clone -q --filter=blob:none --single-branch -b "$1" "$2" "$3"
EOF

chmod 0755 "${bin_host}"/*
echo "${bin_host}" >> "${GITHUB_PATH}"
export PATH="${bin_host}:${PATH}"

p "检查原生编译环境"
echo "CPU threads: $(nproc)"
free -h
df -h "${workdir_host}"
echo "Docker is not used; compilation runs directly on the GitHub Actions runner."
p "原生编译环境准备完成"
