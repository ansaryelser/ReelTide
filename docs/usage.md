# 映潮使用指南

[English](#english) · [接入示例](sources.md) · [配对服务](devices.md)

## 找片和续播

1. 在「设置 → 配置源」添加 JSON 地址或本地文件。点订阅行的「查看接入情况」区分已识别、已停用、待配对和暂不支持的条目。顶栏同步所有启用的订阅，停止同步会保留原配置。可在「影视源」单独添加或停用站点。
2. 按 `Ctrl + K` 输入片名。搜索范围可选本站、同组或全部。拼音建议来自本地已知的片名等资料。查询时会向所选站点发送关键词，结果页可按站点筛选，无需重复搜索。
3. 在「首页 → 片库与榜单」选择频道并按评分或更新时间排序。「站点片库」取前 16 个可用栏目。「我的榜单」支持[个人 JSON 片单](sources.md)。选择作品后查找播放源，注意核对年份、季和同名翻拍。
4. 从详情页选择分集。聚合模式根据集号和来源佐证合并，保留原线路供核对。缺少对应集号时，自动切线会跳过该来源。节目资料不完整时，请手动确认所选版本。

右上角的外观菜单可切换深色、浅色和跟随系统。「设置 → 通用与播放」可关闭首页轮播或调整搜索过滤。

## 播放控制

单击暂停或继续，双击全屏。在点播画面上横拖调整进度，长按临时使用 2 倍速，松开恢复。滚轮调节音量。宽窗支持常驻侧栏，窄窗或全屏可临时呼出。

| 按键 | 操作 | English |
| --- | --- | --- |
| `Space` / `K` | 暂停、继续 | Play or pause |
| `←` / `→` | 前后跳 5 秒，配合 `Shift` 跳 30 秒 | Seek 5 seconds, or 30 with Shift |
| `↑` / `↓` · `M` | 音量、静音 | Volume, mute |
| `-` / `=` | 每次调整 0.25 倍，范围 0.5–3 倍 | Playback speed |
| `N` / `Page Down` · `Page Up` | 下一集、上一集，直播时换台 | Next or previous episode or channel |
| `D` · `Z` | 弹幕、画面比例 | Timed comments, aspect ratio |
| `L` · `P` | 侧栏、置顶小窗 | Side panel, floating window |
| `F` / `F11` · `B` | 全屏、暂停并最小化 | Full screen, pause and minimize |
| `Esc` / `Alt + ←` | 依次关闭临时面板、退出全屏或小窗、返回 | Dismiss overlay, leave display mode, go back |

[![窄窗口中打开选集抽屉](images/drawer.png)](images/drawer.png)

- **线路与画质**　短暂中断会尝试重连一次，持续失败时可自动寻找同一集。手选线路后会锁定，点「恢复自动选线」解除。起播耗时以实际播放反馈为准。画质选项取决于来源及 HLS 主列表。
- **连播**　「通用与播放」可设置片头片尾各 0–600 秒。片尾跳过需要有下一集且已开启连播。提前解析在结束前约 30 秒准备下一集的地址，缓冲或手动切换会取消在途预取。它不会保存整集。
- **画面对齐**　默认关闭。开启后，同集换线会尝试比对画面，可能多等几秒。黑场、剪辑差异大或证据不足时沿用原时间。高速播放持续掉帧时可自动降速，稳定后逐步恢复。
- **字幕和弹幕**　播放侧栏的「设置」可选音轨、字幕轨道，载入本地 SRT、ASS、SSA、VTT、SCC、TTML 或 SUB，按 100 毫秒调整字幕，点击时间归零。实际解码取决于文件和播放组件。「弹幕」可载入 XML、JSON、ASS 或 SSA，切换或合并来源，调整速度、区域、透明度和屏蔽词。[在线匹配格式](sources.md)。
- **分享和投屏**　分享观看信息可复制片名、年份、分集和进度。另行复制地址时要注意临时签名。投屏时点击查找局域网设备，或手填 DLNA 设备描述地址。确认后电视直接请求完整媒体地址，不发送站点请求头。电视须支持相应格式，且能访问该地址。停止投屏时可根据设备返回的进度回到本机。
- **保存**　播放有明确时长的授权点播时点下载图标。「收藏与历史 → 离线文件」可取消任务、打开目录或打开本地视频。退出应用会取消未完成任务，已保存文件仍在所选目录。支持部分直连文件和未加密、已结束的 HLS 点播，含 TS 和单初始化段 fMP4。自动画质下取主列表第一档。暂不合并独立音频、多个初始化段或不连续分片。

## 直播和排查

在「电视直播 → 管理直播列表」添加网址、文件或粘贴文本，可另选 XMLTV、JSON 或 gzip 压缩节目单。没有节目单仍可换台。播放侧栏可查看当前与下一节目。有回看模板和有效时间窗口时，可选择已结束的节目回看。

[![播放中查看频道和节目单](images/guide.png)](images/guide.png)

「检测本组线路」显示抽样响应时间。需要查看画面时打开「频道预览」，可静音截取本组前 18 个频道的画面。检测、截图和体检都会访问来源并消耗流量。

「设置 → 配置源 → 站点体检」依次检查搜索、首页、分类、详情、播放地址、媒体响应和可选静音解码。可中止、筛选异常、查看请求状态与耗时、重试单项。体检抽取样本，不代表整季或长期可用。匿名报告省略站名、网址、请求头和原始内容。

## 隐私和备份

在「设置 → 数据与缓存」确认数据文件的位置。默认是应用目录下的 `data/tvbox.json`，目录不可写时使用本地应用数据目录。关闭应用后备份。文件可能含观看记录、订阅、请求头、密码和明文 API 密钥。不要将整个安装目录上传或发给他人。

仅使用可信来源。自动解析限定在同一订阅的相应子仓。手选解析或媒体转发时，请核对主机，播放地址中可能含授权参数。媒体组件自行处理播放重定向和分片请求。外部播放器有自己的快捷键与网络行为。可选扩展需要手动启动，[先阅读权限说明](devices.md)。

## English

The interface uses Simplified Chinese. Use the shortcut table above for playback. Click to pause, double-click to toggle full screen, drag horizontally to seek or hold for temporary 2× playback. Scroll to change volume.

- **设置 → 配置源** adds subscriptions. **查看接入情况** lists import issues. **影视源** manages individual sites. Press `Ctrl + K` and choose one site, a group or all sites before searching. **首页 → 片库与榜单** browses your library and personal lists. See [configuration examples](sources.md).
- **线路** selects and locks a stream. **恢复自动选线** enables recovery for the same episode. **设置 → 通用与播放** configures auto-next, address prefetching, intro and credit skips, optional frame alignment and adaptive playback speed. Load subtitles under the player’s **设置** tab. **弹幕** manages timed comments.
- **电视直播 → 管理直播列表** imports M3U or TXT and optional XMLTV or JSON guides. Catch-up requires a provider template. **设置 → 配置源 → 站点体检** checks one sample per site, including an optional muted decoding test. It supports cancellation, retries and anonymized export.
- Only save authorized direct files or supported unencrypted HLS VOD. **收藏与历史 → 离线文件** shows current-session tasks and opens local videos. Exiting cancels incomplete tasks. For DLNA, the receiver must be able to play the media URL directly. Signed URLs may contain credentials. Check the destination before casting, copying or using a remote resolver.
- Back up the file shown in **设置 → 数据与缓存** with the app closed. It can contain plain-text credentials. Use trusted sources, players and [companion services](devices.md#english). The native player handles its own redirects and segment requests.
