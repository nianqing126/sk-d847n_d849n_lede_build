# Skyworth SK-D847N / SK-D849N 云编译（基于 coolsnowwolf/lede）

把原来两个独立仓库（`nianqing126/sk-d847n-cm-zwrt`、`nianqing126/sk-d849n-cm-zwrt`）
**合并为一个**，并把固件基座从 `fxfall/ZWRT` 改为 [`coolsnowwolf/lede`](https://github.com/coolsnowwolf/lede)。

生成时间：2026-12-16 23:25 CST

---

## 1. 为什么要换到 lede（关键结论）

逐文件核对 `coolsnowwolf/lede`（master，2026-12-16 仍在活跃更新）后确认：
**lede 官方已经完整内置了 ZX279133 平台的 PCIe / WOE / NPU / SQM / PON 全套支持**：

| 能力 | lede 官方位置 | 证据 |
|---|---|---|
| 内核 | `target/linux/zte/`，`KERNEL_PATCHVER:=7.3` | 与原 ZWRT next 同源 |
| PCIe 控制器 | `patches-7.3/242-pci-zx279133-pcie.patch` | config 已 `CONFIG_PCIE_ZX279133=y` |
| PCIe 引脚复用 | `patches-7.3/110-pinctrl-zx279133.patch` | 已含 `pcie0/pcie1` function |
| WOE 0-CPU 卸载 | `patches-7.3/428-net-zx279133-wifi-woe-offload.patch` | dtsi 有 `&woe` 节点 |
| dtsi 节点 | `zx279133.dtsi` | 含 `&pcie0/&msi0/&pcie1/&msi1/&woe/&nppt/&pon_port/&spifc` |
| IPTV / SQM / PON 包 | `package/zte/`（21 个包） | 含 `luci-app-zte-iptv`、`luci-app-zte-sqm` 等 |

**因此原 ZWRT 仓库里的这些补丁在 lede 上会冲突/冗余，全部弃用**：
`0001-config-7.3-enable-zx279133-pcie.patch`、`246/247-pci patch`、
`pcie-zx279133.c`、`modules.mk`（`mt7915e-intree` 自定义包）。

WiFi 直接用 lede 官方 `kmod-mt7915e`（in-tree mt76），固件 `mt7916_*.bin`
仍由本仓库 overlay 的 `base-files/lib/firmware/mediatek/` 提供。

> **换基线的意义**：你先前锁 `d3e73022` 后仍整机重启、且拿不到日志。lede 与那条分支
> 不是同一条代码线（独立维护、内核 7.3、patch 持续在修），值得一试看重启是否消失。
> 但需明确：**这只是换基座验证，不保证解决重启**；若仍重启，仍需日志落盘 / TTL 抓 panic。

---

## 2. 目录结构

```
.
├── .github/workflows/build.yml      # 云编译入口：输入 device / version / changelog
├── scripts/build.sh                 # 通用编译脚本（无 heredoc，防网页上传截断）
├── defconfigs/
│   ├── sk-d847n                     # D847N 配置
│   └── sk-d849n                     # D849N 配置
├── devices/
│   ├── sk-d847n/overlay/...         # D847N 机型专属：DTS + board profile + base-files
│   └── sk-d849n/overlay/...         # D849N 机型专属（分区布局与 CU 版不同）
└── README.md
```

`devices/<机型>/overlay/` 内容（每个机型各一份）：
- `target/linux/zte/files/arch/arm64/boot/dts/zte/zx279133-skyworth-<机型>.dts`
- `target/linux/zte/image/boards/community/skyworth_<机型>.mk`
- `target/linux/zte/zx279133/base-files/etc/...`（SMP IRQ/RPS、网络默认、`11-mt7916-caldata`）
- `target/linux/zte/zx279133/base-files/lib/firmware/mediatek/mt7916_*.bin`（4 个 WiFi 固件）

---

## 3. 两个机型的实际差异（逐文件核对结论）

原两个仓库是**镜像结构**，两版 DTS 除机型名与 `compatible` 外完全相同（同一块主板设计）：
GPIO、LED、PCIe 引脚、2.5G PHY、PON BOSA 全部一致。**唯一实质差异是 Flash 分区布局**：

| 项 | SK-D847N | SK-D849N (CM) |
|---|---|---|
| model / compatible | `skyworth,sk-d847n` | `skyworth,sk-d849n` |
| kernel 分区 | `0x2200000` 32M | `0x2200000` 32M |
| ubi 分区 | `0x9c00000` 96M | `0x9c00000` 96M |
| 默认 LAN IP | `192.168.10.1` | `192.168.20.1`（原注释写 10.1，**不一致**） |

关于 LAN IP：原 d849n 脚本注释说 10.1，实际设 `192.168.20.1`。本包**保持原值 192.168.20.1**
未改，以免改变你的既有习惯；如要改回 10.1，编辑
`devices/sk-d849n/overlay/.../uci-defaults/99-zz-sk-d849n-network` 一行即可。

另外两处原仓库自身的问题，在本包中已修正：
- `d847n` 原脚本用 `ZWRT_COMMIT=next`（不稳定）→ 本包统一改用 lede，不再有此变量。
- `d847n` 原脚本用 python heredoc（网页上传会截断）→ 本包脚本全部为单行 sed，无 heredoc。
- README 原写锁定 `a7cadb83...`、脚本写 `d3e73022...`（不一致）→ 本包统一以 lede master 为准。

---

## 4. 使用方法

### 4.1 云编译（推荐）
1. 用本目录内容新建 GitHub 仓库（例如 `sk-zwrt-lede`）， push 到 `main`。
2. 进入 Actions → 选中 **Build Skyworth SK-D847N / SK-D849N firmware** → Run workflow。
3. 输入：
   - `device`：选 `sk-d847n` 或 `sk-d849n`
   - `version`：如 `r1-lede-20261216`
   - `changelog`：本次改动说明
4. 编译完成后在 Release / Artifacts 下载：
   - `<device>-initramfs.itb`（首次刷机内存启动，不写 Flash）
   - `<device>-sysupgrade.bin`（正式刷入 / 在线升级）
   - `<device>.manifest`、SHA256SUMS、VERSION.txt

### 4.2 固定 lede 版本（可选，推荐用于复现/排障）
`scripts/build.sh` 里默认拉 `coolsnowwolf/lede` 的 `master`。如需锁定，
在 Workflow 的 Build 步加环境变量 `LEDE_COMMIT=<SHA>`，并在脚本中
`git checkout -f "$LEDE_COMMIT"`（脚本已支持 `LEDE_COMMIT` 变量）。

### 4.3 本地编译
```bash
DEVICE=sk-d847n ./scripts/build.sh     # 或 sk-d849n
```

---

## 5. 刷机步骤（沿用原仓库，IP 以你机型为准）

1. 3.3V USB-TTL（`115200 8N1`），电脑网线接 **LAN1（2.5G 口）**，电脑 IP 设
   `192.168.1.12/24`，TFTP 根放入 `<device>-initramfs.itb`。
2. U-Boot 下：
   ```
   setenv ipaddr 192.168.1.1
   setenv serverip 192.168.1.12
   tftpboot 0x84000000 <device>-initramfs.itb
   bootm 0x84000000
   ```
3. 进入系统后上传 `<device>-sysupgrade.bin` 到 `/tmp/`，执行：
   ```
   sysupgrade -n /tmp/<device>-sysupgrade.bin
   ```
4. 完成后默认管理地址：`sk-d847n` 为 `192.168.10.1`，`sk-d849n` 为 `192.168.20.1`。

> **PPPoE 提示**（原 README）：ZX279133 NPU 微码仅支持 `pon` 光口做 PPPoE 硬件封装。
> 若用电口（lan1~lan4）拨号且开硬件卸载，可能触发 HTTPS 超时黑洞。
> 解决：关闭硬件流卸载、保留软件流卸载：
> ```
> uci set firewall.@defaults[0].flow_offloading_hw='0'
> uci set firewall.@defaults[0].flow_offloading='1'
> uci commit firewall
> ```

---

## 6. 风险与待验证清单（务必看）

1. **首次编译产物名需在日志核对**：`scripts/build.sh` 用 `*-squashfs-sysupgrade.bin`
   匹配镜像。若 lede 某次改了命名，脚本会报 "sysupgrade.bin not found"，届时按实际文件名
   调整 `find_img` 的匹配串即可（其它逻辑无需动）。
2. **UPnP 中文包**：defconfig 保留 `luci-i18n-upnp-zh-cn`。若 `make defconfig` 报该包不存在，
   删除该行即可（不影响功能，仅缺中文翻译）。
3. **WOE 加速需重测**：lede 的 NPU/WOE 与原 ZWRT 不是同一实现线，迁移后请重新测速与 CPU
   占用，不要直接套用之前的“5G 2401M/低 CPU”结论。
4. **整机重启问题**：换 lede 是验证方向，不保证解决。若仍重启，需做日志落盘或 TTL 抓
   kernel panic（此前已备 `SK-849n-日志落盘-定位重启-20261216_2308` 包可用）。
5. **D849N 分区**：使用 CM 版自带 DTS（kernel@0x2200000 32M + ubi@0x9c00000 96M），
   **不要**换成 lede 官方 D849N-CU 的布局（kernel@0x200000 22M + ubi@0x2000000 224M），
   否则会破坏原厂双启动分区。

---

## 7. 与两个原仓库的关系

- 本仓库由 `nianqing126/sk-d847n-cm-zwrt` 与 `nianqing126/sk-d849n-cm-zwrt` 合并而来，
  基座从 `fxfall/ZWRT` 换成 `coolsnowwolf/lede`（已内置 ZX279133 全套 PCIe/WOE/NPU/SQM）。
- workflow / build.sh 为**重写的新文件**；defconfigs 按 lede 包名适配；
  机型专属 overlay 从原仓库**原样复制**（仅按机型分目录存放）。
- d849n 的 `99-zz-sk-d849n-network` 仍为原值 192.168.20.1（未改，仅集中存放）。
