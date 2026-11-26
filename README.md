# PerfMonitor

一个面向 Apple Silicon 的 macOS 性能监控工具，包含主面板、菜单栏、悬浮窗，以及命令行（CLI）、HTTP API 和 MCP 三种程序接口。重点回答这几个问题：谁在吃性能、多热、多耗电、有没有撞温度墙、瓶颈在哪、充电和接口对外供电各是多少。

## 下载安装（给朋友）

**要求**：Apple Silicon Mac（M 系列或 A18 Pro），macOS 14 及以上。CPU 功耗在 macOS 27 上依赖 AppleCLPC 计数器，目前支持的芯片见 `CLPC.swift`；不在列表里的会退回到按进程能耗估算。

1. 到 [Releases](../../releases) 下载 `PerfMonitor.zip`，解压后把 `PerfMonitor.app` 拖进「应用程序」。
2. 这个 App 没有 Apple 开发者签名，第一次打开会被 macOS 拦截。任选一种方式放行：
   - 在终端执行下面这条命令，然后正常双击打开：
     ```bash
     xattr -dr com.apple.quarantine /Applications/PerfMonitor.app
     ```
   - 或者先双击一次，然后去「系统设置 → 隐私与安全性」，点「仍要打开」。
3. 可选：安装命令行工具和 MCP 接口：
   ```bash
   ln -sf /Applications/PerfMonitor.app/Contents/MacOS/perfmon ~/.local/bin/perfmon
   claude mcp add -s user perfmonitor -- ~/.local/bin/perfmon mcp
   ```

也可以自己从源码构建（见下一节）。

## 从源码构建

```bash
./scripts/build-app.sh      # 生成签名后的 PerfMonitor.app，包含桌面小组件扩展
./scripts/install-cli.sh    # 把 perfmon 链接到 ~/.local/bin
open PerfMonitor.app
```

构建需要 Xcode 26 及以上（包含 macOS 26 SDK）。全程不需要 root。

**签名**：`build-app.sh` 第一次运行时会生成一个自签名证书，存放在单独的钥匙串文件 `~/Library/Application Support/PerfMonitor/signing/` 里。它不会加入系统的钥匙串列表，也不改任何信任设置。之后每次构建都用这张证书签名，App 的身份保持不变，所以你在「隐私与安全性」里授予的权限不会因为重新构建或更新而丢失。如果改用 ad-hoc 签名，macOS 会把每次构建都当成一个新 App。

## 界面

- **界面风格**：
  - 系统原生工具栏，进程列表放在右侧面板里（可拖动调宽，也可以隐藏）。没有用系统的 NSSplitView：它每一帧都会重新设置鼠标指针，开了辅助功能大指针时会很耗电。
  - 默认是省电外观：窗口背景不透明，卡片是不模糊的半透明底。在工具栏「采样间隔」菜单里可以打开「玻璃效果」：窗口透出桌面模糊，在 macOS 26 及以上卡片、工具栏按钮和进程区控件都用 Liquid Glass。
  - 卡片会铺满窗口，空余高度分给图表；窗口太小时才出现滚动。窗口足够宽时自动排成三列；卡片太窄时，读数会自动换行。
  - 大号数字变化时有翻滚动画。动画由 Core Animation 图层完成，在系统渲染进程里运行，不占用 App 自身的 CPU。
  - 进程区的标签页（CPU / GPU / 内存 / 能耗 / 磁盘 / 网络）切换时，玻璃高亮会滑动过去。
- **主面板**：瓶颈诊断、温度、功耗、CPU（各核心的占用和频率）、GPU（含热限频）、内存（含换页和磁盘 I/O）、充电与供电、硬件信息、传感器（可以展开全部传感器）、进程表。
- **进程浏览器**（相当于活动监视器）：
  - 分为 CPU / 内存 / 能耗 / 磁盘 / 网络五个标签页。
  - 三种视图：所有进程 / 按应用合并 / 层级。
  - 筛选：我的进程、系统进程、其他用户、有窗口的、活跃的、使用 GPU 的。
  - 列宽可拖动、列可拖动排序、点表头排序；在表头右键可以显示或隐藏列，这些设置都会保存。
  - 双击进程打开详情：路径、父进程、启动时间、代码签名、沙盒，打开的文件和网络端口，以及「采样」（`sample` 的调用栈报告）。
  - 右键菜单：采样、限制到能效核、发送信号、退出 / 强制退出、在访达中显示、拷贝 PID 和路径。
  - 可用的列：% CPU、CPU 时间、线程、空闲唤醒、% GPU、GPU 时间、种类（Apple / Intel）、内存、实际内存、峰值内存、功耗、平均功耗、累计能耗、阻止睡眠、磁盘读写、网络收发、PID、父 PID、用户、启动时间。
- **性能追踪**：在后台记录某个应用一段时间里到底用了多少资源，比如「ChatGPT 开一下午，占了我多少 CPU 和电」。
  - 入口：工具栏的波形按钮、菜单栏的「性能追踪」，或在进程列表里右键一个应用选「追踪性能…」。
  - 输入应用名、进程名或 PID，选时长（5 分钟到 8 小时，或一直记录到手动停止）。应用的所有 Helper 进程会合并统计；应用还没打开也可以先开始，打开后自动计入。
  - 结果：平均和峰值 CPU、占整机 CPU 的比例、CPU 时间、平均和峰值内存、CPU 能耗及占整机能耗的比例、GPU（平均和峰值）、磁盘读写、网络下载 / 上传和速率、空闲唤醒；每个子进程的 CPU、能耗、内存、GPU、磁盘、网络也分别列出，配 CPU / 内存 / 功耗 / GPU / 网络 / 磁盘曲线。
  - 记录保存在 `~/Library/Application Support/PerfMonitor/tracks/`。PerfMonitor 退出时正在进行的追踪会标为「已中断」。
  - 能耗只算 CPU 部分（内核按进程记的能耗），不含屏幕、GPU 和内存。
- **菜单栏**：常驻显示 SoC 温度和整机功耗；点开后可以看占用最高的进程，也能开关悬浮窗。
- **桌面小组件**：在桌面右键选择「编辑小组件」，搜索 PerfMonitor 或「性能监控」。支持小号、中号和大号，底板由 macOS 的「图标与小组件样式」决定。大号以彩色圆环显示 CPU、GPU 和内存，另有整机功耗、SoC 温度和 USB‑C 接口供电。小组件读本机现有采样，由 macOS 安排刷新，点按可打开主面板。
- **桌面仪表盘**：从菜单栏或主面板的「桌面仪表盘」开关开启。在桌面层显示液态玻璃、三色负载圆环、整机功耗、温度、电池供电状态及充放电功率。底色和文字随系统浅色、深色外观切换。按住仪表盘即可拖动，应用会记住位置。打开调度中心时自动隐藏。可见时至多每 10 秒刷新一次，复用现有采样。
  - 配色验收记录：浅色模式尚待细看。下次优化玻璃配色时，先复核浅色模式。
- **盒盖采样**：使用电池且已盒盖时，系统若仍醒着，PerfMonitor 每 15 秒采样一次。打开盖子或接电后恢复所选间隔。
- **USB‑C 逐端口供电**：主面板的「充电与供电」显示实时瓦数、近 60 秒时间加权平均和连续供电时间。启动后用已有样本计算均值，采样间断后会重计。MacBook Neo 会标明物理位置，其他机型使用系统提供的端口编号。数据也包含在 HTTP `/v1/status` 与 MCP `get_system_status` 的 `power.ports_out` 中。
- **悬浮窗**：始终置顶，所有桌面都显示，点击它不会抢走当前窗口的焦点。可以拖动，位置会被记住。从主面板右上角的画中画按钮或菜单栏开启。
- **性能档位**：电池和电源两种供电状态可以分别设为“低功耗 / 自动”；支持的机型还会多出“高性能”。
  - 第一次切换时会询问「切换并开启免密码」，选这一项后，切换档位和开启免密码会在同一个密码框里完成，以后切换就不再需要密码。也可以随时点锁形按钮开启或移除。授权会安装 `/etc/sudoers.d/perfmonitor`，安装前先用 `visudo` 校验，规则只允许当前用户执行 `pmset -a/-b/-c lowpowermode 0|1` 和 `powermode 0|1|2`。再点一次锁形按钮即可移除。
  - MacBook Neo 没有“高性能”模式：`pmset -g cap` 里只有 `lowpowermode`，所以“自动”就是最高档。这台机器的持续性能真正受限于被动散热的温度墙。

## 程序接口

只要 PerfMonitor.app 在运行，下面三种接口的数据都直接取自它（同一份数据，不会重复采样）。App 没运行时，CLI 和 MCP 会自己采样（大约需要 1 秒）。

### CLI

```bash
perfmon status            # 一句话摘要、瓶颈诊断、各项指标、最忙的应用
perfmon status --json
perfmon processes --sort power --limit 10
perfmon sensors
perfmon hardware
perfmon watch

perfmon track start ChatGPT --minutes 30       # 开始追踪，30 分钟后自动停止（--no-network 不记录网络）
perfmon track start ChatGPT --minutes 10 --wait  # 等到结束，直接打印汇总
perfmon track list
perfmon track show <记录ID> [--json] [--samples]
perfmon track stop <记录ID 或应用名>
```

追踪由 App 负责记录；App 没运行时，`track start` 会自动在后台启动它。

### HTTP（只监听 127.0.0.1:47823）

```bash
curl http://127.0.0.1:47823/v1/status
curl "http://127.0.0.1:47823/v1/processes?sort=memory&limit=5"
curl http://127.0.0.1:47823/v1/sensors
curl http://127.0.0.1:47823/v1/hardware
curl http://127.0.0.1:47823/v1/findings
curl http://127.0.0.1:47823/v1/tracks
curl "http://127.0.0.1:47823/v1/tracks/<记录ID>?samples=1"
curl -X POST "http://127.0.0.1:47823/v1/tracks/start?target=ChatGPT&minutes=30"
curl -X POST http://127.0.0.1:47823/v1/tracks/<记录ID>/stop
```

只有开始和停止追踪用 POST，其余都是只读的 GET。带 `Origin` 头的 POST（也就是网页发来的）会被拒绝。

JSON 字段统一使用 snake_case，单位写在字段名里：`_pct`、`_w`、`_c`、`_mhz`、`_bytes`、`_bps`。

### MCP（供 Claude Code 等 agent 使用）

```bash
claude mcp add perfmonitor -- ~/.local/bin/perfmon mcp
```

提供 8 个工具：
- 只读：`get_system_status`、`get_top_processes`、`get_sensors`、`get_hardware_info`。
- 性能追踪：`start_tracking`、`stop_tracking`、`list_trackings`、`get_tracking`。只会开始或停止记录，不会改动系统。

## 数据来源

| 指标 | 来源 |
|---|---|
| CPU / ANE 功耗 | macOS 27 上：AppleCLPC 能耗计数器（nJ）；更早的系统：IOReport Energy Model |
| GPU 功耗、频率、热限频 | IOReport（GPU Energy、GPU Performance States、CLTM） |
| 整机功耗 | SMC `PSTR` |
| 充电功率 / USB-C 输入 / 接口对外供电 | AppleSmartBattery：电压×电流、`PowerTelemetryData`、`PowerOutDetails`、`AdapterDetails` |
| 温度 | SMC `Tp0*` `Te0*` `Tg0*` 等，以及 HID PMU/NAND/电量计传感器 |
| 每个进程的功耗 | `proc_pid_rusage` v6 的 `ri_energy_nj`（读不到的系统进程按 CPU 时间估算，标「≈」） |
| 硬件信息 | sysctl、IORegistry、`system_profiler`、CGDisplay 显示模式，以及 Apple 官方规格（MacBook Neo） |

### 为什么 macOS 27 上 CPU 功耗会读到 0

macOS 27 把 IOReport “Energy Model” 组里所有 mJ 单位的计数器（CPU、ANE、DRAM 等）都冻结了，只有 `GPU Energy`（nJ）还在走。macmon 和 Stats 都有人报告过这个问题，MacBook Neo 上也一样。macmon v0.9.0 改为订阅 AppleCLPC 驱动的聚合能耗计数器，绕开了这个问题，本项目沿用了同样的方法。A18 Pro 对应的驱动是 `AppleT8140CLPC`。DRAM 功耗目前没有替代来源，所以界面上不单独显示。

参考：[vladkens/macmon#76](https://github.com/vladkens/macmon/issues/76)、[exelban/stats#3659](https://github.com/exelban/stats/issues/3659)。

## 资源占用（MacBook Neo 实测，2 秒刷新）

| 状态 | PerfMonitor CPU | 内存 |
|---|---|---|
| 主面板在前台 | 约 5% | 约 90–110 MB |
| 主面板关闭、被遮挡、隐藏或在其他桌面（只剩菜单栏） | 约 2% | 同上 |
| 打开主面板的那一下 | 不到 1 秒的 15–40% | — |

- **打开时**：主面板关闭、隐藏或被遮挡时只是收起，界面保留不重建，所以重新打开时只需刷新一次数据。之前每次打开都要从零重建，会有约 0.5 秒吃满一个核，WindowServer 也会冲到 130% 以上。关闭按钮、⌘W 和「文件 ▸ 关闭」都只收起窗口。
- **不可见时**：数据不再推给主面板，界面完全不重绘；进程扫描（最大的采样开销）降为每 3 次采样做一次。
- **玻璃效果为什么默认关闭**：背景模糊和 Liquid Glass 都要实时采样窗口后面的画面。后面有视频、远程桌面这类在动的内容时，WindowServer 要跟着每帧重算。实测打开主面板后整机 GPU 多 11–20 个百分点，GPU 频率从约 350 MHz 升到约 620 MHz，整机功耗多约 1.7 W，SoC 温度高约 3°C。只关其中一种不够，两种都不用才没有额外开销。省电外观下打开主面板，整机 GPU 反而低约 10 个百分点（不透明窗口挡住了后面在动的画面）。窗口后面是静态桌面时，两种外观差别不大。

内存方面，采样引擎本身只占约 9 MB，剩下的基本都是 SwiftUI/AppKit 界面运行时的开销。

其他优化：
- 图表改用单次 Canvas 绘制，不再用 Swift Charts。
- 进程表改用 AppKit 原生 NSOutlineView，固定行高；平铺模式下每一行是固定的“槽位”，刷新时只改写可见单元格的文字，不重建任何视图。
- 左右两栏由 GeometryReader 给定固定尺寸，避免布局时测量所有进程行。
- SMC 键的元数据只读一次后缓存。
- 菜单栏文字只在内容变化时才重绘。

## 已知限制

- 系统和其他用户的进程（例如 WindowServer）不允许普通权限读取详细信息。它们的 CPU 时间和常驻内存改由 Apple 自带的 `ps` 获取；线程数、空闲唤醒、磁盘读写、打开的文件和采样只能看你自己的进程。
- 每个进程的网络流量来自 `nettop`，只在打开「网络」页或有追踪记录网络时采集，每次约耗 30 ms CPU。
- 活动监视器里的「缓存」页（内容缓存服务）、Spindump、系统诊断、Spotlight 诊断没有集成：前者需要开启共享服务，后三者需要管理员权限，并且是给 Apple 或开发者排查问题用的诊断包。

- 传感器标注中带「*」的，是根据数值比对推测出来的。
- MacBook Neo 的内存和 SoC 在同一个封装里，没有独立的内存温度传感器。
- “PD 档位表最高 W”来自充电器上报的 PD 档位表，不一定等于这台 Mac 能接受的最大充电功率。
- “限制到能效核”只能作用于当前用户自己的进程。

## 致谢

- [exelban/stats](https://github.com/exelban/stats)（MIT）：SMC、IOReport 和 HID 的声明与读取方式。
- [vladkens/macmon](https://github.com/vladkens/macmon)（MIT，© 2024 vladkens）：AppleCLPC 能耗通道的报告 ID 和通道结构。
