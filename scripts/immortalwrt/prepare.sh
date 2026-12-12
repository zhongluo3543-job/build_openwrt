# 注意：此脚本直接在 GitHub Actions Runner 宿主机运行（原生编译，不使用 Docker）
set -Eeuo pipefail
#
# p: 打印日志
# clone: git浅克隆，参数1: 分支名 参数2: 仓库地址 参数3: 目标目录
# set_env: 设置环境变量，参数1: 变量名 参数2: 变量值
#
# 运行到这个脚本时原生编译依赖已安装；${workdir} 和 ${ffdir} 已设置
#

p "配置 git"
git config --global user.name "github-actions[bot]"
git config --global user.email "41898282+github-actions[bot]@users.noreply.github.com"
git config --global core.abbrev auto


p "使用上海时区"
export TZ="Asia/Shanghai"

p "获取基础变量"
build_date=$(date +%Y.%m.%d)
# 上游 immortalwrt/immortalwrt 不发布 GitHub Releases，稳定版本以版本标签为准。
latest_tag=$(git ls-remote --tags --refs "${immortalwrt_repo}" 'v[0-9]*' \
  | awk -F/ '{print $NF}' \
  | sort -V \
  | tail -n 1)
case "$latest_tag" in
  v[0-9]*) latest_release="${latest_tag#v}" ;;
  *) echo "无法获取 ImmortalWrt 最新稳定版标签，请检查上游 tags: $latest_tag" >&2; exit 1 ;;
esac
. set_env "build_date" "${build_date}"
. set_env "latest_release" "${latest_release}"


p "克隆 immortalwrt 到 ${workdir}/openwrt"
. set_env "wrtdir" "${workdir}/openwrt"
# self-hosted runner 使用持久磁盘；清理源码树，避免旧源码污染本次构建。
rm -rf "${wrtdir}" "${workdir}/other"
umask 0022
clone "v${latest_release}" ${immortalwrt_repo} ${wrtdir}
pushd ${wrtdir}
git config core.filemode false # 忽略权限变更
popd

p "获取内核版本"
current_version=$(sed -n 's/^KERNEL_PATCHVER:=//p' ${wrtdir}/target/linux/armsr/Makefile)
kernel_version=$(sed -n "s/^LINUX_VERSION-${current_version} = //p" ${wrtdir}/target/linux/generic/kernel-${current_version})
. set_env "current_version" "${current_version}"
. set_env "kernel_version" "${current_version}${kernel_version}"

p "下载其它仓库"
. set_env "otherdir" "${workdir}/other"
clone master ${immortalwrt_luci_repo} ${otherdir}/imm_luci_ma & pid1=$!
clone master ${immortalwrt_pkg_repo} ${otherdir}/imm_pkg_ma & pid2=$!
clone master ${v2ray_geodata_repo} ${otherdir}/v2ray_geodata & pid3=$!
clone main ${amlogic_repo} ${otherdir}/amlogic & pid4=$!
clone main ${podman_repo} ${otherdir}/podman & pid5=$!
clone master ${openwrt_add_repo} ${otherdir}/openwrt-add & pid6=$!
clone master https://github.com/kenzok8/small ${otherdir}/honk-feed & pid7=$!
clone_status=0
for pid in "$pid1" "$pid2" "$pid3" "$pid4" "$pid5" "$pid6" "$pid7"; do
  if ! wait "$pid"; then
    clone_status=1
  fi
done
if [ "$clone_status" -ne 0 ]; then
  echo "一个或多个依赖仓库克隆失败，停止准备流程。" >&2
  exit 1
fi
sync

p "一些调整"
p "编译优化"
sed -i 's/Os/O2/g' ${wrtdir}/include/target.mk
p "删除 apk 提示"
rm -f ${wrtdir}/package/base-files/files/etc/profile.d/apk-cheatsheet.sh


p ">>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>"


p "进入编译目录 ${wrtdir}"
cd ${wrtdir}

p "更新 Feeds"
./scripts/feeds update -f -a
./scripts/feeds install -f -a


p "luci-app-attendedsysupgrade"
sed -i '/luci-app-attendedsysupgrade/d' ./feeds/luci/collections/luci-nginx/Makefile

p "应用自定义修改"
mkdir -p ./package/add
p "vermagic"
sed -i '/CONFIG_BUILDBOT/d' ./include/feeds.mk
sed -i 's/;)\s*\\/; \\/' ./include/feeds.mk


p "Nginx"
sed -i "s/large_client_header_buffers 2 1k/large_client_header_buffers 4 32k/g" ./feeds/packages/net/nginx-util/files/uci.conf.template
sed -i "s/client_max_body_size 128M/client_max_body_size 2048M/g" ./feeds/packages/net/nginx-util/files/uci.conf.template
sed -i '/client_max_body_size/a\\tclient_body_buffer_size 8192M;' ./feeds/packages/net/nginx-util/files/uci.conf.template
sed -i '/client_max_body_size/a\\tserver_names_hash_bucket_size 128;' ./feeds/packages/net/nginx-util/files/uci.conf.template
sed -i '/ubus_parallel_req/a\        ubus_script_timeout 600;' ./feeds/packages/net/nginx/files-luci-support/60_nginx-luci-support
sed -ri "/luci-webui.socket/i\ \t\tuwsgi_send_timeout 600\;\n\t\tuwsgi_connect_timeout 600\;\n\t\tuwsgi_read_timeout 600\;" ./feeds/packages/net/nginx/files-luci-support/luci.locations
sed -ri "/luci-cgi_io.socket/i\ \t\tuwsgi_send_timeout 600\;\n\t\tuwsgi_connect_timeout 600\;\n\t\tuwsgi_read_timeout 600\;" ./feeds/packages/net/nginx/files-luci-support/luci.locations
p "uwsgi"
sed -i 's,procd_set_param stderr 1,procd_set_param stderr 0,g' ./feeds/packages/net/uwsgi/files/uwsgi.init
sed -i 's,buffer-size = 10000,buffer-size = 131072,g' ./feeds/packages/net/uwsgi/files-luci-support/luci-webui.ini
sed -i 's,logger = luci,#logger = luci,g' ./feeds/packages/net/uwsgi/files-luci-support/luci-webui.ini
sed -i '$a cgi-timeout = 600' ./feeds/packages/net/uwsgi/files-luci-support/luci-*.ini
sed -i 's/threads = 1/threads = 2/g' ./feeds/packages/net/uwsgi/files-luci-support/luci-webui.ini
sed -i 's/processes = 3/processes = 4/g' ./feeds/packages/net/uwsgi/files-luci-support/luci-webui.ini
sed -i 's/cheaper = 1/cheaper = 2/g' ./feeds/packages/net/uwsgi/files-luci-support/luci-webui.ini
# rpcd
sed -i 's/option timeout 30/option timeout 60/g' ./package/system/rpcd/files/rpcd.config
sed -i 's#20) \* 1000#60) \* 1000#g' ./feeds/luci/modules/luci-base/htdocs/luci-static/resources/rpc.js

p "配置优化"
echo "
# 调优部分

# 确保缓冲区足够用，7.5MB的udp和6MB的tcp对于路由器足够大了
net.core.rmem_max = 7500000
net.core.wmem_max = 7500000
net.ipv4.tcp_rmem = 4096 131072 6291456
net.ipv4.tcp_wmem = 4096 16384 6291456

# 开启 TCP 连接复用 (主要用于出站连接，对作为客户端时有效)
net.ipv4.tcp_tw_reuse = 1

# 开启 TCP Fast Open
# 1: 仅作为客户端开启
# 2: 仅作为服务端开启
# 3: 两端都开启
# 应该设置为1, 3在国内会导致海外包被丢弃
net.ipv4.tcp_fastopen = 1

# 开启 MPTCP，默认不打开
# net.mptcp.mptcp_enabled = 1

# 关闭 MTU 探测，国内开启会有反效果
net.ipv4.tcp_mtu_probing = 0

# 默认是 1 (1/2 是数据, 1/2 是元数据)。
# 改为 -2 (3/4 是数据, 1/4 是元数据)。
# 在不增加 total 内存消耗的情况下，TCP 窗口变大 50%
net.ipv4.tcp_adv_win_scale = -2

# Cloudflare 设为 6MB (6291456)。
# tcp_rmem max 只有 6MB，这里设为 5MB 即可。
# 逻辑：当接收队列中的数据小于这个值时，如果不幸发生内存满，允许尝试整理(collapse)以挽救数据。
# 超过这个值，直接丢包，避免 CPU 飙升导致的高延迟。
net.ipv4.tcp_collapse_max_bytes = 5242880

# 系统级别最大打开文件数
fs.file-max = 65535

" >> ./package/base-files/files/etc/sysctl.d/10-default.conf
p "NETKIT"
sed -i '/NETKIT/c\CONFIG_NETKIT=y' ./target/linux/generic/config-${current_version}


p "node"
rm -rf ./feeds/packages/lang/node/node
clone packages-24.10 ${node_repo} ./feeds/packages/lang/node/node
p "golang"
rm -rf ./feeds/packages/lang/golang
clone 27.x ${golang_repo} ./feeds/packages/lang/golang
p "rust"
rm -rf ./feeds/packages/lang/rust
clone main ${rust_repo} ./feeds/packages/lang/rust
p "Coremark"
rm -rf ./feeds/packages/utils/coremark
cp -rf ${otherdir}/openwrt-add/legacy/openwrt_pkgs/coremark ./feeds/packages/utils/coremark

p "替换 sing-box"
rm -rf ./feeds/packages/net/sing-box/*
wget https://github.com/coolsnowwolf/packages/raw/refs/heads/master/net/sing-box/Makefile -O ./feeds/packages/net/sing-box/Makefile
p "移除重复代理平台集成"
rm -rf ./feeds/luci/applications/luci-app-v2raya ./feeds/packages/net/v2raya
rm -rf ./feeds/luci/applications/luci-app-passwall
rm -rf ./package/add/openwrt_helloworld
rm -rf ./package/add/luci-app-nikki

p "Honk 核心与 LuCI"
mkdir -p ./package/add
cp -rf ${otherdir}/honk-feed/honk ./package/add/
cp -rf ${otherdir}/honk-feed/luci-app-honk ./package/add/

p "MosDNS"
rm -rf ./feeds/packages/net/{v2ray-geodata,mosdns}
cp -rf ${otherdir}/openwrt-add/apps/luci-app-mosdns ./package/add/luci-app-mosdns
cp -rf ${otherdir}/v2ray_geodata ./package/add/v2ray-geodata

p "Podman"
cp -rf ${otherdir}/podman ./package/luci-app-podman
sed -i 's#admin/#&services/#g' ./package/luci-app-podman/htdocs/luci-static/resources/podman/model/{Pod.js,Image.js,Model.js,Container.js}
sed -i 's#admin/#&services/#g' ./package/luci-app-podman/htdocs/luci-static/resources/view/podman/{overview.js,container.js,pod.js,pod-tab/info.js}
sed -i 's#admin/#&services/#g' ./package/luci-app-podman/root/usr/share/luci/menu.d/luci-app-podman.json

p "Nlbw 带宽监控"
sed -i 's/services/network/g' ./feeds/luci/applications/luci-app-nlbwmon/root/usr/share/luci/menu.d/luci-app-nlbwmon.json
sed -i 's/services/network/g' ./feeds/luci/applications/luci-app-nlbwmon/htdocs/luci-static/resources/view/nlbw/config.js
p "Bandix 流量监控"
# OpenWrt-Add 将 Bandix 源码包放在 apps/openwrt-bandix/openwrt-bandix/ 二级目录。
rm -rf ./package/add/openwrt-bandix ./package/add/luci-app-bandix
mkdir -p ./package/add
cp -rf ${otherdir}/openwrt-add/apps/openwrt-bandix/openwrt-bandix ./package/add/openwrt-bandix
cp -rf ${otherdir}/openwrt-add/apps/luci-app-bandix/luci-app-bandix ./package/add/luci-app-bandix
# 上游 Makefile 的版本占位符为 null，固定到对应的 aarch64 musl 发布版本。
test -f ./package/add/openwrt-bandix/Makefile
sed -i \
  -e "s/^PKG_VERSION:=null$/PKG_VERSION:=0.12.12/" \
  -e "s/^RUST_BANDIX_VERSION:=null$/RUST_BANDIX_VERSION:=0.12.12/" \
  -e "s/PKG_HASH:=skip/PKG_HASH:=9d3c0266e966b879dd5a1a447fc5e37925c2d5fb006865e4d4ea53b68d652cc/" \
  ./package/add/openwrt-bandix/Makefile
test -f ./package/add/luci-app-bandix/Makefile
p "Samba4 网络共享"
sed -i 's/nas/services/g' ./feeds/luci/applications/luci-app-samba4/root/usr/share/luci/menu.d/luci-app-samba4.json
p "硬盘休眠"
sed -i 's/nas/services/g' ./feeds/luci/applications/luci-app-hd-idle/root/usr/share/luci/menu.d/luci-app-hd-idle.json
p "Filebrowser 文件管理器"
rm -rf ./feeds/luci/applications/luci-app-filebrowser-go ./feeds/packages/utils/filebrowser
cp -rf ${otherdir}/openwrt-add/legacy/openwrt_pkgs/{filebrowser,luci-app-filebrowser-go} ./package/add/

p "晶晨宝盒"
cp -rf ${otherdir}/amlogic/luci-app-amlogic ./package/add/


p "Vermagic 内核兼容模块"
wget https://downloads.immortalwrt.org/releases/${latest_release}/targets/armsr/armv8/profiles.json
jq -r '.linux_kernel.vermagic' profiles.json > .vermagic
cat .vermagic
sed -i -e 's/^\(.\).*vermagic$/\1cp $(TOPDIR)\/.vermagic $(LINUX_DIR)\/.vermagic/' ./include/kernel-defaults.mk
rm -f profiles.json


p "复制自定义文件目录"
cp -rf ${ffdir}/files ./files
chmod 0755 ./files/etc/hotplug.d/iface/95-n1-wan-management

p "AP6255 NVRAM 校准文件"
mkdir -p ./files/lib/firmware/brcm
curl -fsSL --retry 3 --retry-delay 2 \
  https://raw.githubusercontent.com/armbian/firmware/5c2a0a4b2f438a2dcb60720face971d263286d8b/nvram_ap6255.txt \
  | sed '/^macaddr=/d' > ./files/lib/firmware/brcm/brcmfmac43455-sdio.txt
test -s ./files/lib/firmware/brcm/brcmfmac43455-sdio.txt

mkdir -p ./files/etc/uci-defaults
cp -f ${ffdir}/scripts/immortalwrt/zzz-default-settings ./files/etc/uci-defaults/
p "banner"
sed -i 's/@WRT_DISTRIB@/ImmortalWrt/g' ./files/etc/banner


p "清理临时文件"
rm -rf ${otherdir}
find ./ -name *.orig | xargs rm -f
find ./ -name *.rej | xargs rm -f

p "原生源码准备脚本结束"
